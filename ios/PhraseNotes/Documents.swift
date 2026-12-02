import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct DocumentLibraryView: View {
    let model: Workspace
    @State private var creating = false
    @State private var importing = false
    @State private var deleting: PhraseDocument?
    @State private var confirmDelete = false

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                StudyHero(title: "Thư viện", subtitle: "Đọc, lưu cụm từ và quay lại ôn khi cần.", icon: "book.closed") {
                    ViewThatFits {
                        HStack(spacing: 8) { libraryActions }
                        VStack(alignment: .leading, spacing: 8) { libraryActions }
                    }
                    .padding(.top, 4)
                }
                HStack(alignment: .firstTextBaseline) {
                    Text("Tài liệu của bạn").font(.title3.bold()).accessibilityAddTraits(.isHeader)
                    Spacer()
                    Text(model.documents.count.formatted())
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("\(model.documents.count) tài liệu")
                }
                .padding(.top, 8)
                if model.documents.isEmpty {
                    ContentUnavailableView("Chưa có tài liệu", systemImage: "book.closed",
                                           description: Text("Thêm một đoạn tiếng Anh để bắt đầu ghi chú."))
                        .modifier(StudyCard(padding: 6))
                }
                ForEach(model.documents) { item in
                    documentRow(item)
                }
            }
            .padding(.horizontal, StudyTheme.margin)
            .padding(.top, 8)
            .padding(.bottom, 24)
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity)
        }
        .refreshable { await model.refresh() }
        .sheet(isPresented: $creating) { NewDocumentView(model: model) }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            switch result {
            case .success(let url): Task { await model.importFile(url) }
            case .failure(let error): model.error = error.localizedDescription
            }
        }
        .confirmationDialog("Xóa tài liệu \(deleting?.title ?? "")?", isPresented: $confirmDelete, titleVisibility: .visible) {
            if let deleting {
                Button("Xóa tài liệu", role: .destructive) { Task { await model.delete(deleting) } }
            }
        }
    }

    @ViewBuilder private var libraryActions: some View {
        Button("Tài liệu mới", systemImage: "plus") { creating = true }
            .buttonStyle(StudyButton(kind: .bright))
        Button("Nhập JSON", systemImage: "arrow.down.document") { importing = true }
            .font(.subheadline.bold())
            .padding(.horizontal, 12)
            .frame(minHeight: 46)
            .foregroundStyle(.white)
            .background(.white.opacity(0.14), in: .rect(cornerRadius: 14))
            .buttonStyle(.plain)
            .disabled(model.busy)
    }

    private func documentRow(_ item: PhraseDocument) -> some View {
        HStack(spacing: 8) {
            Button {
                Task { await model.open(item) }
            } label: {
                HStack(spacing: 13) {
                    StudySymbol(name: "doc.text")
                    VStack(alignment: .leading, spacing: 6) {
                        Text(item.title).font(.headline).foregroundStyle(.primary)
                        Text("\(item.annotations.count) vùng tô · \(item.updatedAt.prefix(10))")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(model.busy)
            Menu("Tùy chọn tài liệu", systemImage: "ellipsis") {
                Button("Xóa tài liệu", systemImage: "trash", role: .destructive) {
                    deleting = item
                    confirmDelete = true
                }
            }
            .labelStyle(.iconOnly)
            .frame(width: 44, height: 44)
            .disabled(model.busy)
        }
        .modifier(StudyCard(padding: 13))
    }
}

private struct NewDocumentView: View {
    let model: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var text = ""
    @FocusState private var field: Field?

    private enum Field { case title, source }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 7) {
                        Text("Tên tài liệu").font(.subheadline.weight(.semibold))
                        TextField("Ví dụ: Ghi chú đọc hôm nay", text: $title)
                            .accessibilityLabel("Tên tài liệu")
                            .focused($field, equals: .title)
                            .submitLabel(.next)
                            .onSubmit { field = .source }
                            .studyInput(focused: field == .title)
                    }
                    VStack(alignment: .leading, spacing: 7) {
                        Text("Văn bản tiếng Anh").font(.subheadline.weight(.semibold))
                        TextEditor(text: $text)
                            .accessibilityLabel("Văn bản tiếng Anh")
                            .focused($field, equals: .source)
                            .studyEditor("Dán hoặc nhập đoạn tiếng Anh", empty: text.isEmpty,
                                         focused: field == .source, minHeight: 170)
                        Text("\(text.utf16Count.formatted()) / 30.000 ký tự")
                            .font(.footnote.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    if let error = model.error { Text(error).font(.footnote).foregroundStyle(.red) }
                    if let error = model.saveError { Text(error.localizedDescription).font(.footnote).foregroundStyle(.red) }
                    Button {
                        field = nil
                        Task {
                            let previous = model.document?.id
                            await model.create(source: text, title: title)
                            if model.document?.id != previous { dismiss() }
                        }
                    } label: {
                        Label(model.busy ? "Đang tạo…" : "Bắt đầu ghi chú", systemImage: "arrow.right")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(StudyButton())
                    .disabled(model.busy || text.isBlank || text.utf16Count > 30_000)
                }
                .padding(StudyTheme.margin)
                .frame(maxWidth: 650)
                .frame(maxWidth: .infinity)
            }
            .studyKeyboard(visible: field != nil) { field = nil }
            .background(StudyTheme.background.ignoresSafeArea())
            .navigationTitle("Tài liệu mới")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Hủy") { dismiss() }.disabled(model.busy) }
            }
            .interactiveDismissDisabled(model.busy)
        }
    }
}

