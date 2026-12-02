import Foundation

enum PracticeMode: String, Codable, CaseIterable, Identifiable {
    case recall, translation, speaking
    var id: String { rawValue }
    var title: String {
        switch self {
        case .recall: "Tự nhớ cụm từ"
        case .translation: "Dịch Việt → Anh"
        case .speaking: "Luyện nói"
        }
    }
}

enum Verdict: String, Codable {
    case correct, partial, retry
    var title: String {
        switch self {
        case .correct: "Dùng cụm đúng"
        case .partial: "Gần đúng"
        case .retry: "Cần ôn lại"
        }
    }
}

struct ChunkSource: Codable, Equatable, Identifiable {
    var documentId: String
    var annotationId: String
    var title: String
    var sentence: String
    var start: Int
    var end: Int
    var meaning: String
    var id: String { "\(documentId):\(start):\(end)" }
}

struct Chunk: Codable, Equatable, Identifiable {
    var id = phraseID()
    var phrase: String
    var context: String
    var sources: [ChunkSource]? = nil
}

struct ReviewProgress: Codable {
    var verdict: Verdict
    var reviewedAt: Int64
    var dueAt: Int64?
    var streak: Int?
    var due: Int64 { dueAt ?? midnight(after: reviewedAt, days: 1) }
}

struct PracticeIssue: Codable, Equatable {
    var kind: String
    var note: String
}

struct RecurringIssue: Codable, Identifiable {
    var kind: String
    var note: String
    var chunkId: String
    var count: Int
    var lastSeen: Int64
    var id: String { "\(chunkId):\(kind)" }
}

struct PracticeTask: Identifiable {
    var chunk: Chunk
    var mode: PracticeMode
    var focus: RecurringIssue?
    var avoid: String?
    var id: String { "\(chunk.id):\(mode.rawValue)" }

    func payload(question: String? = nil) -> TaskPayload {
        TaskPayload(id: id, phrase: chunk.phrase, context: chunk.context, mode: mode,
                    sourceExample: chunk.sources?.first?.sentence.limitedUTF16(900),
                    focus: focus?.note, avoid: avoid, question: question)
    }
}

struct TaskPayload: Encodable {
    var id: String
    var phrase: String
    var context: String
    var mode: PracticeMode
    var sourceExample: String?
    var focus: String?
    var avoid: String?
    var question: String?
}

struct Vocabulary: Codable, Hashable {
    var term: String
    var meaning: String
}

struct Question: Decodable, Identifiable {
    var id: String
    var question: String
    var example: String
    var hints: [String]
    var glossary: [Vocabulary]
}

struct PracticeFeedback: Decodable {
    var verdict: Verdict
    var feedback: String
    var natural: String
    var glossary: [Vocabulary]
    var issue: PracticeIssue?
    var transcript: String?
    var followUp: String?
}

struct VoiceClip: Encodable {
    var mimeType = "audio/m4a"
    var data: String
}

struct SpokenTurn: Encodable {
    var question: String
    var answer: String
}

struct ChunkLibrary: Codable {
    var chunks: [Chunk] = []
    var progress: [String: ReviewProgress] = [:]
    var issues: [RecurringIssue] = []

    mutating func mergeLegacy(_ incoming: Self) {
        var indices: [String: Int] = [:]
        for (index, chunk) in chunks.enumerated() { indices[phraseKey(chunk.phrase)] = index }
        var ids: [String: String] = [:]
        for chunk in incoming.chunks {
            let key = phraseKey(chunk.phrase)
            guard let index = indices[key] else {
                indices[key] = chunks.count
                chunks.append(chunk)
                ids[chunk.id] = chunk.id
                continue
            }
            ids[chunk.id] = chunks[index].id
            if chunks[index].context.isEmpty { chunks[index].context = chunk.context }
            var sources = chunks[index].sources ?? []
            var seen = Set(sources.map(\.id))
            sources += (chunk.sources ?? []).filter { seen.insert($0.id).inserted }
            if !sources.isEmpty { chunks[index].sources = sources }
        }
        for (key, review) in incoming.progress {
            guard let separator = key.lastIndex(of: ":"), let id = ids[String(key[..<separator])] else { continue }
            let target = id + key[separator...]
            if let existing = progress[target], existing.reviewedAt >= review.reviewedAt { continue }
            progress[target] = review
        }
        for var issue in incoming.issues {
            guard let id = ids[issue.chunkId] else { continue }
            issue.chunkId = id
            if let index = issues.firstIndex(where: { $0.id == issue.id }) {
                let existing = issues[index]
                var latest = existing.lastSeen >= issue.lastSeen ? existing : issue
                latest.count = max(existing.count, issue.count)
                issues[index] = latest
            } else {
                issues.append(issue)
            }
        }
    }

