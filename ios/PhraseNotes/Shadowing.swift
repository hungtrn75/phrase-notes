import SwiftUI

struct ShadowingView: View {
    let model: Workspace
    let document: PhraseDocument
    @State private var lessons: [ShadowLesson] = []
    @State private var selected: String?
    @State private var logs: [String] = []
    @State private var loading = true
    @State private var loadError: String?
    @State private var reload = 0

    var body: some View {
        Group {
            if let selected, let lesson = lessons.first(where: { $0.id == selected }) {
                ShadowLessonView(model: model, lesson: lesson,
                                 close: { self.selected = nil },
                                 update: { updated in
                    if let index = lessons.firstIndex(where: { $0.id == updated.id }) { lessons[index] = updated }
                }, remove: {
                    let cleaned = try await model.cloud.deleteLesson(lesson)
                    self.selected = nil
                    lessons.removeAll { $0.id == lesson.id }
                    if !cleaned { model.notice = "Đã xóa bài. Một số tệp audio chưa xóa được." }
                }).id(lesson.id)
            } else {
                VStack(spacing: 0) {
                    ModelMessages(model: model)
                    List {
                        Section {
                            StudyHero(title: "Shadowing", subtitle: document.title, icon: "waveform") {
                                Button("Tạo bài shadowing", systemImage: "plus") { Task { await generate() } }
                                    .buttonStyle(StudyButton(kind: .bright))
                                    .disabled(model.busy || loading)
                            }
                            .listRowInsets(EdgeInsets())
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                        }
                        if !logs.isEmpty {
                            Section("Tiến trình") {
                                ForEach(logs.indices, id: \.self) { Text(logs[$0]).font(.footnote).foregroundStyle(.secondary) }
                            }
                        }
                        Section("Bài của tài liệu này") {
                            if loading { ProgressView() }
                            else if let loadError {
                                Text(loadError).foregroundStyle(.red)
                                Button("Tải lại bài luyện") { reload += 1 }
                            } else if lessons.isEmpty {
                                Text("Chưa có bài luyện đã lưu.").foregroundStyle(.secondary)
                            }
                            ForEach(lessons) { lesson in
                                Button {
                                    selected = lesson.id
                                } label: {
                                    VStack(alignment: .leading, spacing: 5) {
                                        Text(lesson.title).font(.headline).foregroundStyle(.primary)
                                        Text("\(lesson.lines.count) câu · \(lesson.createdAt.prefix(10))")
                                            .font(.footnote).foregroundStyle(.secondary)
                                    }
                                }.disabled(model.busy)
                            }
                        }
                    }
                    .listStyle(.insetGrouped)
                    .scrollContentBackground(.hidden)
                }
                .background(StudyTheme.background.ignoresSafeArea())
                .navigationTitle("Luyện nghe và nói")
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .task(id: reload) { await load() }
    }

    private func load() async {
        loading = true
        loadError = nil
        defer { loading = false }
        do { lessons = try await model.cloud.lessons(for: document.id) }
        catch is CancellationError {}
        catch { loadError = error.localizedDescription }
    }

    private func generate() async {
        await model.perform {
            guard !document.sourceText.isBlank, document.sourceText.utf16Count <= 6000 else {
                throw PhraseError("Văn bản cần từ 1 đến 6.000 ký tự để tạo audio.")
            }
            let key = model.settings.activeKey
            guard !key.isEmpty else { throw PhraseError("Hãy thêm Gemini API key trong Cài đặt.") }
            logs = ["Đang gửi tài liệu để dịch và tạo phiên âm…"]
            let lines = try await model.api.shadowing(document.sourceText, key: key) { logs.append($0) }
            logs.append("Đang tạo giọng đọc cho toàn bộ tài liệu…")
            let wav = try await model.api.audio(document.sourceText, key: key)
            let timed = try await Task.detached(priority: .userInitiated) { try alignShadowingAudio(wav, lines: lines) }.value
            logs.append("Đang lưu audio và mốc câu…")
            let saved = try await model.cloud.createLesson(document: document, audio: wav, lines: timed)
            lessons.removeAll { $0.id == saved.id }
            lessons.insert(saved, at: 0)
            selected = saved.id
        }
    }
}

private struct ShadowLessonView: View {
    let model: Workspace
    let lesson: ShadowLesson
    let close: () -> Void
    let update: (ShadowLesson) -> Void
    let remove: () async throws -> Void
    @Environment(\.scenePhase) private var phase
    @State private var audio = AudioSession()
    @State private var showVietnamese = true
    @State private var showIPA = true
    @State private var showPronunciation = true
    @State private var speed = 1.0
    @State private var repeating = false
    @State private var listening = false
    @State private var deleting = false
    @State private var timing: TimingTarget?
    @FocusState private var dictationFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            ModelMessages(model: model)
            List {
                Section {
                    StudyHero(title: listening ? "Nghe chép" : lesson.title,
                              subtitle: "\(lesson.lines.count) câu luyện nghe",
                              icon: listening ? "pencil.line" : "waveform") {
                        if !listening {
                            Button(audio.playing ? "Dừng phát" : "Nghe toàn bài",
                                   systemImage: audio.playing ? "stop.fill" : "play.fill") {
                                if audio.playing { audio.stop() } else { play() }
                            }
                            .buttonStyle(StudyButton(kind: .bright))
                        }
                    }
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                }
                Section("Phát audio") {
                    Button(listening ? "Về bài shadowing" : "Về các bài luyện", systemImage: "arrow.uturn.backward") {
                        dictationFocused = false
                        audio.stop()
                        if listening { listening = false } else { close() }
                    }.disabled(model.busy)
                    LabeledContent("Tốc độ", value: "\(speed.formatted(.number.precision(.fractionLength(2))))×")
                    Slider(value: $speed, in: 0.6...1.4, step: 0.05).accessibilityLabel("Tốc độ phát")
                    Toggle("Lặp lại", isOn: $repeating)
                    if let error = audio.error { Text(error).foregroundStyle(.red) }
                }
                if listening {
                    DictationView(lines: lesson.lines, play: { play(index: $0) }, stop: audio.stop,
                                  focused: $dictationFocused)
                } else {
                    lessonControls
                    sentenceList
                }
            }
            .listStyle(.insetGrouped)
            .studyKeyboard(visible: dictationFocused) { dictationFocused = false }
            .scrollContentBackground(.hidden)
        }
        .background(StudyTheme.background.ignoresSafeArea())
        .navigationTitle("Bài luyện")
        .sheet(item: $timing) { target in
            let duration = lesson.audioDuration ?? lesson.lines.last?.end ?? 0
            TimingEditor(line: lesson.lines[target.index], duration: duration,
                         preview: { start, end in play(index: target.index, from: start, to: end) },
                         save: { start, end in await saveTiming(index: target.index, start: start, end: end) })
        }
        .confirmationDialog("Xóa bài shadowing này?", isPresented: $deleting, titleVisibility: .visible) {
            Button("Xóa bài", role: .destructive) {
                audio.suspend()
                Task { await model.perform { try await remove() } }
            }
        }
        .onDisappear { audio.suspend(); audio.clearClip() }
        .onChange(of: phase) { _, value in if value == .background { audio.suspend() } }
    }