struct ExportDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    let data: Data

    init(_ item: PhraseDocument) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        data = try encoder.encode(item)
    }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        self.data = data
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

private enum NoteFilter: String, CaseIterable, Identifiable {
    case all = "Tất cả", empty = "Chưa có nghĩa", review = "Cần xem lại"
    var id: String { rawValue }
}

private enum DocumentSection: String, CaseIterable {
    case source = "Văn bản"
    case notes = "Ghi chú"
    case translation = "Bản dịch"
}

struct DocumentView: View {
    let model: Workspace
    @State private var audio = AudioSession()
    @State private var section = DocumentSection.source
    @State private var sourceJump: SourceJump?
    @State private var shade = highlightColors[0]
    @State private var notesHidden = true
    @State private var query = ""
    @State private var filter = NoteFilter.all
    @State private var searching = false
    @State private var searchChoice: SearchChoice?
    @State private var readingSettings = false
    @State private var renaming = false
    @State private var copying = false
    @State private var flashcards = false
    @State private var exporting = false
    @State private var export: ExportDocument?
    @State private var editing: Annotation?
    @State private var undo: Annotation?
    @State private var undoTask: Task<Void, Never>?
    @Environment(\.horizontalSizeClass) private var horizontalSize
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var textSize
    @FocusState private var field: Field?

    private enum Field { case noteSearch, translation, shade }

