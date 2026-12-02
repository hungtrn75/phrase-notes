import SwiftUI

private enum PracticeSelection: String, CaseIterable, Identifiable {
    case mixed, recall, translation, speaking
    var id: String { rawValue }
    var title: String { PracticeMode(rawValue: rawValue)?.title ?? "Tự nhớ và dịch" }
    var modes: [PracticeMode] { PracticeMode(rawValue: rawValue).map { [$0] } ?? [.recall, .translation] }
}

private struct Exercise: Identifiable {
    let task: PracticeTask
    let question: Question
    var id: String { task.id }
}

struct PracticeView: View {
    let model: Workspace
    let showSettings: () -> Void
    @State private var mode = PracticeSelection.mixed
    @State private var showingFlashcards = false
    @State private var addingChunks = false
    @State private var exercises: [Exercise] = []
    @State private var results: [PracticeFeedback] = []
    @State private var level = EnglishLevel.B1
    @State private var editing: Chunk?
    @State private var deleting: Chunk?
    @State private var confirmDelete = false
    @FocusState private var answerFocused: Bool

    var body: some View {
        List {
            if let error = model.practiceSyncError {
                Text(error).foregroundStyle(.red)
                Button("Thử lại") { model.practiceRetry += 1 }
            }
            if model.settings.activeKey.isEmpty && !exercises.isEmpty {
                Button("Chọn Gemini API key", systemImage: "key", action: showSettings)
            }
            if exercises.indices.contains(results.count) {
                let exercise = exercises[results.count]
                exerciseSection(exercise)
            } else if !exercises.isEmpty {
                resultsSection
            } else if model.practiceReady {
                librarySections
            } else if model.practiceSyncError == nil {
                ProgressView("Đang đồng bộ thư viện cụm từ…")
            }
        }
        .listStyle(.insetGrouped)
        .studyKeyboard(visible: answerFocused) { answerFocused = false }
        .scrollContentBackground(.hidden)
        .background(StudyTheme.background.ignoresSafeArea())
        .sheet(isPresented: $showingFlashcards) {
            let cards = model.library.chunks.filter { !$0.context.isBlank }
                .map { Flashcard(id: $0.id, phrase: $0.phrase, meaning: $0.context) }
            FlashcardsView(cards: cards, saveRating: saveFlashcard)
        }
        .sheet(isPresented: $addingChunks) {
            AddChunksView(model: model)
        }
        .sheet(item: $editing) { chunk in
            EditChunkView(model: model, chunk: chunk)
        }
        .confirmationDialog("Xóa cụm và kết quả ôn của cụm này?", isPresented: $confirmDelete, titleVisibility: .visible) {
            if let deleting {
                Button("Xóa", role: .destructive) {
                    Task {
                        do { try await model.updateLibrary { $0.remove(deleting.id) } }
                        catch { model.error = error.localizedDescription }
                    }
                }
            }
        }
    }

