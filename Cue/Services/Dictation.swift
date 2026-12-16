import AVFoundation
import Observation
import OSLog

/// Speaking instead of typing, in the wall's field and Ask AI's (user, 2026-11-01: "把语音输入的功能给做进去"): tapped
/// to start and tapped again to stop, and what was said is put in the field: the wall's, to be looked over and added as
/// typed words are; Ask AI's asks it at once. Recorded on the phone, then written out by OpenAI's gpt-transcribe, told to
/// expect Chinese and English, as a Chinese speaker's English words come mid-sentence: through Cue's server with points,
/// or straight with the user's key.
@MainActor
@Observable
final class Dictation {
    static let shared = Dictation()

    enum Phase: Equatable {
        case idle, recording, transcribing
    }

    private(set) var phase: Phase = .idle {
        didSet { if phase != oldValue { since = .now } }
    }
    /// The field listening, which alone shows it.
    private(set) var owner: String?
    /// When `phase` last changed.
    @ObservationIgnored private(set) var since = Date.now
    /// How loud the voice was when last heard, still known as what was said is written out.
    @ObservationIgnored private(set) var lastLevel = 0.0

    /// The longest a recording runs, and so the most one costs: about 0.17 points.
    static let longest: TimeInterval = 60

    private static let model = "gpt-transcribe"
    private static let prompt = Prompts.text("transcribe-prompt")
    private static let file = URL.temporaryDirectory.appending(path: "dictation.m4a")

    @ObservationIgnored private let log = Logger(subsystem: "com.chenye.cue", category: "dictation")
    @ObservationIgnored private var recorder: AVAudioRecorder?
    @ObservationIgnored private let recorderDelegate = RecorderDelegate()
    /// Waiting for what `stop` writes out, when the recording ran to its end by itself.
    @ObservationIgnored private var ended: ((Result<String, Error>) -> Void)?
    /// How many times listening was cancelled, for a recording being written out meanwhile to know it was.
    @ObservationIgnored private var cancellations = 0

    private init() {
        recorderDelegate.onEnd = { [weak self] recorder in
            guard let self, recorder === self.recorder, self.phase == .recording, let ended = self.ended else { return }
            Task { ended(await self.finish()) }
        }
    }

    func isListening(for owner: String) -> Bool { self.owner == owner && phase == .recording }

    /// How loud the microphone is now, 0–1, while listening: speech at a phone's distance comes to about 0.6–0.9.
    func level() -> Double {
        guard let recorder, recorder.isRecording else { return 0 }
        recorder.updateMeters()
        lastLevel = min(max((Double(recorder.averagePower(forChannel: 0)) + 50) / 45, 0), 1)
        return lastLevel
    }

    /// Starts listening for `owner`, once the microphone is allowed. Whether it did.
    func start(for owner: String, ended: @escaping (Result<String, Error>) -> Void) async throws -> Bool {
        guard phase == .idle else { return false }
        guard await AVAudioApplication.requestRecordPermission() else { throw DictationError.microphoneOff }
        self.owner = owner
        self.ended = ended
        lastLevel = 0
        #if DEBUG
        // `-dictationFile <path>`: that recording stands for what is said, for the simulator, which hears nothing.
        if UserDefaults.standard.string(forKey: "dictationFile") != nil {
            phase = .recording
            return true
        }
        #endif
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.record, mode: .default)
        try session.setActive(true)
        #endif
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 16_000, AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 32_000,
        ]
        let recorder = try AVAudioRecorder(url: Self.file, settings: settings)
        recorder.delegate = recorderDelegate
        recorder.isMeteringEnabled = true
        guard recorder.record(forDuration: Self.longest) else {
            #if os(iOS)
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
            #endif
            throw DictationError.couldNotRecord
        }
        self.recorder = recorder
        phase = .recording
        return true
    }

    /// Stops listening, and writes out what was said.
    func stop() async -> Result<String, Error> {
        guard phase == .recording else { return .failure(CancellationError()) }
        return await finish()
    }

    /// Stops listening, keeping nothing.
    func cancel() {
        cancellations += 1
        recorder?.stop()
        recorder?.deleteRecording()
        recorder = nil
        ended = nil
        owner = nil
        phase = .idle
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #endif
    }

    private func finish() async -> Result<String, Error> {
        let seconds = recorder?.currentTime ?? 0
        recorder?.stop()
        recorder = nil
        ended = nil
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #endif
        phase = .transcribing
        let cancelled = cancellations
        var audioFile = Self.file
        #if DEBUG
        if let path = UserDefaults.standard.string(forKey: "dictationFile") { audioFile = URL(fileURLWithPath: path) }
        #endif
        let said: Result<String, Error>
        do {
            let audio = try Data(contentsOf: audioFile)
            if audioFile == Self.file { try? FileManager.default.removeItem(at: audioFile) }
            said = .success(try await Self.transcribe(audio, seconds: seconds))
        } catch {
            log.error("Dictation failed: \(String(describing: error), privacy: .public)")
            said = .failure(error)
        }
        // Cancelled while it was written out: what was said goes nowhere, and a field listening since is left be.
        guard cancelled == cancellations else { return .failure(CancellationError()) }
        owner = nil
        phase = .idle
        return said
    }

    /// What `audio` says, from OpenAI, through Cue's server or with the user's key.
    private static func transcribe(_ audio: Data, seconds: TimeInterval) async throws -> String {
        var request: URLRequest
        switch try AIAccess.require() {
        case .ownKey(let key):
            request = URLRequest(url: URL(string: "https://api.openai.com/v1/audio/transcriptions")!)
            request.httpMethod = "POST"
            request.timeoutInterval = 60
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
            let boundary = "cue-\(UUID().uuidString)"
            request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
            request.httpBody = form(boundary: boundary, audio: audio, fields: [
                ("model", model), ("prompt", prompt), ("languages[]", "zh"), ("languages[]", "en"),
            ])
        case .points:
            request = try CueServer.request("v1/transcribe", json: [
                "audio": audio.base64EncodedString(), "seconds": seconds,
            ], timeout: 60)
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        try CueServer.check(response)
        let reply = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        guard (response as? HTTPURLResponse)?.statusCode == 200, let text = reply?["text"] as? String else {
            let message = (reply?["error"] as? [String: Any])?["message"] as? String
            throw OpenAIError.server(message ?? String(localized: "OpenAI couldn’t write that down."))
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func form(boundary: String, audio: Data, fields: [(String, String)]) -> Data {
        var body = Data()
        for (name, value) in fields {
            body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".utf8))
        }
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"speech.m4a\"\r\n".utf8))
        body.append(Data("Content-Type: audio/mp4\r\n\r\n".utf8))
        body.append(audio)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        return body
    }

    /// Tells `Dictation` when a recording reached its longest. Separate, because an observable model can't also be an
    /// `NSObject` delegate and still be observed.
    private final class RecorderDelegate: NSObject, AVAudioRecorderDelegate {
        var onEnd: (@MainActor (AVAudioRecorder) -> Void)?

        func audioRecorderDidFinishRecording(_ recorder: AVAudioRecorder, successfully flag: Bool) {
            Task { @MainActor [onEnd] in onEnd?(recorder) }
        }
    }
}

nonisolated enum DictationError: LocalizedError {
    case microphoneOff
    case couldNotRecord

    var errorDescription: String? {
        switch self {
        case .microphoneOff: String(localized: "Allow Cue to use the microphone in Settings to speak instead of typing.")
        case .couldNotRecord: String(localized: "The microphone couldn’t be started.")
        }
    }
}
