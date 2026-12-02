import AVFoundation
import Foundation
import Observation

struct AudioSegment {
    let url: URL
    var start: Double?
    var end: Double?
}

@MainActor
@Observable
final class AudioSession {
    private(set) var playing = false
    private(set) var recording = false
    private(set) var hasClip = false
    var error: String?

    @ObservationIgnored private let speech = AVSpeechSynthesizer()
    @ObservationIgnored private var player: AVAudioPlayer?
    @ObservationIgnored private var recorder: AVAudioRecorder?
    @ObservationIgnored private var playback: Task<Void, Never>?
    @ObservationIgnored private var recordTimer: Task<Void, Never>?
    @ObservationIgnored private var playbackID = UUID()
    @ObservationIgnored private var micRequestID = UUID()
    @ObservationIgnored private var clip: URL?
    @ObservationIgnored private let cache = TemporaryAudioFiles()

    func speak(_ text: String) {
        guard !recording else { return }
        stop()
        do {
            try playbackCategory()
            let utterance = AVSpeechUtterance(string: text)
            utterance.voice = AVSpeechSynthesisVoice(language: "en-US")
            speech.speak(utterance)
        } catch {
            self.error = error.localizedDescription
        }
    }

    func play(rate: Float = 1, repeating: Bool = false, segments: @escaping () async throws -> [AudioSegment]) {
        stop()
        if recording { finishRecording() }
        error = nil
        playing = true
        let id = playbackID
        playback = Task { [weak self] in
            guard let self else { return }
            defer {
                if id == playbackID {
                    player = nil
                    playback = nil
                    playing = false
                }
            }
            do {
                let items = try await segments()
                guard !items.isEmpty else { throw PhraseError("Chưa có audio.") }
                try Task.checkCancellation()
                try playbackCategory()
                repeat {
                    for item in items {
                        try Task.checkCancellation()
                        try await playSegment(item, rate: rate)
                    }
                    if repeating { try await Task.sleep(for: .seconds(1)) }
                } while repeating
            } catch is CancellationError {
            } catch {
                if id == playbackID { self.error = error.localizedDescription }
            }
        }
    }

    private func playSegment(_ item: AudioSegment, rate: Float) async throws {
        let local = try await cache.localURL(for: item.url)
        try Task.checkCancellation()
        let media = try AVAudioPlayer(contentsOf: local)
        player = media
        media.enableRate = true
        media.rate = rate
        if let start = item.start {
            guard start >= 0, start < media.duration else { throw PhraseError("Mốc đầu câu vượt quá độ dài audio.") }
            media.currentTime = start
        }
        guard media.play() else { throw PhraseError("Không phát được âm thanh.") }
        defer { media.stop() }
        while media.isPlaying && (item.end.map { media.currentTime < $0 } ?? true) {
            try await Task.sleep(for: .milliseconds(25))
        }
    }

    func stop() {
        playbackID = UUID()
        playback?.cancel()
        playback = nil
        player?.stop()
        player = nil
        speech.stopSpeaking(at: .immediate)
        playing = false
    }

    func toggleRecording(seconds: TimeInterval) async {
        if recording { finishRecording(); return }
        stop()
        let request = UUID()
        micRequestID = request
        let allowed = await AVAudioApplication.requestRecordPermission()
        guard micRequestID == request, !Task.isCancelled else { return }
        guard allowed else {
            error = "Hãy cấp quyền micro cho PhraseNotes trong Cài đặt."
            return
        }
        error = nil
        clearClip()
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
            try session.setActive(true)
            let url = try cache.newFile(extension: "m4a")
            let device = try AVAudioRecorder(url: url, settings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 16_000,
                AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 48_000
            ])
            guard device.prepareToRecord(), device.record() else { throw PhraseError("Không mở được micro.") }
            recorder = device
            clip = url
            recording = true
            recordTimer = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(seconds)); self?.finishRecording() } catch {}
            }
        } catch {
            self.error = error.localizedDescription
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    func finishRecording() {
        micRequestID = UUID()
        guard let recorder else { return }
        recorder.stop()
        self.recorder = nil
        recordTimer?.cancel()
        recordTimer = nil
        recording = false
        hasClip = clip.flatMap { try? $0.resourceValues(forKeys: [.fileSizeKey]).fileSize }.map { $0 > 0 } ?? false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        if !hasClip {
            clearClip()
            error = "Bản ghi trống. Hãy ghi lại."
        }
    }

    func clearClip() {
        if let clip { try? FileManager.default.removeItem(at: clip) }
        clip = nil
        hasClip = false
    }

    func listenToClip() {
        guard hasClip, let clip else { return }
        play { [AudioSegment(url: clip)] }
    }

    func encodedClip() throws -> VoiceClip {
        guard hasClip, let clip else { throw PhraseError("Hãy ghi âm câu trả lời.") }
        let data = try Data(contentsOf: clip)
        guard (1...1_200_000).contains(data.count) else { throw PhraseError("Bản ghi trống hoặc quá lớn.") }
        return VoiceClip(data: data.base64EncodedString())
    }

    func suspend() {
        stop()
        finishRecording()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func playbackCategory() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playback, mode: .spokenAudio)
        try session.setActive(true)
    }
}

