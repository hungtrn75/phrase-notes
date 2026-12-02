import Foundation
import FirebaseAuth
import FirebaseCore

private final class APIRedirectDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

struct GeminiAPI {
    let user: User

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 90
        configuration.timeoutIntervalForResource = 120
        return URLSession(configuration: configuration, delegate: APIRedirectDelegate(), delegateQueue: nil)
    }()

    private func makeRequest<T: Encodable>(_ endpoint: String, key: String, body: T) async throws -> URLRequest {
        let override = Bundle.main.object(forInfoDictionaryKey: "PhraseNotesAPIHost") as? String ?? ""
        let project = FirebaseApp.app()?.options.projectID
        let host = override.isBlank ? (project.map { $0 + ".web.app" } ?? "") : override.trimmed
        guard host.range(of: #"^[a-zA-Z0-9][a-zA-Z0-9.-]*$"#, options: .regularExpression) != nil,
              let url = URL(string: "https://\(host)/api/\(endpoint)") else {
            throw PhraseError("Địa chỉ API PhraseNotes không hợp lệ.")
        }
        let token = try await user.getIDToken()
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = try JSONEncoder().encode(body)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if !key.isBlank { request.setValue(key, forHTTPHeaderField: "x-gemini-api-key") }
        return request
    }

    private func responseError(_ response: URLResponse, data: Data) -> Error {
        let server = try? JSONDecoder().decode(ServerError.self, from: data)
        let status = (response as? HTTPURLResponse)?.statusCode
        return PhraseError(server?.error ?? status.map { "API trả về HTTP \($0)." } ?? "Không nhận được phản hồi hợp lệ.")
    }

    private func send<Request: Encodable, Result: Decodable>(_ endpoint: String, key: String, body: Request) async throws -> Result {
        let request = try await makeRequest(endpoint, key: key, body: body)
        let (data, response) = try await Self.session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw responseError(response, data: data)
        }
        return try JSONDecoder().decode(Result.self, from: data)
    }

    func check(_ key: String) async throws -> String {
        let result: KeyCheck = try await send("gemini-check", key: key, body: [String: String]())
        guard result.ok else { throw PhraseError("Gemini chưa trả lời thành công.") }
        return result.model
    }

    func review(_ document: PhraseDocument, key: String) async throws -> [ReviewResult] {
        guard (1...100).contains(document.annotations.count) else {
            throw PhraseError("Hãy chọn từ 1 đến 100 vùng tô để đánh giá.")
        }
        let body = ReviewRequest(sourceText: document.sourceText,
                                 items: document.annotations.map { ReviewItem(id: $0.id, quote: $0.quote, meaning: $0.meaning) })
        let result: Reviews = try await send("review", key: key, body: body)
        return result.results
    }

    func shadowing(_ source: String, key: String, progress: @MainActor (String) -> Void) async throws -> [ShadowLine] {
        let request = try await makeRequest("shadowing", key: key, body: ["sourceText": source])
        let (bytes, response) = try await Self.session.bytes(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            var body = Data()
            for try await byte in bytes {
                body.append(byte)
                if body.count >= 16_384 { break }
            }
            throw responseError(response, data: body)
        }
        for try await line in bytes.lines where !line.isBlank {
            let event = try JSONDecoder().decode(ShadowEvent.self, from: Data(line.utf8))
            switch event.type {
            case "progress":
                if let message = event.message { await progress(message) }
            case "result":
                if let result = event.result, !result.lines.isEmpty { return result.lines }
            case "error":
                throw PhraseError(event.message ?? "Không tạo được bài shadowing.")
            default: break
            }
        }
        throw PhraseError("Kết nối kết thúc trước khi nhận đủ bài dịch.")
    }

    func audio(_ source: String, key: String) async throws -> Data {
        let result: AudioResult = try await send("shadowing-audio", key: key, body: ["text": source])
        guard let data = Data(base64Encoded: result.audio), data.count < 20 * 1024 * 1024 else {
            throw PhraseError("Audio không hợp lệ hoặc vượt giới hạn lưu.")
        }
        return data
    }

    func ipa(_ lines: [ShadowLine], key: String) async throws -> IPAResult {
        let result: IPAResult = try await send("shadowing-ipa", key: key, body: ["lines": lines.map(\.en)])
        guard [result.ipas.count, result.markings.count, result.notes.count].allSatisfy({ $0 == lines.count }) else {
            throw PhraseError("Phiên âm không đầy đủ.")
        }
        return result
    }

    func questions(_ tasks: [PracticeTask], level: EnglishLevel, key: String) async throws -> [Question] {
        let body = QuestionRequest(action: "generate", level: level, items: tasks.map { $0.payload() })
        let result: Questions = try await send("chunk-practice", key: key, body: body)
        return try tasks.map { task in
            guard let result = result.questions.first(where: { $0.id == task.id }) else {
                throw PhraseError("Bài ôn thiếu câu hỏi. Hãy thử lại.")
            }
            return result
        }
    }

    func grade(_ task: PracticeTask, question: String, level: EnglishLevel, key: String,
               answer: String? = nil, audio: VoiceClip? = nil, prior: SpokenTurn? = nil) async throws -> PracticeFeedback {
        let body = GradeRequest(action: audio == nil ? "grade" : "speak", level: level, item: task.payload(question: question),
                                answer: answer, audio: audio, prior: prior)
        return try await send("chunk-practice", key: key, body: body)
    }
}

struct ReviewResult: Decodable { var id: String; var status: String; var feedback: String }
struct IPAResult: Decodable { var ipas: [String]; var markings: [String]; var notes: [String] }

private struct ServerError: Decodable { var error: String }
private struct KeyCheck: Decodable { var ok: Bool; var model: String }
private struct ReviewItem: Encodable { var id: String; var quote: String; var meaning: String }
private struct ReviewRequest: Encodable { var sourceText: String; var items: [ReviewItem] }
private struct Reviews: Decodable { var results: [ReviewResult] }
private struct Dialogue: Decodable { var lines: [ShadowLine] }
private struct ShadowEvent: Decodable { var type: String; var message: String?; var result: Dialogue? }
private struct AudioResult: Decodable { var audio: String }
private struct QuestionRequest: Encodable { var action: String; var level: EnglishLevel; var items: [TaskPayload] }
private struct Questions: Decodable { var questions: [Question] }
private struct GradeRequest: Encodable {
    var action: String
    var level: EnglishLevel
    var item: TaskPayload
    var answer: String?
    var audio: VoiceClip?
    var prior: SpokenTurn?
}