    @ViewBuilder private var librarySections: some View {
        let due = model.library.dueTasks()
        let today = model.library.dailyTasks(from: due)
        let weak = model.library.issues.filter { $0.count >= 2 }.sorted { ($0.count, $0.lastSeen) > ($1.count, $1.lastSeen) }
        Section {
            Button {
                showingFlashcards = true
            } label: {
                HStack(spacing: 12) {
                    StudySymbol(name: "rectangle.on.rectangle")
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Flashcard").font(.headline)
                        Text("Tự nhớ nghĩa và vuốt để đánh dấu.").font(.subheadline).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.forward").font(.footnote.bold()).foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
                .foregroundStyle(.primary)
            }
            .disabled(model.practiceSaving || !model.library.chunks.contains { !$0.context.isBlank })
        }

        Section("Ôn với Gemini") {
            if model.settings.activeKey.isEmpty {
                Button("Thiết lập Gemini", systemImage: "key", action: showSettings)
            } else {
                Button {
                    start(today)
                } label: {
                    HStack {
                        Label("Ôn hôm nay", systemImage: "calendar")
                        Spacer()
                        Text(today.isEmpty ? "Đã xong" : "\(today.count) câu")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                .disabled(today.isEmpty || model.busy || model.practiceSaving)
                Picker("Kiểu luyện thêm", selection: $mode) {
                    ForEach(PracticeSelection.allCases) { Text($0.title).tag($0) }
                }
                Button("Bắt đầu luyện thêm", systemImage: "arrow.right") {
                    let tasks = mode.modes.flatMap { skill in
                        model.library.chunks.map { PracticeTask(chunk: $0, mode: skill) }.sorted {
                            (model.library.progress[$0.id]?.reviewedAt ?? 0) < (model.library.progress[$1.id]?.reviewedAt ?? 0)
                        }.prefix(skill == .speaking ? 2 : 4)
                    }
                    start(tasks)
                }
                .disabled(model.busy || model.practiceSaving || model.library.chunks.isEmpty)
                Button(action: showSettings) {
                    Label("Trình độ · \(model.settings.englishLevel.rawValue)", systemImage: "slider.horizontal.3")
                }
            }
        }
        if !weak.isEmpty {
            Section("Lỗi hay lặp") {
                ForEach(weak) { issue in
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(model.library.chunks.first { $0.id == issue.chunkId }?.phrase ?? "") · \(issue.count) lần").font(.headline)
                        Text(issue.note)
                    }
                }
                Button("Luyện những lỗi này") {
                    var seen = Set<String>()
                    let tasks = weak.compactMap { issue -> PracticeTask? in
                        guard let chunk = model.library.chunks.first(where: { $0.id == issue.chunkId }),
                              seen.insert(chunk.id).inserted else { return nil }
                        return PracticeTask(chunk: chunk, mode: .translation, focus: issue)
                    }
                    start(Array(tasks.prefix(5)))
                }.disabled(model.busy || model.practiceSaving)
            }
        }
        Section {
            Button("Thêm cụm", systemImage: "plus") { addingChunks = true }
                .disabled(model.busy || model.practiceSaving)
            if model.library.chunks.isEmpty { Text("Chưa có cụm từ.").foregroundStyle(.secondary) }
            ForEach(model.library.chunks) { chunk in
                VStack(alignment: .leading, spacing: 5) {
                    HStack(alignment: .center) {
                        Text(chunk.phrase).font(.headline)
                        Spacer(minLength: 8)
                        Menu("Tùy chọn cụm từ", systemImage: "ellipsis") {
                            Button("Sửa", systemImage: "pencil") { editing = chunk }
                            Button("Xóa", systemImage: "trash", role: .destructive) {
                                deleting = chunk
                                confirmDelete = true
                            }
                        }
                        .labelStyle(.iconOnly)
                        .frame(width: 44, height: 44)
                        .disabled(model.busy || model.practiceSaving)
                    }
                    if !chunk.context.isEmpty { Text(chunk.context).foregroundStyle(.secondary) }
                    ChunkSources(chunk: chunk, model: model)
                }
            }
        } header: {
            Text("Cụm từ của bạn · \(model.library.chunks.count)")
        }
    }

    private func saveFlashcard(_ card: Flashcard, _ rating: FlashcardRating) async throws {
        let now = milliseconds()
        try await model.updateLibrary { library in
            guard let chunk = library.chunks.first(where: { $0.id == card.id }),
                  chunk.phrase == card.phrase, chunk.context == card.meaning else {
                throw PhraseError("Cụm này đã thay đổi. Hãy mở lại bộ thẻ để tiếp tục.")
            }
            try library.recordReview(PracticeTask(chunk: chunk, mode: .recall), verdict: rating.verdict, now: now)
        }
    }

    @ViewBuilder private func exerciseSection(_ exercise: Exercise) -> some View {
        Section {
            Button("Về danh sách", action: reset).disabled(model.busy || model.practiceSaving)
            Text("Câu \(results.count + 1)/\(exercises.count) · \(exercise.task.mode.title) · \(level.rawValue)").font(.footnote)
            ChunkSources(chunk: exercise.task.chunk, model: model)
            if exercise.task.mode == .speaking {
                SpokenExerciseView(model: model, exercise: exercise, level: level) { result in
                    try await record(exercise, result)
                    results.append(result)
                }.id(exercise.id)
            } else {
                WrittenExerciseView(model: model, exercise: exercise, level: level, answerFocused: $answerFocused, save: { result in
                    try await record(exercise, result)
                }, advance: { results.append($0) }).id(exercise.id)
            }
        }
    }

    private var resultsSection: some View {
        let retry = zip(exercises, results).filter { $0.1.verdict != .correct }.map(\.0)
        return Section("Đã hoàn thành \(results.count) câu") {
            Text("\(results.count - retry.count) dùng đúng cụm · \(retry.count) cần ôn thêm")
            ForEach(retry) { exercise in Text("\(exercise.task.chunk.phrase) · \(exercise.task.mode.title)") }
            if !retry.isEmpty {
                Button("Luyện lại với đề mới") {
                    start(retry.map { item in
                        var task = item.task
                        task.avoid = item.question.question
                        return task
                    })
                }.disabled(model.busy || model.practiceSaving)
            }
            Button("Về danh sách", action: reset).disabled(model.busy || model.practiceSaving)
        }
    }

    private func start(_ tasks: [PracticeTask]) {
        guard !tasks.isEmpty else { return }
        Task {
            await model.perform {
                let key = model.settings.activeKey
                guard !key.isEmpty else { throw PhraseError("Hãy chọn Gemini API key trong Cài đặt.") }
                let selected = model.settings.englishLevel
                let questions = try await model.api.questions(tasks, level: selected, key: key)
                exercises = zip(tasks, questions).map { Exercise(task: $0.0, question: $0.1) }
                results = []
                level = selected
            }
        }
    }

    private func record(_ exercise: Exercise, _ result: PracticeFeedback) async throws {
        let now = milliseconds()
        try await model.updateLibrary { try $0.record(exercise.task, result, now: now) }
    }

    private func reset() {
        answerFocused = false
        exercises = []
        results = []
    }
}

private struct ChunkSources: View {
    let chunk: Chunk
    let model: Workspace

    var body: some View {
        if let sources = chunk.sources, !sources.isEmpty {
            DisclosureGroup("Ngữ cảnh gốc (\(sources.count))") {
                ForEach(sources) { source in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(source.sentence)
                        if !source.meaning.isEmpty { Text(source.meaning).foregroundStyle(.secondary) }
                        Button("Về đoạn gốc · \(source.title)") { Task { await model.openSource(source) } }
                            .buttonStyle(.borderless).disabled(model.busy || model.practiceSaving)
                    }.padding(.vertical, 4)
                }
            }
        }
    }
}

private struct AddChunksView: View {
    let model: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var input = ""
    @State private var error: String?
    @State private var saving = false
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextEditor(text: $input)
                        .accessibilityLabel("Cụm từ và nghĩa")
                        .focused($focused)
                        .studyEditor("Ví dụ: hand off | bàn giao", empty: input.isEmpty,
                                     focused: focused, minHeight: 140)
                        .disabled(saving)
                    if let error { Text(error).foregroundStyle(.red) }
                } footer: {
                    Text("Mỗi dòng một cụm. Thêm nghĩa sau dấu | hoặc dùng dòng gạch đầu dòng để giải thích cấu trúc có dấu +.")
                }
            }
            .studyKeyboard(visible: focused) { focused = false }
            .scrollContentBackground(.hidden)
            .background(StudyTheme.background.ignoresSafeArea())
            .navigationTitle("Thêm cụm")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Hủy") { dismiss() }.disabled(saving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(saving ? "Đang lưu…" : "Thêm", action: add)
                        .disabled(saving || input.isBlank || input.utf16Count > 40_000)
                }
            }
        }
        .interactiveDismissDisabled(saving)
    }

    private func add() {
        let batch = input
        focused = false
        error = nil
        saving = true
        Task {
            defer { saving = false }
            do {
                try await model.updateLibrary { _ = try $0.addBatch(batch) }
                model.notice = "Đã thêm cụm từ."
                dismiss()
            } catch { self.error = error.localizedDescription }
        }
    }
}