    mutating func addNote(from document: PhraseDocument, annotation: Annotation) throws {
        let phrase = annotation.quote.trimmed.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        guard !phrase.isEmpty, phrase.utf16Count <= 240 else {
            throw PhraseError("Cụm từ cần dài từ 1 đến 240 ký tự.")
        }
        let text = document.sourceText as NSString
        let start = max(0, annotation.start - 300)
        let limit = NSRange(location: start, length: min(text.length, annotation.end + 300) - start)
        var sentenceRange = annotation.range
        document.sourceText.enumerateSubstrings(in: document.sourceText.startIndex..<document.sourceText.endIndex,
                                                options: [.bySentences, .substringNotRequired]) { _, range, _, stop in
            let candidate = NSRange(range, in: document.sourceText)
            if candidate.location >= annotation.end { stop = true }
            if NSIntersectionRange(annotation.range, candidate).length > 0 {
                sentenceRange = NSUnionRange(sentenceRange, candidate)
            }
        }
        let range = NSIntersectionRange(sentenceRange, limit)
        let sentence = Range(range, in: document.sourceText).map { String(document.sourceText[$0]).trimmed } ?? phrase
        let source = ChunkSource(documentId: document.id, annotationId: annotation.id, title: document.title,
                                 sentence: sentence.isEmpty ? phrase : sentence, start: annotation.start,
                                 end: annotation.end, meaning: annotation.meaning)
        if let index = chunks.firstIndex(where: { phraseKey($0.phrase) == phraseKey(phrase) }) {
            let old = chunks[index].sources ?? []
            let previous = old.first { $0.id == source.id }
            if chunks[index].context.isEmpty || chunks[index].context == previous?.meaning.limitedUTF16(500) {
                chunks[index].context = source.meaning.limitedUTF16(500)
            }
            chunks[index].sources = [source] + old.filter { $0.id != source.id }
        } else {
            chunks.append(Chunk(phrase: phrase, context: source.meaning.limitedUTF16(500), sources: [source]))
        }
    }

    mutating func addBatch(_ input: String) throws -> Int {
        let entries = parseChunks(input)
        guard !entries.isEmpty, entries.allSatisfy({ $0.phrase.utf16Count <= 240 && $0.context.utf16Count <= 500 }) else {
            throw PhraseError("Mỗi cụm tối đa 240 ký tự và phần giải thích tối đa 500 ký tự.")
        }
        var seen = Set(chunks.map { phraseKey($0.phrase) })
        let added = entries.filter { seen.insert(phraseKey($0.phrase)).inserted }
        guard !added.isEmpty else { throw PhraseError("Các cụm này đã có trong danh sách.") }
        chunks += added
        return added.count
    }

    mutating func edit(_ chunk: Chunk) throws {
        guard let index = chunks.firstIndex(where: { $0.id == chunk.id }) else {
            throw PhraseError("Cụm này đã được xóa trên thiết bị khác.")
        }
        guard !chunk.phrase.isBlank, !chunks.contains(where: { $0.id != chunk.id && phraseKey($0.phrase) == phraseKey(chunk.phrase) }) else {
            throw PhraseError("Cụm để trống hoặc đã có trong danh sách.")
        }
        if chunks[index].phrase != chunk.phrase || chunks[index].context != chunk.context { reset(chunk.id) }
        chunks[index].phrase = chunk.phrase
        chunks[index].context = chunk.context
    }

    mutating func remove(_ id: String) {
        chunks.removeAll { $0.id == id }
        reset(id)
    }

    private mutating func reset(_ id: String) {
        for mode in PracticeMode.allCases { progress.removeValue(forKey: "\(id):\(mode.rawValue)") }
        issues.removeAll { $0.chunkId == id }
    }

    func dueTasks(now: Int64 = milliseconds()) -> [PracticeTask] {
        chunks.flatMap { chunk in PracticeMode.allCases.map { PracticeTask(chunk: chunk, mode: $0) } }
            .filter { (progress[$0.id]?.due ?? 0) <= now }
            .sorted { left, right in
                let a = progress[left.id]
                let b = progress[right.id]
                func priority(_ progress: ReviewProgress?) -> Int {
                    guard let progress else { return 2 }
                    return progress.verdict == .correct ? 1 : 0
                }
                return (priority(a), a?.due ?? 0) < (priority(b), b?.due ?? 0)
            }
    }

