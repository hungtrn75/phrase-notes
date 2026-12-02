import FirebaseCore
import GoogleSignIn
import SwiftUI
import UniformTypeIdentifiers

@main
struct PhraseNotesApp: App {
    @State private var session = Session()

    var body: some Scene {
        WindowGroup {
            Group {
                if let workspace = session.workspace {
                    WorkspaceView(model: workspace, signOut: { await session.signOut() })
                        .id(workspace.uid)
                } else {
                    SignInView(session: session)
                }
            }
            .tint(StudyTheme.accent)
            .onOpenURL { _ = GIDSignIn.sharedInstance.handle($0) }
        }
    }
}

struct WorkspaceView: View {
    let model: Workspace
    let signOut: () async -> Void
    @State private var tab = 0
    @State private var settings = false
    @Environment(\.scenePhase) private var phase

    var body: some View {
        @Bindable var model = model
        NavigationStack(path: $model.path) {
            VStack(spacing: 0) {
                HStack {
                    Label("PhraseNotes", systemImage: "highlighter")
                        .font(.headline.bold())
                        .foregroundStyle(StudyTheme.accent)
                    Spacer()
                    Button("Cài đặt", systemImage: "gearshape") { settings = true }
                        .labelStyle(.iconOnly)
                        .font(.body.bold())
                        .frame(width: 44, height: 44)
                        .background(StudyTheme.soft, in: .circle)
                }
                .frame(maxWidth: 720)
                .padding(.horizontal, StudyTheme.margin)
                .padding(.top, 8)
                .padding(.bottom, 8)
                ModelMessages(model: model)
                TabView(selection: $tab) {
                    DocumentLibraryView(model: model)
                        .tabItem { Label("Tài liệu", systemImage: "books.vertical") }
                        .tag(0)
                        .toolbarBackground(StudyTheme.surface, for: .tabBar)
                        .toolbarBackground(.visible, for: .tabBar)
                    PracticeView(model: model, showSettings: { settings = true })
                        .tabItem { Label("Ôn tập", systemImage: "rectangle.on.rectangle") }
                        .tag(1)
                        .toolbarBackground(StudyTheme.surface, for: .tabBar)
                        .toolbarBackground(.visible, for: .tabBar)
                }
            }
            .background(StudyTheme.background.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: Workspace.Route.self) { route in
                switch route {
                case .document(let id):
                    if model.document?.id == id { DocumentView(model: model).id(id).toolbar(.visible, for: .navigationBar) }
                    else { ContentUnavailableView("Không tìm thấy tài liệu", systemImage: "doc") }
                case .shadowing(let id):
                    if let document = model.document, document.id == id {
                        ShadowingView(model: model, document: document).id(id).toolbar(.visible, for: .navigationBar)
                    }
                }
            }
        }
        .task { await model.refresh() }
        .task(id: model.practiceRetry) { await model.syncPractice() }
        .sheet(isPresented: $settings) { SettingsView(model: model, signOut: signOut) }
        .onChange(of: phase) { _, value in
            if value != .active { Task { _ = await model.flush() } }
        }
    }
}

struct ModelMessages: View {
    let model: Workspace

    var body: some View {
        if model.busy || model.saving || model.practiceSaving {
            ProgressView().padding(.vertical, 4).accessibilityLabel("Đang xử lý")
        }
        if let error = model.error {
            HStack {
                Text(error).foregroundStyle(.red)
                Spacer()
                Button("Đóng", systemImage: "xmark") { model.error = nil }.labelStyle(.iconOnly)
            }
            .font(.callout)
            .padding(.horizontal)
            .padding(.vertical, 4)
        }
        if let notice = model.notice {
            Text(notice).font(.callout).foregroundStyle(.secondary).padding(.horizontal)
        }
    }
}

