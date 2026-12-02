import Foundation
import CryptoKit
import FirebaseAuth
import FirebaseCore
import FirebaseFirestore
import FirebaseStorage
import Security

private let conflictDomain = "PhraseNotes.Revision"
func isConflict(_ error: Error) -> Bool { (error as NSError).domain == conflictDomain }

struct Cloud {
    let uid: String
    private let db = Firestore.firestore()
    private var user: DocumentReference { db.collection("users").document(uid) }
    private var documents: CollectionReference { user.collection("documents") }
    private var shadowing: CollectionReference { user.collection("shadowing") }
    private var practice: DocumentReference { user.collection("practice").document("library") }

    func practiceSnapshots() -> AsyncThrowingStream<ChunkLibrary, Error> {
        AsyncThrowingStream { continuation in
            let listener = practice.addSnapshotListener(includeMetadataChanges: true) { snapshot, error in
                if let error { continuation.finish(throwing: error); return }
                guard let snapshot, snapshot.exists || !snapshot.metadata.isFromCache else { return }
                do { continuation.yield(try Self.readPractice(snapshot)) }
                catch { continuation.finish(throwing: error) }
            }
            continuation.onTermination = { _ in listener.remove() }
        }
    }

    func importPractice(_ data: Data) async throws {
        let incoming = try JSONDecoder().decode(ChunkLibrary.self, from: data)
        guard !incoming.chunks.isEmpty else { return }
        let id = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let marker = user.collection("practiceImports").document(id)
        let reference = practice
        _ = try await db.runTransaction { transaction, failure in
            do {
                guard try !transaction.getDocument(marker).exists else { return nil }
                var current = try Self.readPractice(transaction.getDocument(reference))
                current.mergeLegacy(incoming)
                transaction.setData(try Self.encodePractice(current), forDocument: reference)
                transaction.setData(["imported": true], forDocument: marker)
                return nil
            } catch {
                failure?.pointee = error as NSError
                return nil
            }
        }
    }

    func updatePractice(_ change: @escaping (inout ChunkLibrary) throws -> Void) async throws {
        let reference = practice
        _ = try await db.runTransaction { transaction, failure in
            do {
                var current = try Self.readPractice(transaction.getDocument(reference))
                try change(&current)
                transaction.setData(try Self.encodePractice(current), forDocument: reference)
                return nil
            } catch {
                failure?.pointee = error as NSError
                return nil
            }
        }
    }

    private static func readPractice(_ snapshot: DocumentSnapshot) throws -> ChunkLibrary {
        guard snapshot.exists else { return ChunkLibrary() }
        guard let payload = snapshot.get("payload") as? String else {
            throw PhraseError("Không đọc được thư viện cụm từ.")
        }
        return try JSONDecoder().decode(ChunkLibrary.self, from: Data(payload.utf8))
    }

    private static func encodePractice(_ library: ChunkLibrary) throws -> [String: String] {
        ["payload": String(decoding: try JSONEncoder().encode(library), as: UTF8.self)]
    }

    func listDocuments() async throws -> [PhraseDocument] {
        let snapshot = try await documents.getDocuments()
        return try snapshot.documents.map { try $0.data(as: PhraseDocument.self) }.sorted { $0.updatedAt > $1.updatedAt }
    }

    func readDocument(_ id: String) async throws -> PhraseDocument? {
        let snapshot = try await documents.document(id).getDocument(source: .server)
        return snapshot.exists ? try snapshot.data(as: PhraseDocument.self) : nil
    }

    func save(_ document: PhraseDocument) async throws -> PhraseDocument {
        try document.validate()
        let reference = documents.document(document.id)
        var next = document
        next.revision += 1
        next.updatedAt = PhraseDocument.timestamp()
        let data = try Firestore.Encoder().encode(next)
        _ = try await db.runTransaction { transaction, failure in
            do {
                let snapshot = try transaction.getDocument(reference)
                let revision = snapshot.exists ? (snapshot.data()?["revision"] as? NSNumber)?.intValue : 0
                guard revision == document.revision else {
                    throw NSError(domain: conflictDomain, code: 1, userInfo: [
                        NSLocalizedDescriptionKey: "Tài liệu đã thay đổi trên thiết bị khác."
                    ])
                }
                transaction.setData(data, forDocument: reference)
                return nil
            } catch {
                failure?.pointee = error as NSError
                return nil
            }
        }
        return next
    }

    func deleteDocument(_ id: String) async throws { try await documents.document(id).delete() }

    func lessons(for documentId: String) async throws -> [ShadowLesson] {
        let snapshot = try await shadowing.whereField("documentId", isEqualTo: documentId).getDocuments()
        return try snapshot.documents.map { try $0.data(as: ShadowLesson.self) }.sorted { $0.createdAt > $1.createdAt }
    }