    @ViewBuilder private var lessonControls: some View {
        Section("Nghe và ghi âm") {
            Button("Luyện nghe chép") {
                audio.stop()
                audio.finishRecording()
                listening = true
            }.disabled(lesson.lines.isEmpty)
            Button(audio.recording ? "Dừng ghi âm" : "Ghi âm", systemImage: "mic") {
                Task { await audio.toggleRecording(seconds: 180) }
            }
            Button("Nghe bản ghi") { audio.listenToClip() }.disabled(!audio.hasClip)
        }
        Section("Nội dung hiển thị") {
            Toggle("Tiếng Việt", isOn: $showVietnamese)
            Toggle("IPA", isOn: $showIPA)
            Toggle("Phân tích phát âm", isOn: $showPronunciation)
            Button("Tạo IPA và phân tích phát âm") { Task { await generateIPA() } }
                .disabled(model.busy || lesson.lines.isEmpty)
            Button("Xóa bài", role: .destructive) { deleting = true }.disabled(model.busy)
        }
    }

    private var sentenceList: some View {
        Section("Nội dung tài liệu") {
            if lesson.timingEstimated == true {
                Text("Mốc từng câu được ước lượng. Bạn có thể chỉnh lại.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            ForEach(lesson.lines.indices, id: \.self) { index in
                let line = lesson.lines[index]
                VStack(alignment: .leading, spacing: 8) {
                    Text(line.en).font(.system(.title3, design: .serif).bold())
                    if showVietnamese { Text(line.vi) }
                    if showIPA, let ipa = line.ipa, !ipa.isBlank { Text(ipa).foregroundStyle(.secondary) }
                    if showPronunciation {
                        if let marked = line.marked, !marked.isBlank { Text(marked) }
                        if let note = line.pronunciationNote, !note.isBlank { Text(note).font(.footnote) }
                    }
                    HStack {
                        Button("Nghe câu \(index + 1)", systemImage: "play") { play(index: index) }.buttonStyle(.borderless)
                        if lesson.audioPath != nil {
                            Button("Chỉnh mốc") { timing = TimingTarget(index: index) }
                                .buttonStyle(.borderless).disabled(model.busy)
                        }
                    }
                }
            }
        }
    }

    private func play(index: Int? = nil, from start: Double? = nil, to end: Double? = nil) {
        audio.play(rate: Float(speed), repeating: repeating) {
            if let path = lesson.audioPath {
                let url = try await model.cloud.audioURL(path)
                guard let index else { return [AudioSegment(url: url)] }
                let line = lesson.lines[index]
                guard let from = start ?? line.start, let to = end ?? line.end, from < to else {
                    throw PhraseError("Thiếu mốc thời gian của câu.")
                }
                return [AudioSegment(url: url, start: from, end: to)]
            }
            let lines = index.map { [lesson.lines[$0]] } ?? lesson.lines
            var output: [AudioSegment] = []
            for line in lines {
                guard let path = line.audioPath else { throw PhraseError("Bài chưa có audio Gemini. Hãy tạo bài mới từ tài liệu.") }
                output.append(AudioSegment(url: try await model.cloud.audioURL(path)))
            }
            return output
        }
    }

    private func generateIPA() async {
        await model.perform {
            let key = model.settings.activeKey
            guard !key.isEmpty else { throw PhraseError("Hãy thêm Gemini API key trong Cài đặt.") }
            let ipa = try await model.api.ipa(lesson.lines, key: key)
            let updated = try await model.cloud.updateLines(lesson: lesson) { current in
                guard current.map(\.en) == lesson.lines.map(\.en) else { throw PhraseError("Danh sách câu đã thay đổi.") }
                return current.enumerated().map { index, line in
                    var updated = line
                    updated.ipa = ipa.ipas[index]
                    updated.marked = ipa.markings[index]
                    updated.pronunciationNote = ipa.notes[index]
                    return updated
                }
            }
            update(updated)
        }
    }

    private func saveTiming(index: Int, start: Double, end: Double) async -> Bool {
        var saved = false
        await model.perform {
            let updated = try await model.cloud.updateLines(lesson: lesson) { current in
                guard current.indices.contains(index), current[index].en == lesson.lines[index].en else {
                    throw PhraseError("Câu đã thay đổi.")
                }
                var lines = current
                lines[index].start = start
                lines[index].end = end
                return lines
            }
            update(updated)
            saved = true
        }
        return saved
    }
}

private struct TimingTarget: Identifiable {
    let index: Int
    var id: Int { index }
}

private struct TimingEditor: View {
    let line: ShadowLine
    let duration: Double
    let preview: (Double, Double) -> Void
    let save: (Double, Double) async -> Bool
    @Environment(\.dismiss) private var dismiss
    @State private var start = ""
    @State private var end = ""
    @State private var saving = false
    @State private var error: String?
    @FocusState private var field: Field?