    var body: some View {
        if let document = model.document {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ModelMessages(model: model)
                    if let error = audio.error { Text(error).font(.callout).foregroundStyle(.red) }
                    documentHeader(document)
                    switch section {
                    case .source: reading(document)
                    case .notes: notes(document)
                    case .translation: translation
                    }
                }
                .padding(.horizontal, StudyTheme.margin)
                .padding(.top, 12)
                .padding(.bottom, 20)
                .frame(maxWidth: 760)
                .frame(maxWidth: .infinity)
            }
            .id(section)
            .background(StudyTheme.background.ignoresSafeArea())
            .safeAreaInset(edge: .top, spacing: 0) { sectionPicker }
            .safeAreaInset(edge: .bottom, spacing: 0) { undoBar }
            .studyKeyboard(visible: field == .noteSearch || field == .translation) { field = nil }
            .onChange(of: model.sourceTarget?.id, initial: true) { _, _ in
                if let source = model.sourceTarget, source.documentId == document.id,
                   source.start >= 0, source.end > source.start, source.end <= document.sourceText.utf16Count {
                    reveal(NSRange(location: source.start, length: source.end - source.start))
                }
            }
            .navigationTitle("Tài liệu")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button("Tìm trong văn bản", systemImage: "magnifyingglass") { searching = true }
                    documentMenu(document)
                }
            }
            .sheet(isPresented: $searching, onDismiss: applySearchChoice) {
                PhraseSearchView(source: document.sourceText) { searchChoice = $0 }
            }
            .sheet(isPresented: $readingSettings) { readingSettingsSheet(document) }
            .sheet(isPresented: $renaming) {
                RenameDocumentView(title: document.title) { title in model.change { $0.title = title } }
            }
            .sheet(isPresented: $copying) { CopyDocumentView(model: model, document: document) }
            .sheet(isPresented: $flashcards) {
                FlashcardsView(cards: document.annotations
                    .filter { !$0.meaning.isBlank }
                    .sorted { $0.start < $1.start }
                    .map { Flashcard(id: $0.id, phrase: $0.quote, meaning: $0.meaning) })
            }
            .sheet(item: $editing) { annotation in
                NoteEditor(annotation: annotation, review: annotation.currentReview,
                           isSaved: document.annotations.contains { $0.id == annotation.id },
                           addToPractice: { note in await model.addAnnotation(note, from: document) },
                           save: updateNote, remove: removeNote)
            }
            .fileExporter(isPresented: $exporting, document: export, contentType: .json, defaultFilename: "phrase-notes") { result in
                switch result {
                case .success: model.notice = "Đã xuất tài liệu JSON."
                case .failure(let error): model.error = error.localizedDescription
                }
            }
            .onDisappear {
                audio.stop()
                Task { _ = await model.flush() }
            }
            .onChange(of: phase) { _, value in if value == .background { audio.stop() } }
        }
    }

    private var sectionPicker: some View {
        let selected = Binding(get: { section }, set: { value in
            field = nil
            sourceJump = nil
            section = value
        })
        return Group {
            if textSize.isAccessibilitySize {
                Picker("Nội dung", selection: selected) { sectionOptions }
                    .pickerStyle(.menu)
            } else {
                Picker("Nội dung", selection: selected) { sectionOptions }
                    .pickerStyle(.segmented)
            }
        }
        .frame(maxWidth: 760)
        .padding(.horizontal, StudyTheme.margin)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity)
        .background(StudyTheme.background)
    }

    private var sectionOptions: some View {
        ForEach(DocumentSection.allCases, id: \.self) { Text($0.rawValue).tag($0) }
    }

    @ViewBuilder private var undoBar: some View {
        if let undo {
            HStack {
                Text("Đã xóa vùng tô").font(.callout)
                Spacer()
                Button("Hoàn tác") {
                    model.change { $0.annotations.append(undo) }
                    self.undo = nil
                    undoTask?.cancel()
                }
                .fontWeight(.semibold)
            }
            .padding(.horizontal, StudyTheme.margin)
            .padding(.vertical, 8)
            .background(.regularMaterial)
        }
    }

    private func documentHeader(_ document: PhraseDocument) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(document.title.isBlank ? "Tài liệu chưa đặt tên" : document.title)
                .font(.system(.title2, design: .serif).bold())
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            if let error = model.saveError {
                Text(error.localizedDescription).font(.callout).foregroundStyle(.red)
                ViewThatFits {
                    HStack { recoveryButtons(error) }
                    VStack(alignment: .leading) { recoveryButtons(error) }
                }
            }
        }
    }

    private func documentMenu(_ document: PhraseDocument) -> some View {
        Menu("Tùy chọn tài liệu", systemImage: "ellipsis.circle") {
            Section {
                Button("Flashcard", systemImage: "rectangle.on.rectangle") { flashcards = true }
                    .disabled(!document.annotations.contains { !$0.meaning.isEmpty })
                Button("Shadowing", systemImage: "waveform") { Task { await model.openShadowing() } }
                    .disabled(model.busy)
                Button("Đánh giá với Gemini", systemImage: "sparkles") { Task { await model.reviewDocument() } }
                    .disabled(model.busy || document.annotations.isEmpty)
            }
            Section {
                Button(notesHidden ? "Hiện ghi chú trong văn bản" : "Ẩn ghi chú trong văn bản",
                       systemImage: notesHidden ? "eye" : "eye.slash") { notesHidden.toggle() }
                Button("Hiển thị văn bản và màu tô", systemImage: "textformat.size") { readingSettings = true }
            }
            Section {
                Button("Đổi tên", systemImage: "pencil") { renaming = true }
                Button("Xuất JSON", systemImage: "square.and.arrow.up") {
                    do { export = try ExportDocument(document); exporting = true }
                    catch { model.error = error.localizedDescription }
                }
                Button("Sao chép để sửa văn bản", systemImage: "document.on.document") { copying = true }
                    .disabled(model.busy)
            }
        }
    }

    @ViewBuilder private func recoveryButtons(_ error: Error) -> some View {
        if isConflict(error) {
            Button("Lưu thành bản sao") { Task { await model.copyDraft() } }.disabled(model.busy)
        } else {
            Button("Thử lưu lại") { Task { _ = await model.flush() } }.disabled(model.saving)
        }
        Button("Tải bản đã lưu") { Task { await model.reload() } }.disabled(model.busy)
    }

    private func readingSettingsSheet(_ document: PhraseDocument) -> some View {
        NavigationStack {
            Form {
                Section("Khoảng cách") {
                    Button(document.spacing == "wide" ? "Dùng khoảng cách thường" : "Dùng khoảng cách rộng") {
                        model.change {
                            let wide = $0.spacing == "wide"
                            $0.spacing = wide ? "normal" : "wide"
                            $0.lineSpacing = wide ? 68 : 112
                            $0.wordSpacing = wide ? 0.08 : 0.14
                        }
                    }
                    Text("Khoảng cách dòng")
                    Slider(value: Binding(get: {
                        let current = model.document ?? document
                        return current.lineSpacing ?? (current.spacing == "wide" ? 112 : 68)
                    }, set: { value in model.change { $0.lineSpacing = value } }),
                    in: 48...160, step: 4)
                    .accessibilityLabel("Khoảng cách dòng")
                    Text("Khoảng cách từ")
                    Slider(value: Binding(get: {
                        let current = model.document ?? document
                        return current.wordSpacing ?? (current.spacing == "wide" ? 0.14 : 0.08)
                    }, set: { value in model.change { $0.wordSpacing = value } }),
                    in: 0...0.5, step: 0.02)
                    .accessibilityLabel("Khoảng cách từ")
                }
                ShadePicker(value: $shade, label: "Màu tô mặc định", focus: $field, field: .shade)
            }
            .studyKeyboard(visible: field == .shade) { field = nil }
            .navigationTitle("Hiển thị văn bản")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) {
                Button("Xong") { readingSettings = false }.disabled(!isHexColor(shade))
            } }
            .interactiveDismissDisabled(!isHexColor(shade))
        }
    }

    private func reading(_ document: PhraseDocument) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            if sourceJump == nil {
                Text("Nhấn giữ để chọn cụm.").font(.footnote).foregroundStyle(.secondary)
            }
            ForEach(SourceParagraph.split(document.sourceText)) { paragraph in
                let marks = document.annotations.filter { paragraph.contains($0.range) }
                VStack(alignment: .leading, spacing: 8) {
                    if !notesHidden { inline(marks, placement: .above) }
                    if !notesHidden && horizontalSize == .regular &&
                        marks.contains(where: { $0.notes["right"] != nil || ($0.extraNotes ?? []).contains { $0.placement == .right } }) {
                        HStack(alignment: .top, spacing: 18) {
                            sourceView(paragraph, marks: marks, document: document)
                            inline(marks, placement: .right)
                                .frame(maxWidth: 220, alignment: .leading)
                        }
                    } else {
                        sourceView(paragraph, marks: marks, document: document)
                        if !notesHidden { inline(marks, placement: .right) }
                    }
                    if !notesHidden { inline(marks, placement: .below) }
                }
                .modifier(StudyCard(padding: 14))
            }
        }
    }

    private func sourceView(_ paragraph: SourceParagraph, marks: [Annotation], document: PhraseDocument) -> some View {
        SelectableSource(paragraph: paragraph, marks: marks, focus: sourceJump?.range, jump: sourceJump,
                         lineSpacing: document.lineSpacing ?? (document.spacing == "wide" ? 112 : 68),
                         wordSpacing: document.wordSpacing ?? (document.spacing == "wide" ? 0.14 : 0.08),
                         textStyle: .title3,
                         act: { range, action in apply(range, action: action) }, open: { editing = $0 })
    }

    @ViewBuilder private func inline(_ annotations: [Annotation], placement: Placement) -> some View {
        ForEach(annotations.sorted { $0.start < $1.start }) { annotation in
            if let note = annotation.notes[placement.rawValue] {
                inlineNote(annotation, text: note.text, color: note.color)
            }
            ForEach((annotation.extraNotes ?? []).filter { $0.placement == placement }) { note in
                inlineNote(annotation, text: note.text, color: note.color)
            }
        }
    }

    private func inlineNote(_ annotation: Annotation, text: String, color: String?) -> some View {
        Button { editing = annotation } label: {
            Text("\(annotation.quote) · \(text)")
                .font(.footnote)
                .multilineTextAlignment(.leading)
                .padding(7)
                .foregroundStyle(color.flatMap(UIColor.hex) == nil ? Color.primary : Color.black)
                .background(color.flatMap(UIColor.hex).map(Color.init(uiColor:)) ?? .clear,
                            in: RoundedRectangle(cornerRadius: 5))
        }.buttonStyle(.plain)
    }

    private var translation: some View {
        TextEditor(text: Binding(get: { model.document?.translationText ?? "" },
                                 set: { value in model.change { $0.translationText = value } }))
            .accessibilityLabel("Bản dịch tiếng Việt")
            .focused($field, equals: .translation)
            .studyEditor("Nhập bản dịch tiếng Việt", empty: model.document?.translationText.isEmpty ?? true,
                         focused: field == .translation, minHeight: 220)
    }

    private func notes(_ document: PhraseDocument) -> some View {
        LazyVStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
                    TextField("Tìm ghi chú", text: $query)
                        .focused($field, equals: .noteSearch)
                        .submitLabel(.search)
                        .onSubmit { field = nil }
                }
                .studyInput(focused: field == .noteSearch)
                Menu("Lọc ghi chú", systemImage: filter == .all
                     ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill") {
                    Picker("Lọc ghi chú", selection: $filter) {
                        ForEach(NoteFilter.allCases) { Text($0.rawValue).tag($0) }
                    }
                }
                .labelStyle(.iconOnly)
                .frame(width: 44, height: 44)
                .accessibilityValue(filter.rawValue)
            }
            let filtered = document.annotations.sorted { $0.start < $1.start }.filter(matches)
            if filtered.isEmpty {
                Text(document.annotations.isEmpty ? "Chưa có ghi chú." : "Không có ghi chú phù hợp.")
                    .foregroundStyle(.secondary)
            }
            ForEach(filtered) { noteRow($0, in: document) }
        }
    }

    private func noteRow(_ annotation: Annotation, in document: PhraseDocument) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 2) {
                Button { reveal(annotation.range) } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: "arrow.up.left").font(.footnote.weight(.semibold))
                        Text(annotation.quote).font(.headline)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(StudyTheme.accent)
                .accessibilityLabel("Đến đoạn gốc: \(annotation.quote)")
                Button("Sửa ghi chú", systemImage: "pencil") { editing = annotation }
                    .labelStyle(.iconOnly)
                    .frame(width: 44, height: 44)
                Menu("Thao tác ghi chú", systemImage: "ellipsis") {
                    Button("Thêm vào ôn", systemImage: "rectangle.on.rectangle") {
                        Task { await model.addAnnotation(annotation, from: document) }
                    }.disabled(model.practiceSaving)
                    Button("Nghe phát âm", systemImage: "speaker.wave.2") { audio.speak(annotation.quote) }
                }
                .labelStyle(.iconOnly)
                .frame(width: 44, height: 44)
            }
            ForEach(Placement.allCases) { placement in
                if let note = annotation.notes[placement.rawValue] {
                    noteDetail(placement, text: note.text)
                }
            }
            ForEach(annotation.extraNotes ?? []) { note in noteDetail(note.placement, text: note.text) }
            if let review = annotation.currentReview {
                Label(review.feedback, systemImage: "sparkles").font(.footnote).foregroundStyle(.secondary)
            }
        }
        .modifier(StudyCard(padding: 12))
    }

    private func noteDetail(_ placement: Placement, text: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(placement.title).font(.caption).foregroundStyle(.secondary)
            Text(text).font(.subheadline)
        }
    }

    private func matches(_ item: Annotation) -> Bool {
        guard query.isBlank || (item.quote + " " + item.meaning).localizedCaseInsensitiveContains(query) else { return false }
        switch filter {
        case .all: return true
        case .empty: return item.meaning.isEmpty
        case .review: return item.currentReview.map { $0.status != "correct" } ?? false
        }
    }

    private func reveal(_ range: NSRange) {
        field = nil
        sourceJump = SourceJump(range: range)
        section = .source
    }

    private func applySearchChoice() {
        guard let choice = searchChoice else { return }
        searchChoice = nil
        reveal(choice.range)
        if let action = choice.action { apply(choice.range, action: action) }
    }

    private func apply(_ range: NSRange, action: SourceAction) {
        guard let document = model.document, let span = Range(range, in: document.sourceText), !span.isEmpty else { return }
        let quote = String(document.sourceText[span])
        if action == .speak {
            audio.speak(quote)
            return
        }
        guard SourceParagraph.split(document.sourceText).contains(where: { $0.contains(range) }) else {
            model.error = "Hãy chọn cụm từ trong cùng một đoạn."
            return
        }
        var item = document.annotations.first(where: { $0.range == range })
            ?? Annotation(id: phraseID(), start: range.location, end: NSMaxRange(range),
                          quote: quote, color: shade, notes: [:])
        switch action {
        case .note: editing = item
        case .highlight:
            item.color = shade
            updateNote(item)
        case .speak: break
        }
    }

    private func updateNote(_ note: Annotation) {
        model.change { document in
            if let index = document.annotations.firstIndex(where: { $0.id == note.id }) {
                var updated = note
                updated.review = document.annotations[index].review
                document.annotations[index] = updated
            } else {
                document.annotations.append(note)
            }
        }
    }

    private func removeNote(_ note: Annotation) {
        model.change { $0.annotations.removeAll { $0.id == note.id } }
        undo = note
        undoTask?.cancel()
        undoTask = Task {
            do { try await Task.sleep(for: .seconds(5)); undo = nil } catch {}
        }
    }
}