    func dailyTasks(from due: [PracticeTask]) -> [PracticeTask] {
        var chosen: [PracticeTask] = []
        var used = Set<String>()
        func take(_ mode: PracticeMode? = nil, distinct: Bool = false) -> Bool {
            guard let task = due.first(where: { candidate in
                (mode == nil || candidate.mode == mode) && !chosen.contains { $0.id == candidate.id } &&
                    (!distinct || !used.contains(candidate.chunk.id))
            }) else { return false }
            chosen.append(task)
            used.insert(task.chunk.id)
            return true
        }
        for mode: PracticeMode in [.recall, .recall, .recall, .translation, .translation, .speaking] {
            if !take(mode, distinct: true) { _ = take(mode) }
        }
        while chosen.count < 6 && (take(distinct: true) || take()) {}
        return chosen
    }

    mutating func record(_ task: PracticeTask, _ result: PracticeFeedback, now: Int64) throws {
        try recordReview(task, verdict: result.verdict, now: now)
        if result.verdict == .correct, let focus = task.focus {
            issues.removeAll { $0.chunkId == task.chunk.id && $0.kind == focus.kind }
        } else if result.verdict != .correct, let issue = result.issue {
            let previous = issues.first { $0.chunkId == task.chunk.id && $0.kind == issue.kind }
            issues.removeAll { $0.id == previous?.id }
            issues.append(RecurringIssue(kind: issue.kind, note: issue.note, chunkId: task.chunk.id,
                                         count: (previous?.count ?? 0) + 1, lastSeen: now))
        }
    }

    mutating func recordReview(_ task: PracticeTask, verdict: Verdict, now: Int64) throws {
        guard let chunk = chunks.first(where: { $0.id == task.chunk.id }),
              chunk.phrase == task.chunk.phrase, chunk.context == task.chunk.context else {
            throw PhraseError("Cụm này đã thay đổi. Hãy mở một bài ôn mới.")
        }
        let previous = progress[task.id]
        let correct = verdict == .correct
        if !(correct && previous?.verdict == .correct && (previous?.due ?? 0) > now) {
            let repaired = previous.map { $0.verdict != .correct && midnight(after: $0.reviewedAt, days: 1) > now } ?? false
            let streak = correct && !repaired ? (previous?.streak ?? 0) + 1 : 0
            let intervals = [2, 4, 7, 14, 30]
            let days = streak > 0 ? intervals[min(streak, intervals.count) - 1] : 1
            progress[task.id] = ReviewProgress(verdict: verdict, reviewedAt: now, dueAt: midnight(after: now, days: days), streak: streak)
        }
    }
}

func phraseKey(_ text: String) -> String {
    text.precomposedStringWithCanonicalMapping.trimmed
        .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        .replacingOccurrences(of: "[’‘]", with: "'", options: .regularExpression).lowercased()
}

func parseChunks(_ input: String) -> [Chunk] {
    var chunks: [Chunk] = []
    let bullet = #"^[*•-]\s+"#
    for raw in input.components(separatedBy: .newlines) {
        let line = raw.trimmed
        guard !line.isEmpty else { continue }
        let body = line.replacingOccurrences(of: bullet, with: "", options: .regularExpression).trimmed
        if let previous = chunks.indices.last, chunks[previous].phrase.contains("+"),
           line.range(of: bullet, options: .regularExpression) != nil {
            chunks[previous].context = [chunks[previous].context, body].filter { !$0.isEmpty }.joined(separator: "\n")
        } else {
            let parts = body.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
            guard let phrase = parts.first.map(String.init)?.trimmed, !phrase.isEmpty else { continue }
            chunks.append(Chunk(phrase: phrase, context: parts.count == 2 ? String(parts[1]).trimmed : ""))
        }
    }
    return chunks
}

func milliseconds(_ date: Date = .now) -> Int64 { Int64(date.timeIntervalSince1970 * 1_000) }

private func midnight(after time: Int64, days: Int) -> Int64 {
    let calendar = Calendar.current
    let start = calendar.startOfDay(for: Date(timeIntervalSince1970: Double(time) / 1_000))
    return milliseconds(calendar.date(byAdding: .day, value: days, to: start) ?? start)
}