    func createLesson(document: PhraseDocument, audio: Data, lines: [ShadowLine]) async throws -> ShadowLesson {
        let id = phraseID()
        let path = "users/\(uid)/shadowing/\(id)/full.wav"
        let lesson = ShadowLesson(id: id, documentId: document.id, title: document.title, lines: lines,
                                  createdAt: PhraseDocument.timestamp(), audioPath: path,
                                  audioDuration: lines.last?.end, timingEstimated: true)
        let encoded = try Firestore.Encoder().encode(lesson)
        let file = try storageReference(path)
        let metadata = StorageMetadata()
        metadata.contentType = "audio/wav"
        _ = try await file.putDataAsync(audio, metadata: metadata)
        do {
            try await shadowing.document(id).setData(encoded)
        } catch {
            let writeError = error
            do {
                try await file.delete()
            } catch {
                throw PhraseError("\(writeError.localizedDescription) Không dọn được tệp âm thanh đã tải lên.")
            }
            throw writeError
        }
        return lesson
    }

    func updateLines(lesson: ShadowLesson, change: @escaping ([ShadowLine]) throws -> [ShadowLine]) async throws -> ShadowLesson {
        let reference = shadowing.document(lesson.id)
        let result = try await db.runTransaction { transaction, failure in
            do {
                let snapshot = try transaction.getDocument(reference)
                var current = try snapshot.data(as: ShadowLesson.self)
                current.lines = try change(current.lines)
                let updated = try Firestore.Encoder().encode(current)
                guard let lines = updated["lines"] else { throw PhraseError("Thiếu dữ liệu câu.") }
                transaction.updateData(["lines": lines], forDocument: reference)
                return try JSONEncoder().encode(current)
            } catch {
                failure?.pointee = error as NSError
                return nil
            }
        }
        guard let data = result as? Data else { throw PhraseError("Không nhận được bài đã lưu.") }
        return try JSONDecoder().decode(ShadowLesson.self, from: data)
    }

    func deleteLesson(_ lesson: ShadowLesson) async throws -> Bool {
        try await shadowing.document(lesson.id).delete()
        let paths = Set(([lesson.audioPath] + lesson.lines.map(\.audioPath)).compactMap { $0 })
        let prefix = "users/\(uid)/shadowing/\(lesson.id)/"
        var removedAudio = true
        for path in paths where path.hasPrefix(prefix) {
            do {
                try await storageReference(path).delete()
            } catch {
                if (error as NSError).code != StorageErrorCode.objectNotFound.rawValue { removedAudio = false }
            }
        }
        return removedAudio
    }

    func audioURL(_ path: String) async throws -> URL { try await storageReference(path).downloadURL() }

    private func storageReference(_ path: String) throws -> StorageReference {
        guard path.hasPrefix("users/\(uid)/shadowing/") else { throw PhraseError("Đường dẫn audio không hợp lệ.") }
        guard FirebaseApp.app()?.options.storageBucket?.isEmpty == false else {
            throw PhraseError("Chưa cấu hình Firebase Storage.")
        }
        return Storage.storage().reference(withPath: path)
    }
}

struct DeviceStore {
    let uid: String

    private func file(_ name: String) throws -> URL {
        let base = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                               appropriateFor: nil, create: true)
        let account = base.appending(path: "PhraseNotes").appending(path: Data(uid.utf8).base64EncodedString()
            .replacingOccurrences(of: "/", with: "_"))
        try FileManager.default.createDirectory(at: account, withIntermediateDirectories: true)
        var folder = account
        var options = URLResourceValues()
        options.isExcludedFromBackup = true
        try folder.setResourceValues(options)
        return account.appending(path: name)
    }

    private func read<T: Decodable>(_ name: String, as type: T.Type) throws -> T? {
        let url = try file(name)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try JSONDecoder().decode(type, from: Data(contentsOf: url))
    }

    private func write<T: Encodable>(_ value: T, name: String) throws {
        let data = try JSONEncoder().encode(value)
        try data.write(to: file(name), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    func legacyPractice() throws -> Data? {
        guard try read("chunks-imported.json", as: Bool.self) != true else { return nil }
        let url = try file("chunks.json")
        return FileManager.default.fileExists(atPath: url.path) ? try Data(contentsOf: url) : nil
    }

    func markPracticeImported() throws { try write(true, name: "chunks-imported.json") }
    func draft() throws -> PhraseDocument? { try read("draft.json", as: PhraseDocument.self) }
    func saveDraft(_ document: PhraseDocument) throws { try write(document, name: "draft.json") }

    func clearDraft() throws {
        let url = try file("draft.json")
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
    }

    private var keyQuery: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "PhraseNotes.Gemini",
         kSecAttrAccount as String: uid]
    }

    func settings() throws -> GeminiSettings {
        var query = keyQuery
        query[kSecReturnData as String] = true
        var value: CFTypeRef?
        let result = SecItemCopyMatching(query as CFDictionary, &value)
        if result == errSecItemNotFound { return GeminiSettings() }
        guard result == errSecSuccess, let data = value as? Data else {
            throw PhraseError("Không đọc được cài đặt Gemini từ Keychain.")
        }
        return try JSONDecoder().decode(GeminiSettings.self, from: data)
    }

    func saveSettings(_ value: GeminiSettings) throws {
        let data = try JSONEncoder().encode(value)
        let attributes = [kSecValueData as String: data]
        var result = SecItemUpdate(keyQuery as CFDictionary, attributes as CFDictionary)
        if result == errSecItemNotFound {
            var query = keyQuery
            query[kSecValueData as String] = data
            query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            result = SecItemAdd(query as CFDictionary, nil)
        }
        guard result == errSecSuccess else { throw PhraseError("Không lưu được cài đặt Gemini vào Keychain.") }
    }
}