extension UIColor {
    static func hex(_ value: String) -> UIColor? {
        guard isHexColor(value), let rgb = UInt32(value.dropFirst(), radix: 16) else { return nil }
        return UIColor(red: CGFloat((rgb >> 16) & 255) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                       blue: CGFloat(rgb & 255) / 255, alpha: 1)
    }
}

private struct ShadePicker<Field: Hashable>: View {
    @Binding var value: String
    let label: String
    let focus: FocusState<Field?>.Binding
    let field: Field
    @State private var custom = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.caption)
            HStack {
                ForEach(highlightColors, id: \.self) { color in
                    Button { value = color } label: {
                        Circle().fill(Color(uiColor: UIColor.hex(color) ?? .clear)).frame(width: 32, height: 32)
                            .overlay { if color == value { Image(systemName: "checkmark").foregroundStyle(.black) } }
                    }.buttonStyle(.plain).accessibilityLabel("Màu \(color)")
                }
                Button("Tùy chỉnh") {
                    custom.toggle()
                    if !custom, focus.wrappedValue == field { focus.wrappedValue = nil }
                }
            }
            if custom {
                TextField("#RRGGBB", text: $value)
                    .accessibilityLabel("Mã màu cho \(label)")
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .focused(focus, equals: field)
                    .submitLabel(.done)
                    .onSubmit { focus.wrappedValue = nil }
                    .studyInput(focused: focus.wrappedValue == field)
                if !isHexColor(value) { Text("Nhập màu theo dạng #RRGGBB.").foregroundStyle(.red) }
            }
        }
    }
}

