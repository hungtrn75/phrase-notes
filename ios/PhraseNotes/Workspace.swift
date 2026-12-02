import Foundation
import Observation
import FirebaseAuth
import FirebaseCore
import GoogleSignIn
import UIKit

@MainActor
@Observable
final class Session {
    private(set) var workspace: Workspace?
    private(set) var configured = false
    private(set) var configurationError: String?
    private(set) var signingIn = false
    var error: String?
    @ObservationIgnored private var listener: AuthStateDidChangeListenerHandle?

    init() {
        guard let url = Bundle.main.url(forResource: "GoogleService-Info", withExtension: "plist", subdirectory: "FirebaseConfig"),
              let options = FirebaseOptions(contentsOfFile: url.path),
              let client = options.clientID, !client.isEmpty else {
            configurationError = "Thêm GoogleService-Info.plist của Firebase vào thư mục FirebaseConfig."
            return
        }
        let urlTypes = Bundle.main.object(forInfoDictionaryKey: "CFBundleURLTypes") as? [[String: Any]] ?? []
        let reversed = client.split(separator: ".").reversed().joined(separator: ".")
        guard urlTypes.contains(where: { ($0["CFBundleURLSchemes"] as? [String])?.contains(reversed) == true }) else {
            configurationError = "Điền REVERSED_CLIENT_ID từ Firebase vào Local.xcconfig."
            return
        }
        if FirebaseApp.app() == nil { FirebaseApp.configure(options: options) }
        GIDSignIn.sharedInstance.configuration = GIDConfiguration(clientID: client)
        configured = true
        listener = Auth.auth().addStateDidChangeListener { [weak self] _, user in
            Task { @MainActor in
                guard let self, user?.uid != self.workspace?.uid else { return }
                self.workspace = user.map(Workspace.init)
            }
        }
    }

    func signIn() async {
        guard configured, !signingIn else { return }
        signingIn = true
        error = nil
        defer { signingIn = false }
        do {
            let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                .first { $0.activationState == .foregroundActive }
            guard var presenter = scene?.windows.first(where: \.isKeyWindow)?.rootViewController else {
                throw PhraseError("Không mở được màn hình đăng nhập.")
            }
            while let next = presenter.presentedViewController { presenter = next }
            let result = try await GIDSignIn.sharedInstance.signIn(withPresenting: presenter)
            guard let token = result.user.idToken?.tokenString else { throw PhraseError("Thiếu mã đăng nhập Google.") }
            let credential = GoogleAuthProvider.credential(withIDToken: token, accessToken: result.user.accessToken.tokenString)
            _ = try await Auth.auth().signIn(with: credential)
        } catch {
            self.error = error.localizedDescription
        }
    }

    func signOut() async {
        guard let workspace, !workspace.busy, await workspace.flush() else { return }
        do {
            try Auth.auth().signOut()
            GIDSignIn.sharedInstance.signOut()
            self.workspace = nil
        } catch {
            workspace.error = error.localizedDescription
        }
    }
}

@MainActor
@Observable
final class Workspace {
    enum Route: Hashable { case document(String), shadowing(String) }

    let uid: String
    let email: String
    let cloud: Cloud
    let api: GeminiAPI
    private let device: DeviceStore
    private(set) var documents: [PhraseDocument] = []
    private(set) var document: PhraseDocument?
    private(set) var library = ChunkLibrary()
    private(set) var practiceReady = false
    private(set) var practiceSaving = false
    private(set) var practiceSyncError: String?
    var practiceRetry = 0
    private(set) var settings = GeminiSettings()
    private(set) var busy = false
    private(set) var saving = false
    private(set) var dirty = false
    private(set) var saveError: Error?
    var error: String?
    var notice: String?
    var path: [Route] = []
    var sourceTarget: ChunkSource?
    @ObservationIgnored private var pendingSave: Task<Void, Never>?
    @ObservationIgnored private var activeSave: Task<Bool, Never>?
    @ObservationIgnored private var replacing = false

    init(_ user: User) {
        uid = user.uid
        email = user.email ?? ""
        cloud = Cloud(uid: user.uid)
        api = GeminiAPI(user: user)
        device = DeviceStore(uid: user.uid)
        do { settings = try device.settings() } catch { self.error = error.localizedDescription }
        do {
            if let draft = try device.draft() {
                try draft.validate()
                document = draft
                dirty = true
                path = [.document(draft.id)]
                scheduleSave()
            }
        } catch {
            self.error = error.localizedDescription
        }
    }

    func perform(_ action: () async throws -> Void) async {
        guard !busy else { return }
        busy = true
        error = nil
        notice = nil
        defer { busy = false }
        do { try await action() } catch is CancellationError {} catch { self.error = error.localizedDescription }
    }

    func refresh() async { await perform { documents = try await cloud.listDocuments() } }

    func open(_ item: PhraseDocument, source: ChunkSource? = nil) async {
        await perform { try await show(item, source: source) }
    }

    func openSource(_ source: ChunkSource) async {
        await perform {
            guard let current = try await cloud.readDocument(source.documentId) else {
                throw PhraseError("Không tìm thấy tài liệu gốc.")
            }
            upsert(current)
            try await show(current, source: source)
        }
    }

    private func show(_ item: PhraseDocument, source: ChunkSource?) async throws {
        guard await flush() else { return }
        let latest = documents.first { $0.id == item.id } ?? item
        try latest.validate()
        document = latest
        sourceTarget = source
        path = [.document(latest.id)]
    }

    func openShadowing() async {
        await perform {
            guard await flush(), let document else { return }
            path.append(.shadowing(document.id))
        }
    }