    private enum Field { case start, end }

    var body: some View {
        NavigationStack {
            Form {
                Text(line.en)
                Section("Mốc đầu (giây)") {
                    TextField("0.000", text: $start)
                        .accessibilityLabel("Mốc đầu (giây)")
                        .keyboardType(.decimalPad)
                        .focused($field, equals: .start)
                        .studyInput(focused: field == .start)
                }
                Section("Mốc cuối (giây)") {
                    TextField("0.000", text: $end)
                        .accessibilityLabel("Mốc cuối (giây)")
                        .keyboardType(.decimalPad)
                        .focused($field, equals: .end)
                        .studyInput(focused: field == .end)
                }
                if let times {
                    Button("Nghe thử", systemImage: "play") { preview(times.0, times.1) }
                } else {
                    Text("Nhập hai mốc theo thứ tự trong khoảng 0–\(duration.formatted()) giây.").foregroundStyle(.secondary)
                }
                if let error { Text(error).foregroundStyle(.red) }
            }
            .disabled(saving)
            .studyKeyboard(visible: field != nil) { field = nil }
            .scrollContentBackground(.hidden)
            .background(StudyTheme.background.ignoresSafeArea())
            .navigationTitle("Chỉnh mốc câu")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Hủy") { dismiss() }.disabled(saving) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Lưu") {
                        guard let times else { return }
                        field = nil
                        Task {
                            saving = true
                            let saved = await save(times.0, times.1)
                            saving = false
                            if saved { dismiss() } else { error = "Không lưu được mốc. Hãy thử lại." }
                        }
                    }.disabled(saving || times == nil)
                }
            }
            .onAppear {
                start = line.start.map { String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), $0) } ?? ""
                end = line.end.map { String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), $0) } ?? ""
            }
            .interactiveDismissDisabled(saving)
        }
    }

    private var times: (Double, Double)? {
        func seconds(_ text: String) -> Double? {
            let normalized = text.trimmed.replacingOccurrences(of: ",", with: ".")
            guard normalized.range(of: #"^\d+(?:\.\d{1,3})?$"#, options: .regularExpression) != nil else { return nil }
            return Double(normalized)
        }
        guard let first = seconds(start), let last = seconds(end), first < last, last <= duration else { return nil }
        return (first, last)
    }
}