private struct SearchChoice {
    let range: NSRange
    var action: SourceAction? = nil
}

private struct PhraseSearchView: View {
    let source: String
    let choose: (SearchChoice) -> Void
    private let paragraphs: [SourceParagraph]
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @FocusState private var searchFocused: Bool

    init(source: String, choose: @escaping (SearchChoice) -> Void) {
        self.source = source
        self.choose = choose
        paragraphs = SourceParagraph.split(source)
    }

    var body: some View {
        NavigationStack {
            List {
                let results = matches
                if query.isBlank {
                    ContentUnavailableView("Tìm cụm từ", systemImage: "magnifyingglass",
                                           description: Text("Nhập từ hoặc cụm cần tìm trong văn bản."))
                } else if results.isEmpty {
                    ContentUnavailableView.search(text: query)
                }
                ForEach(results, id: \.location) { range in
                    if let snippet = snippet(for: range) {
                        HStack(alignment: .center, spacing: 6) {
                            SelectableSource(paragraph: snippet, focus: range, act: { selected, action in
                                submit(selected, action: action)
                            })
                            Menu("Thao tác với cụm từ", systemImage: "ellipsis") {
                                Button("Đến đoạn gốc", systemImage: "arrow.up.left") { submit(range) }
                                ForEach(SourceAction.allCases) { action in
                                    Button(action.title, systemImage: action.symbol) { submit(range, action: action) }
                                }
                            }
                            .labelStyle(.iconOnly)
                            .frame(width: 44, height: 44)
                            .foregroundStyle(StudyTheme.accent)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
                    TextField("Tìm trong văn bản", text: $query)
                        .focused($searchFocused)
                        .submitLabel(.search)
                        .onSubmit { searchFocused = false }
                    if !query.isEmpty {
                        Button("Xóa tìm kiếm", systemImage: "xmark.circle.fill") { query = "" }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.plain)
                    }
                }
                .studyInput(focused: searchFocused)
                .padding(.horizontal, StudyTheme.margin)
                .padding(.vertical, 8)
                .background(StudyTheme.background)
            }
            .studyKeyboard(visible: searchFocused) { searchFocused = false }
            .scrollContentBackground(.hidden)
            .background(StudyTheme.background.ignoresSafeArea())
            .navigationTitle("Tìm cụm từ")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Đóng") { dismiss() } } }
        }
    }

    private func submit(_ range: NSRange, action: SourceAction? = nil) {
        searchFocused = false
        choose(SearchChoice(range: range, action: action))
        dismiss()
    }

    private func snippet(for range: NSRange) -> SourceParagraph? {
        guard let paragraph = paragraphs.first(where: { $0.contains(range) }) else { return nil }
        let text = paragraph.text as NSString
        let start = max(0, range.location - paragraph.id - 28)
        let end = min(text.length, NSMaxRange(range) - paragraph.id + 28)
        let slice = text.rangeOfComposedCharacterSequences(for: NSRange(location: start, length: end - start))
        return SourceParagraph(id: paragraph.id + slice.location, text: text.substring(with: slice))
    }

    private var matches: [NSRange] {
        let search = query.trimmed
        guard !search.isEmpty else { return [] }
        let text = source as NSString
        var matches: [NSRange] = []
        var cursor = 0
        while cursor < text.length && matches.count < 100 {
            let match = text.range(of: search, options: .caseInsensitive,
                                     range: NSRange(location: cursor, length: text.length - cursor))
            guard match.location != NSNotFound, match.length > 0 else { break }
            if paragraphs.contains(where: { $0.contains(match) }) && Range(match, in: source) != nil {
                matches.append(match)
            }
            cursor = NSMaxRange(match)
        }
        return matches
    }
}

private struct CopyDocumentView: View {
    let model: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var title: String
    @State private var text: String
    @FocusState private var field: Field?