    func create(source: String, title: String) async {
        await perform {
            guard !source.isBlank, await flush() else { return }
            try await storeNew(.new(source: source, title: title))
        }
    }

    func importFile(_ url: URL) async {
        await perform {
            guard await flush() else { return }
            let accessible = url.startAccessingSecurityScopedResource()
            defer { if accessible { url.stopAccessingSecurityScopedResource() } }
            let data = try FileHandle(forReadingFrom: url)
            defer { try? data.close() }
            let limit = 8 * 1024 * 1024
            let payload = try data.read(upToCount: limit + 1) ?? Data()
            guard payload.count <= limit else { throw PhraseError("Tệp JSON vượt quá 8 MB.") }
            var imported = try JSONDecoder().decode(PhraseDocument.self, from: payload)
            try imported.validate()
            imported.id = phraseID()
            imported.revision = 0
            try await storeNew(imported)
        }
    }

    func delete(_ item: PhraseDocument) async {
        await perform {
            if document?.id == item.id { guard await flush() else { return } }
            try await cloud.deleteDocument(item.id)
            documents.removeAll { $0.id == item.id }
            if document?.id == item.id { document = nil }
        }
    }

    func change(_ update: (inout PhraseDocument) -> Void) {
        guard !replacing, var edited = document else { return }
        update(&edited)
        guard edited != document else { return }
        do {
            try edited.validate()
            try device.saveDraft(edited)
            document = edited
            dirty = true
            if saveError == nil { scheduleSave() }
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func scheduleSave() {
        pendingSave?.cancel()
        pendingSave = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
            guard let self else { return }
            self.pendingSave = nil
            _ = await self.flush()
        }
    }

    func flush() async -> Bool {
        pendingSave?.cancel()
        pendingSave = nil
        if let activeSave { return await activeSave.value }
        guard dirty else { return true }
        let write = Task { await persistDraft() }
        activeSave = write
        return await write.value
    }

    private func persistDraft() async -> Bool {
        saving = true
        defer {
            saving = false
            activeSave = nil
        }
        do {
            while dirty, let snapshot = document {
                let next = try await cloud.save(snapshot)
                upsert(next)
                if document == snapshot {
                    document = next
                    dirty = false
                    try device.clearDraft()
                } else if var current = document {
                    current.revision = next.revision
                    current.updatedAt = next.updatedAt
                    document = current
                    try device.saveDraft(current)
                }
            }
            saveError = nil
            return true
        } catch {
            saveError = error
            return false
        }
    }

    func copyDraft() async {
        await perform {
            if let activeSave { _ = await activeSave.value }
            guard var item = document else { return }
            item.id = phraseID()
            item.title += " (bản sao)"
            item.revision = 0
            try await storeNew(item)
        }
    }

    func reload() async {
        await perform {
            if let activeSave { _ = await activeSave.value }
            pendingSave?.cancel()
            pendingSave = nil
            guard let item = document else { return }
            replacing = true
            defer { replacing = false }
            let current = try await cloud.readDocument(item.id)
            if let current { try current.validate(); upsert(current) }
            else { documents.removeAll { $0.id == item.id } }
            try device.clearDraft()
            document = current
            dirty = false
            saveError = nil
            if current == nil { path = [] }
        }
    }

    private func storeNew(_ item: PhraseDocument) async throws {
        replacing = true
        defer { replacing = false }
        let saved = try await cloud.save(item)
        upsert(saved)
        try device.clearDraft()
        document = saved
        sourceTarget = nil
        dirty = false
        saveError = nil
        path = [.document(saved.id)]
    }

    private func upsert(_ item: PhraseDocument) {
        documents.removeAll { $0.id == item.id }
        documents.append(item)
        documents.sort { $0.updatedAt > $1.updatedAt }
    }

    func reviewDocument() async {
        await perform {
            guard let snapshot = document else { return }
            let results = try await api.review(snapshot, key: settings.activeKey)
            guard document?.id == snapshot.id else { return }
            change { item in
                for index in item.annotations.indices {
                    let annotation = item.annotations[index]
                    if let original = snapshot.annotations.first(where: { $0.id == annotation.id }),
                       let result = results.first(where: { $0.id == annotation.id }), original.meaning == annotation.meaning {
                        item.annotations[index].review = NoteReview(status: result.status, feedback: result.feedback, meaning: original.meaning)
                    }
                }
            }
        }
    }

    private func importPractice() async throws {
        guard let data = try device.legacyPractice() else { return }
        try await cloud.importPractice(data)
        try? device.markPracticeImported()
    }

    func syncPractice() async {
        practiceSyncError = nil
        do {
            try await importPractice()
            try Task.checkCancellation()
            for try await current in cloud.practiceSnapshots() {
                library = current
                practiceReady = true
            }
        } catch is CancellationError {
        } catch {
            practiceSyncError = "Không đồng bộ được thư viện cụm từ. Hãy kiểm tra kết nối và thử lại."
        }
    }

    func updateLibrary(_ change: @escaping (inout ChunkLibrary) throws -> Void) async throws {
        guard !practiceSaving else { throw PhraseError("Đang lưu thư viện cụm từ. Hãy thử lại.") }
        practiceSaving = true
        defer { practiceSaving = false }
        try await importPractice()
        try await cloud.updatePractice(change)
    }

    @discardableResult
    func addAnnotation(_ annotation: Annotation, from document: PhraseDocument) async -> Bool {
        do {
            try await updateLibrary { try $0.addNote(from: document, annotation: annotation) }
            notice = "Đã thêm cụm vào thư viện ôn."
            return true
        } catch {
            self.error = error.localizedDescription
            return false
        }
    }

    func updateSettings(_ settings: GeminiSettings) throws {
        try device.saveSettings(settings)
        self.settings = settings
    }
}