private struct DictationView: View {
    let lines: [ShadowLine]
    let play: (Int) -> Void
    let stop: () -> Void
    let focused: FocusState<Bool>.Binding
    @State private var index = 0
    @State private var input = ""
    @State private var revealed = false

    var body: some View {
        if lines.indices.contains(index) {
            let graphemes = Array(lines[index].en)
            let answer = graphemes.filter(isAnswer)
            let typed = input.filter(isAnswer)
            let correct = zip(typed, answer).prefix { $0.0.lowercased() == $0.1.lowercased() }.count
            let wrong = correct < typed.count
            Section("Nghe và điền từng chữ") {
                Text("\(index + 1) / \(lines.count)").foregroundStyle(.secondary)
                Button("Nghe câu này", systemImage: "play") { play(index) }
                Button("Dừng", systemImage: "stop", action: stop)
                Button("Làm lại") { move(to: index) }
                Text(mask(graphemes, correct: correct)).font(.title3.monospaced())
                TextField("Gõ câu bạn nghe được", text: $input)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused(focused)
                    .submitLabel(.done)
                    .onSubmit { focused.wrappedValue = false }
                    .studyInput(focused: focused.wrappedValue)
                    .disabled(revealed)
                Text(revealed ? "Đã hiện đáp án." : wrong ? "Có ký tự chưa đúng." :
                        correct == answer.count && !answer.isEmpty ? "Chính xác!" : "Đã đúng \(correct) / \(answer.count) ký tự.")
                HStack {
                    Button("Câu trước") { move(to: index - 1) }.disabled(index == 0)
                    Button("Hiện đáp án") {
                        focused.wrappedValue = false
                        revealed = true
                    }.disabled(revealed || (correct == answer.count && !wrong))
                    Button("Câu tiếp") { move(to: index + 1) }.disabled(index == lines.count - 1)
                }.buttonStyle(.borderless)
            }
        }
    }

    private func mask(_ text: [Character], correct: Int) -> String {
        var seen = 0
        return String(text.map { character in
            guard isAnswer(character) else { return character }
            defer { seen += 1 }
            return revealed || seen < correct ? character : "*"
        })
    }

    private func isAnswer(_ character: Character) -> Bool { character.isLetter || character.isNumber }

    private func move(to next: Int) {
        stop()
        index = next
        input = ""
        revealed = false
    }
}