    private enum Field { case title, source }

    init(model: Workspace, document: PhraseDocument) {
        self.model = model
        _title = State(initialValue: document.title + " (bản sao)")
        _text = State(initialValue: document.sourceText)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Tên bản sao") {
                    TextField("Nhập tên bản sao", text: $title)
                        .accessibilityLabel("Tên bản sao")
                        .focused($field, equals: .title)
                        .submitLabel(.next)
                        .onSubmit { field = .source }
                        .studyInput(focused: field == .title)
                }
                Section("Văn bản tiếng Anh") {
                    TextEditor(text: $text)
                        .accessibilityLabel("Văn bản tiếng Anh")
                        .focused($field, equals: .source)
                        .studyEditor("Dán hoặc nhập đoạn tiếng Anh", empty: text.isEmpty,
                                     focused: field == .source, minHeight: 180)
                }
                if let error = model.error { Text(error).foregroundStyle(.red) }
                if model.busy { ProgressView() }
            }
            .studyKeyboard(visible: field != nil) { field = nil }
            .scrollContentBackground(.hidden)
            .background(StudyTheme.background.ignoresSafeArea())
            .navigationTitle("Sao chép văn bản")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Hủy") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Tạo") {
                        field = nil
                        Task {
                            let old = model.document?.id
                            await model.create(source: text, title: title)
                            if model.document?.id != old { dismiss() }
                        }
                    }.disabled(model.busy || text.isBlank || text.utf16Count > 30_000)
                }
            }
        }
    }
}