private final class TemporaryAudioFiles {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "phrase-audio-\(phraseID())", directoryHint: .isDirectory)
    private var downloads: [URL: URL] = [:]

    deinit { try? FileManager.default.removeItem(at: folder) }

    func newFile(extension ext: String) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appending(path: "\(phraseID()).\(ext)")
    }

    @MainActor
    func localURL(for url: URL) async throws -> URL {
        if url.isFileURL { return url }
        if let cached = downloads[url] { return cached }
        let (file, response) = try await URLSession.shared.download(from: url)
        defer { try? FileManager.default.removeItem(at: file) }
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw PhraseError("Không tải được audio từ Firebase Storage.")
        }
        try Task.checkCancellation()
        if let cached = downloads[url] { return cached }
        let local = try newFile(extension: "wav")
        try FileManager.default.moveItem(at: file, to: local)
        downloads[url] = local
        return local
    }
}

func alignShadowingAudio(_ data: Data, lines: [ShadowLine]) throws -> [ShadowLine] {
    let url = FileManager.default.temporaryDirectory.appending(path: "align-\(phraseID()).wav")
    defer { try? FileManager.default.removeItem(at: url) }
    try data.write(to: url)
    let file = try AVAudioFile(forReading: url)
    let sampleRate = file.processingFormat.sampleRate
    let duration = Double(file.length) / sampleRate
    guard !lines.isEmpty, duration.isFinite, duration >= Double(lines.count) * 0.05 else {
        throw PhraseError("Không thể ước lượng mốc câu.")
    }
    let window = AVAudioFrameCount(max(1, (sampleRate * 0.02).rounded(.down)))
    guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: window) else {
        throw PhraseError("Không đọc được dữ liệu PCM.")
    }
    var energy: [Double] = []
    while file.framePosition < file.length {
        try file.read(into: buffer, frameCount: window)
        let count = Int(buffer.frameLength)
        guard count > 0, let firstChannel = buffer.floatChannelData?[0] else { break }
        let sum = (0..<count).reduce(0.0) { sum, index in
            let sample = Double(firstChannel[index])
            return sum + sample * sample
        }
        energy.append(sqrt(sum / Double(count)))
    }
    guard !energy.isEmpty else { throw PhraseError("Audio không có mẫu PCM.") }

    let weights = lines.map { max(1, $0.en.unicodeScalars.count) }
    let total = Double(weights.reduce(0, +))
    let step = Double(window) / sampleRate
    var covered = 0
    var boundaries = [0.0]
    for index in lines.indices.dropLast() {
        covered += weights[index]
        let ideal = duration * Double(covered) / total
        let low = (boundaries.last ?? 0) + 0.05
        let high = max(low, duration - Double(lines.count - index - 1) * 0.05)
        let first = max(0, Int(ceil(max(low, ideal - 1.5) / step)))
        let last = min(energy.count - 1, Int(floor(min(high, ideal + 1.5) / step)))
        var best = min(high, max(low, ideal))
        var score = Double.infinity
        if first <= last {
            for window in first...last {
                let time = Double(window) * step
                let cost = energy[window] + abs(time - ideal) * 0.008
                if cost < score { best = time; score = cost }
            }
        }
        boundaries.append(best)
    }
    boundaries.append(duration)
    return lines.enumerated().map { index, line in
        var timed = line
        timed.start = (boundaries[index] * 1_000).rounded() / 1_000
        timed.end = (boundaries[index + 1] * 1_000).rounded() / 1_000
        return timed
    }
}