private struct EditChunkView: View {
    let model: Workspace
    @Environment(\.dismiss) private var dismiss
    @State var chunk: Chunk
    @State private var error: String?
    @FocusState private var field: Field?

    private enum Field { case phrase, context }

    var body: some View {
        NavigationStack {
            Form {
                Section("Cụm từ") {
                    TextField("Nhập cụm từ", text: $chunk.phrase)
                        .accessibilityLabel("Cụm từ")
                        .focused($field, equals: .phrase)
                        .submitLabel(.next)
                        .onSubmit { field = .context }
                        .studyInput(focused: field == .phrase)
                }
                Section("Nghĩa hoặc bối cảnh") {
                    TextEditor(text: $chunk.context)
                        .accessibilityLabel("Giải thích hoặc bối cảnh")
                        .focused($field, equals: .context)
                        .studyEditor("Nhập nghĩa hoặc ví dụ", empty: chunk.context.isEmpty,
                                     focused: field == .context, minHeight: 100)
                }
                if let error { Text(error).foregroundStyle(.red) }
            }
            .studyKeyboard(visible: field != nil) { field = nil }
            .scrollContentBackground(.hidden)
            .background(StudyTheme.background.ignoresSafeArea())
            .navigationTitle("Sửa cụm từ")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Hủy") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Lưu") {
                        field = nil
                        var next = chunk
                        next.phrase = next.phrase.trimmed
                        next.context = next.context.trimmed
                        let edited = next
                        Task {
                            do {
                                try await model.updateLibrary { try $0.edit(edited) }
                                dismiss()
                            } catch { self.error = error.localizedDescription }
                        }
                    }.disabled(model.practiceSaving || chunk.phrase.isBlank || chunk.phrase.utf16Count > 240 || chunk.context.utf16Count > 500)
                }
            }
        }
    }
}