struct SettingsView: View {
    let model: Workspace
    let signOut: () async -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var addingKey = false
    @State private var removingKey: GeminiKey?
    @State private var confirmRemoval = false
    @State private var error: String?
    @State private var checkResult: String?
    @State private var checking = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Gemini").font(.system(.title2, design: .serif).bold())
                            .accessibilityAddTraits(.isHeader)
                        Button {
                            addingKey = true
                        } label: {
                            Label("Thêm API key", systemImage: "plus")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(StudyButton())
                        if let error {
                            Text(error).font(.callout).foregroundStyle(.red)
                        }
                    }
                    keySettings
                    Picker("Trình độ bài luyện", selection: Binding(get: { model.settings.englishLevel }, set: { level in
                        update { $0.englishLevel = level }
                    })) {
                        ForEach(EnglishLevel.allCases) { level in
                            Text("\(level.rawValue) · \(level.label)").tag(level)
                        }
                    }
                    .modifier(StudyCard(padding: 14))
                    account
                }
                .padding(StudyTheme.margin)
                .frame(maxWidth: 620)
                .frame(maxWidth: .infinity)
            }
            .background(StudyTheme.background.ignoresSafeArea())
            .navigationTitle("Cài đặt")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Xong") { dismiss() } }
            }
            .sheet(isPresented: $addingKey) {
                AddGeminiKeyView(save: addKey)
            }
            .confirmationDialog("Xóa API key?", isPresented: $confirmRemoval, titleVisibility: .visible) {
                if let removingKey {
                    Button("Xóa API key", role: .destructive) { removeKey(removingKey) }
                }
            } message: {
                if let removingKey { Text(removingKey.name) }
            }
        }
    }

    private var keySettings: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("API key đã lưu").font(.headline).accessibilityAddTraits(.isHeader)
            if model.settings.keys.isEmpty {
                Text("Chưa có API key. Thêm key để dùng các tính năng Gemini.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            ForEach(model.settings.keys) { entry in
                let active = entry.id == model.settings.activeId
                HStack(spacing: 8) {
                    Button {
                        update { $0.activeId = entry.id }
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: active ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(active ? StudyTheme.accent : .secondary)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(entry.name).font(.subheadline.bold()).foregroundStyle(.primary)
                                Text("••••\(String(entry.key.suffix(4)))")
                                    .font(.footnote.monospaced()).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
                            if active {
                                Text("Đang dùng").font(.caption.weight(.semibold)).foregroundStyle(StudyTheme.accent)
                            }
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(active ? .isSelected : [])
                    Menu("Tùy chọn API key", systemImage: "ellipsis") {
                        Button("Xóa API key", systemImage: "trash", role: .destructive) {
                            removingKey = entry
                            confirmRemoval = true
                        }
                    }
                    .labelStyle(.iconOnly)
                    .frame(width: 44, height: 44)
                }
                if entry.id != model.settings.keys.last?.id { Divider() }
            }
            if !model.settings.activeKey.isEmpty {
                Button(checking ? "Đang kiểm tra…" : "Kiểm tra kết nối", systemImage: "bolt.horizontal.circle") {
                    Task { await checkKey() }
                }
                .buttonStyle(StudyButton(kind: .secondary))
                .disabled(checking)
                .padding(.top, 4)
                if let checkResult { Text(checkResult).font(.footnote).foregroundStyle(.secondary) }
            }
        }
        .modifier(StudyCard(padding: 14))
    }

    private var account: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Tài khoản").font(.headline).accessibilityAddTraits(.isHeader)
            if !model.email.isEmpty { Text(model.email).foregroundStyle(.secondary) }
            Button("Đăng xuất", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) {
                Task { await signOut() }
            }
            .disabled(model.busy)
            if let error = model.saveError ?? model.error.map(PhraseError.init) {
                Text(error.localizedDescription).font(.callout).foregroundStyle(.red)
            }
        }
        .modifier(StudyCard(padding: 14))
    }

    private func update(_ change: (inout GeminiSettings) -> Void) {
        var settings = model.settings
        change(&settings)
        do {
            try model.updateSettings(settings)
            checkResult = nil
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func addKey(name: String, key: String) throws {
        var settings = model.settings
        guard !settings.keys.contains(where: { $0.key == key }) else {
            throw PhraseError("API key này đã có trong danh sách.")
        }
        let entry = GeminiKey(name: name.isEmpty ? "Key \(settings.keys.count + 1)" : name, key: key)
        settings.keys.append(entry)
        if settings.activeId.isEmpty { settings.activeId = entry.id }
        try model.updateSettings(settings)
        checkResult = nil
        error = nil
    }

    private func removeKey(_ entry: GeminiKey) {
        update { settings in
            settings.keys.removeAll { $0.id == entry.id }
            if settings.activeId == entry.id { settings.activeId = settings.keys.first?.id ?? "" }
        }
    }

    private func checkKey() async {
        let current = model.settings
        checking = true
        checkResult = nil
        defer { checking = false }
        let message: String
        do { message = "Gemini \(try await model.api.check(current.activeKey)) đã phản hồi." }
        catch { message = error.localizedDescription }
        if model.settings.activeId == current.activeId { checkResult = message }
    }
}

private struct AddGeminiKeyView: View {
    let save: (String, String) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var key = ""
    @State private var error: String?
    @FocusState private var field: Field?

    private enum Field { case name, key }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Tên gợi nhớ (không bắt buộc)").font(.subheadline.weight(.semibold))
                        TextField("Ví dụ: Key cá nhân", text: $name)
                            .accessibilityLabel("Tên gợi nhớ")
                            .focused($field, equals: .name)
                            .submitLabel(.next)
                            .onSubmit { field = .key }
                            .studyInput(focused: field == .name)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Gemini API key").font(.subheadline.weight(.semibold))
                        SecureField("Dán API key", text: $key)
                            .accessibilityLabel("Gemini API key")
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .focused($field, equals: .key)
                            .submitLabel(.done)
                            .onSubmit { field = nil }
                            .studyInput(focused: field == .key)
                        if let studio = URL(string: "https://aistudio.google.com/app/apikey") {
                            Link(destination: studio) {
                                Label("Lấy key từ Google AI Studio", systemImage: "arrow.up.right")
                                    .font(.subheadline)
                            }
                        }
                    }
                    if let error { Text(error).font(.callout).foregroundStyle(.red) }
                    Button(action: saveKey) {
                        Label("Lưu API key", systemImage: "checkmark")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(StudyButton())
                    .disabled(key.isBlank)
                }
                .padding(StudyTheme.margin)
                .frame(maxWidth: 600)
                .frame(maxWidth: .infinity)
            }
            .studyKeyboard(visible: field != nil) { field = nil }
            .background(StudyTheme.background.ignoresSafeArea())
            .navigationTitle("Thêm API key")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Hủy") { dismiss() } }
            }
        }
    }

    private func saveKey() {
        guard !key.isBlank else { return }
        field = nil
        do {
            try save(name.trimmed, key.trimmed)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
