import Foundation

struct PhraseError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

func phraseID() -> String { UUID().uuidString.lowercased() }

func normalizedSource(_ text: String) -> String {
    text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    var isBlank: Bool { trimmed.isEmpty }
    var utf16Count: Int { utf16.count }

    func limitedUTF16(_ count: Int) -> String {
        let prefix = utf16.prefix(count)
        if let last = prefix.last, (0xD800...0xDBFF).contains(last) {
            return String(decoding: prefix.dropLast(), as: UTF16.self)
        }
        return String(decoding: prefix, as: UTF16.self)
    }
}

let highlightColors = ["#F8DB7D", "#BFE5D3", "#CFC3F2", "#F4C3B9", "#BBDCF2"]

enum Placement: String, CaseIterable, Identifiable, Codable {
    case above, below, right
    var id: String { rawValue }
    var title: String {
        switch self {
        case .above: "Trên"
        case .below: "Dưới"
        case .right: "Bên phải"
        }
    }
}

struct PhraseNote: Codable, Equatable {
    var text: String
    var color: String?
}

struct ExtraNote: Codable, Equatable, Identifiable {
    var id: String
    var placement: Placement
    var text: String
    var color: String?
}

struct NoteReview: Codable, Equatable {
    var status: String
    var feedback: String
    var meaning: String
}

struct Annotation: Codable, Equatable, Identifiable {
    var id: String
    var start: Int
    var end: Int
    var quote: String
    var color: String
    var notes: [String: PhraseNote]
    var extraNotes: [ExtraNote]?
    var review: NoteReview?

    var range: NSRange { NSRange(location: start, length: end - start) }
    var meaning: String {
        (Placement.allCases.compactMap { notes[$0.rawValue]?.text } + (extraNotes ?? []).map(\.text))
            .filter { !$0.isEmpty }.joined(separator: " / ")
    }
    var currentReview: NoteReview? { review?.meaning == meaning ? review : nil }
}

struct PhraseDocument: Codable, Equatable, Identifiable {
    var schemaVersion: Int
    var id: String
    var title: String
    var sourceText: String
    var translationText: String
    var annotations: [Annotation]
    var spacing: String
    var lineSpacing: Double?
    var wordSpacing: Double?
    var revision: Int
    var updatedAt: String

    static func new(source: String, title: String) -> Self {
        Self(schemaVersion: 1, id: phraseID(), title: title.isBlank ? "Tài liệu chưa đặt tên" : title.trimmed,
             sourceText: normalizedSource(source), translationText: "", annotations: [], spacing: "normal",
             revision: 0, updatedAt: timestamp())
    }

    static func timestamp() -> String { Date.now.ISO8601Format(.iso8601(timeZone: .gmt, includingFractionalSeconds: true)) }

    func validate() throws {
        guard schemaVersion == 1, revision >= 0, ["normal", "wide"].contains(spacing),
              lineSpacing.map({ (48...160).contains($0) }) ?? true,
              wordSpacing.map({ (0...0.5).contains($0) }) ?? true,
              sourceText == normalizedSource(sourceText), sourceText.utf16Count <= 30_000, annotations.count <= 300 else {
            throw PhraseError("Cấu trúc hoặc kích thước tài liệu không hợp lệ.")
        }
        var ids = Set<String>()
        for a in annotations {
            guard ids.insert(a.id).inserted, a.start >= 0, a.end > a.start, a.end <= sourceText.utf16Count,
                  let range = Range(a.range, in: sourceText), sourceText[range].utf16.elementsEqual(a.quote.utf16),
                  a.quote.range(of: #"\n[ \t]*\n"#, options: .regularExpression) == nil,
                  isHexColor(a.color),
                  a.notes.allSatisfy({ Placement(rawValue: $0.key) != nil && $0.value.text.utf16Count <= 500 }),
                  (a.extraNotes ?? []).count <= 100, (a.extraNotes ?? []).allSatisfy({ $0.text.utf16Count <= 500 }) else {
                throw PhraseError("Vùng tô hoặc ghi chú không hợp lệ. Hãy chọn cụm trong cùng một đoạn.")
            }
            if let review = a.review {
                guard ["correct", "incorrect", "unclear"].contains(review.status),
                      review.feedback.utf16Count <= 1_000, review.meaning.utf16Count <= 53_000 else {
                    throw PhraseError("Kết quả đánh giá không hợp lệ.")
                }
            }
        }
    }
}

func isHexColor(_ value: String) -> Bool {
    value.range(of: #"^#[0-9a-fA-F]{6}$"#, options: .regularExpression) != nil
}

enum EnglishLevel: String, Codable, CaseIterable, Identifiable {
    case A1, A2, B1, B2, C1, C2
    var id: String { rawValue }
    var label: String {
        switch self {
        case .A1: "Mới bắt đầu"
        case .A2: "Sơ cấp"
        case .B1: "Trung cấp"
        case .B2: "Trung cấp cao"
        case .C1: "Nâng cao"
        case .C2: "Thành thạo"
        }
    }
}

struct GeminiKey: Codable, Identifiable, Equatable {
    var id: String = phraseID()
    var name: String
    var key: String
}

struct GeminiSettings: Codable, Equatable {
    var keys: [GeminiKey] = []
    var activeId = ""
    var englishLevel = EnglishLevel.B1
    var activeKey: String { keys.first { $0.id == activeId }?.key ?? "" }
}

struct ShadowLine: Codable, Equatable {
    var speaker = ""
    var en: String
    var vi: String
    var ipa: String?
    var marked: String?
    var pronunciationNote: String?
    var audioPath: String?
    var start: Double?
    var end: Double?
}

struct ShadowLesson: Codable, Equatable, Identifiable {
    var id: String
    var documentId: String
    var title: String
    var lines: [ShadowLine]
    var createdAt: String
    var audioPath: String?
    var audioDuration: Double?
    var timingEstimated: Bool?
    var topic: String?
    var level: String?
}