private struct FeedbackView: View {
    let result: PracticeFeedback
    let phrase: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("\(result.verdict.title) · \(phrase)").font(.headline)
            if let transcript = result.transcript, !transcript.isBlank { Text("Bạn nói · \(transcript)") }
            Text(result.feedback)
            Text(result.natural).font(.body.italic())
            ForEach(result.glossary, id: \.self) { item in Text("\(item.term) · \(item.meaning)").font(.footnote) }
        }.padding(.vertical, 4)
    }
}

private struct PracticeHints: View {
    let hints: [String]

    var body: some View {
        if !hints.isEmpty {
            DisclosureGroup("Gợi ý") { ForEach(hints, id: \.self) { Text($0) } }
        }
    }
}

private struct WrittenExerciseView: View {
    let model: Workspace
    let exercise: Exercise
    let level: EnglishLevel
    let answerFocused: FocusState<Bool>.Binding
    let save: (PracticeFeedback) async throws -> Void
    let advance: (PracticeFeedback) -> Void
    @State private var answer = ""
    @State private var result: PracticeFeedback?

    var body: some View {
        Text(exercise.question.question).font(.system(.title2, design: .serif).bold())
        if let result {
            FeedbackView(result: result, phrase: exercise.task.chunk.phrase)
            Button("Tiếp tục") { advance(result) }
        } else {
            Text(exercise.task.mode == .recall ? "Dùng cụm phù hợp để viết một câu tiếng Anh." : "Dịch câu trên sang tiếng Anh.")
                .font(.footnote)
            PracticeHints(hints: exercise.question.hints)
            TextEditor(text: $answer)
                .accessibilityLabel("Câu trả lời tiếng Anh")
                .focused(answerFocused)
                .studyEditor("Nhập câu trả lời tiếng Anh", empty: answer.isEmpty,
                             focused: answerFocused.wrappedValue, minHeight: 90)
                .disabled(model.busy || model.practiceSaving)
            Button("Kiểm tra câu trả lời") {
                answerFocused.wrappedValue = false
                Task {
                    await model.perform {
                        let result = try await model.api.grade(exercise.task, question: exercise.question.question,
                                                               level: level, key: model.settings.activeKey, answer: answer.trimmed)
                        try await save(result)
                        self.result = result
                    }
                }
            }.disabled(answer.isBlank || answer.utf16Count > 1500 || model.busy || model.practiceSaving)
            Button("Xem câu mẫu") {
                answerFocused.wrappedValue = false
                Task {
                    do {
                        let result = PracticeFeedback(verdict: .retry, feedback: "Hãy thử một câu khác với cụm này khi ôn lại.",
                                                      natural: exercise.question.example, glossary: exercise.question.glossary)
                        try await save(result)
                        self.result = result
                    } catch { model.error = error.localizedDescription }
                }
            }.disabled(model.busy || model.practiceSaving)
        }
    }
}