private struct NoteEditor: View {
    let annotation: Annotation
    let review: NoteReview?
    let isSaved: Bool
    let addToPractice: (Annotation) async -> Bool
    let save: (Annotation) -> Void
    let remove: (Annotation) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var audio = AudioSession()
    @State private var position = Placement.above
    @State private var extraID: String?
    @State private var text = ""
    @State private var noteColor = highlightColors[1]
    @State private var color = highlightColors[0]
    @State private var confirming = false
    @State private var status: String?
    @State private var addingToPractice = false
    @FocusState private var field: Field?

    private enum Field { case note, noteColor, markColor }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Text(annotation.quote).font(.headline).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 8)
                        Button("Nghe phát âm", systemImage: "speaker.wave.2") { audio.speak(annotation.quote) }
                            .labelStyle(.iconOnly)
                            .frame(width: 44, height: 44)
                            .buttonStyle(.plain)
                            .foregroundStyle(StudyTheme.accent)
                    }
                    if let review { Label(review.feedback, systemImage: "sparkles").font(.footnote) }
                    if let error = audio.error { Text(error).foregroundStyle(.red) }
                }
                Section("Nghĩa hoặc ghi chú") {
                    TextEditor(text: $text)
                        .accessibilityLabel("Nội dung ghi chú")
                        .focused($field, equals: .note)
                        .studyEditor("Nhập nghĩa hoặc ghi chú", empty: text.isEmpty,
                                     focused: field == .note, minHeight: 100)
                    if text.utf16Count > 450 {
                        Text("\(text.utf16Count) / 500 ký tự")
                            .font(.footnote)
                            .foregroundStyle(text.utf16Count > 500 ? Color.red : .secondary)
                    }
                }
                Section {
                    DisclosureGroup("Vị trí và màu") {
                        Picker("Vị trí", selection: Binding(get: { position }, set: { new in
                            if extraID == nil { load(new, id: nil) } else { position = new }
                        })) {
                            ForEach(Placement.allCases) { Text($0.title).tag($0) }
                        }
                        Menu("Chọn ghi chú") {
                            Button("Ghi chú chính") { load(position, id: nil) }
                            ForEach(annotation.extraNotes ?? []) { note in
                                Button(String(note.text.prefix(60))) { load(note.placement, id: note.id) }
                            }
                            Button("Thêm ghi chú phụ") { load(position, id: phraseID()) }
                                .disabled((annotation.extraNotes ?? []).count >= 100)
                        }
                        ShadePicker(value: $noteColor, label: "Màu ghi chú", focus: $field, field: .noteColor)
                        ShadePicker(value: $color, label: "Màu tô", focus: $field, field: .markColor)
                        Button("Chỉ lưu màu tô", systemImage: "highlighter") {
                            var item = annotation
                            item.color = color
                            save(item)
                            dismiss()
                        }.disabled(!isHexColor(color) || (isSaved && color == annotation.color))
                    }
                }
                Section {
                    Button("Thêm vào ôn", systemImage: "rectangle.on.rectangle") {
                        let item = canSave ? updated() : annotation
                        addingToPractice = true
                        status = nil
                        Task {
                            let added = await addToPractice(item)
                            status = added ? "Đã thêm vào thư viện ôn." : "Chưa lưu được. Hãy thử lại."
                            addingToPractice = false
                        }
                    }.disabled(addingToPractice)
                    if let status { Text(status).font(.footnote).foregroundStyle(.secondary) }
                    if existing {
                        Button("Xóa ghi chú này", role: .destructive) {
                            var item = annotation
                            if let extraID { item.extraNotes?.removeAll { $0.id == extraID } }
                            else { item.notes.removeValue(forKey: position.rawValue) }
                            save(item)
                            dismiss()
                        }
                    }
                    if isSaved {
                        Button("Xóa vùng tô", systemImage: "trash", role: .destructive) { confirming = true }
                    }
                }
            }
            .studyKeyboard(visible: field != nil) { field = nil }
            .scrollContentBackground(.hidden)
            .background(StudyTheme.background.ignoresSafeArea())
            .navigationTitle("Ghi chú cụm từ")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Đóng") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Lưu") { save(updated()); dismiss() }.disabled(!canSave)
                }
            }
            .confirmationDialog("Xóa vùng tô và ghi chú?", isPresented: $confirming, titleVisibility: .visible) {
                Button("Xóa", role: .destructive) { remove(annotation); dismiss() }
            }
            .onAppear {
                color = annotation.color
                if let placement = Placement.allCases.first(where: { annotation.notes[$0.rawValue] != nil }) { load(placement, id: nil) }
                else if let note = annotation.extraNotes?.first { load(note.placement, id: note.id) }
                else { load(.above, id: nil) }
            }
            .onDisappear { audio.stop() }
        }
    }

    private var canSave: Bool { !text.isBlank && text.utf16Count <= 500 && isHexColor(noteColor) && isHexColor(color) }
    private var existing: Bool {
        if let extraID { return annotation.extraNotes?.contains(where: { $0.id == extraID }) == true }
        return annotation.notes[position.rawValue] != nil
    }

    private func load(_ position: Placement, id: String?) {
        self.position = position
        extraID = id
        if let id {
            let note = annotation.extraNotes?.first { $0.id == id }
            text = note?.text ?? ""
            noteColor = note?.color.flatMap { isHexColor($0) ? $0 : nil } ?? highlightColors[1]
        } else {
            let note = annotation.notes[position.rawValue]
            text = note?.text ?? ""
            noteColor = note?.color.flatMap { isHexColor($0) ? $0 : nil } ?? highlightColors[1]
        }
    }

    private func updated() -> Annotation {
        var item = annotation
        item.color = color
        if let extraID {
            var notes = item.extraNotes ?? []
            let note = ExtraNote(id: extraID, placement: position, text: text, color: noteColor)
            if let index = notes.firstIndex(where: { $0.id == extraID }) { notes[index] = note }
            else { notes.append(note) }
            item.extraNotes = notes
        } else {
            item.notes[position.rawValue] = PhraseNote(text: text, color: noteColor)
        }
        return item
    }
}


private struct RenameDocumentView: View {
    let save: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var title: String
    @FocusState private var focused: Bool

    init(title: String, save: @escaping (String) -> Void) {
        _title = State(initialValue: title)
        self.save = save
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                TextField("Tên tài liệu", text: $title)
                    .focused($focused)
                    .submitLabel(.done)
                    .onSubmit { focused = false }
                    .studyInput(focused: focused)
                    .padding(StudyTheme.margin)
                    .frame(maxWidth: 600)
                    .frame(maxWidth: .infinity)
            }
            .studyKeyboard(visible: focused) { focused = false }
            .background(StudyTheme.background.ignoresSafeArea())
            .navigationTitle("Đổi tên tài liệu")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Hủy") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Lưu") {
                        save(title.trimmed)
                        dismiss()
                    }.disabled(title.isBlank)
                }
            }
        }
    }
}