private struct SpokenExerciseView: View {
    let model: Workspace
    let exercise: Exercise
    let level: EnglishLevel
    let complete: (PracticeFeedback) async throws -> Void
    @State private var audio = AudioSession()
    @State private var first: PracticeFeedback?
    @State private var reply: PracticeFeedback?
    @State private var following = false
    @Environment(\.scenePhase) private var scenePhase

    private var prompt: String { following ? (first?.followUp ?? "") : exercise.question.question }
    private var result: PracticeFeedback? { following ? reply : first }

    var body: some View {
        Group {
            if following {
                Text(exercise.question.question).font(.footnote)
                Text("Bạn nói · \(first?.transcript ?? "")").font(.footnote)
            }
            Text(prompt).font(.system(.title2, design: .serif).bold())
            Button("Nghe câu hỏi", systemImage: "speaker.wave.2") { audio.speak(prompt) }.disabled(audio.recording)
            if let error = audio.error { Text(error).foregroundStyle(.red) }
            if let result {
                FeedbackView(result: result, phrase: exercise.task.chunk.phrase)
                if !following, result.followUp?.isBlank == false {
                    Button("Trả lời câu hỏi tiếp") { audio.stop(); following = true }
                }
                Button("Hoàn thành câu") { Task { await finish(result) } }.disabled(model.busy || model.practiceSaving)
            } else {
                if !following { PracticeHints(hints: exercise.question.hints) }
                Button(audio.recording ? "Dừng ghi âm" : "Ghi âm", systemImage: "mic") {
                    Task { await audio.toggleRecording(seconds: 45) }
                }.disabled(model.busy || model.practiceSaving)
                Button("Nghe bản ghi") { audio.listenToClip() }.disabled(!audio.hasClip || model.busy)
                Button("Gửi Gemini") { Task { await send() } }.disabled(!audio.hasClip || audio.recording || model.busy)
            }
        }
        .onDisappear { audio.suspend(); audio.clearClip() }
        .onChange(of: scenePhase) { _, value in if value == .background { audio.suspend() } }
    }

    private func send() async {
        await model.perform {
            let prior = following ? first.map { SpokenTurn(question: exercise.question.question, answer: $0.transcript ?? "") } : nil
            let clip = try audio.encodedClip()
            let result = try await model.api.grade(exercise.task, question: prompt, level: level, key: model.settings.activeKey,
                                                   audio: clip, prior: prior)
            audio.stop()
            audio.clearClip()
            if following { reply = result } else { first = result }
        }
    }

    private func finish(_ result: PracticeFeedback) async {
        var outcome = result
        if following, let first, first.verdict != .correct, let issue = first.issue, result.issue == nil {
            if outcome.verdict == .correct { outcome.verdict = first.verdict }
            outcome.issue = issue
        }
        do { try await complete(outcome) } catch { model.error = error.localizedDescription }
    }
}
