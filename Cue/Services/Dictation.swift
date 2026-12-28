import AVFoundation
import Observation
import OSLog

/// Speaking instead of typing, in the wall's field and Ask AI's (user, 2026-11-01: "把语音输入的功能给做进去"): tapped
/// to start and tapped again to stop, and what was said is put in the field: the wall's, to be looked over and added as
/// typed words are; Ask AI's asks it at once. Or Add a Word held down, which listens while it is (`HoldToSpeak`). Recorded
/// on the phone, then written out by OpenAI's gpt-transcribe, told to expect Chinese and English, as a Chinese speaker's
/// English words come mid-sentence: through Cue's server with points, or straight with the user's key.
@MainActor
@Observable
final class Dictation {
    static let shared = Dictation()

    enum Phase: Equatable {
        case idle, recording, transcribing
    }

    private(set) var phase: Phase = .idle
    /// The field listening, which alone shows it.
    private(set) var owner: String?
    /// The field with a message or a sheet about its listening open over it (`DictationButton`).
    var telling: String?
    /// How loud it has been at the loudest since listening started, 0–1: speech at a phone's distance comes to about
    /// 0.6–0.9, and a quiet room to nothing.
    @ObservationIgnored private(set) var loudest = 0.0
    /// Whether a voice has been heard since then.
    var heard: Bool { loudest > 0.5 }
    /// Whether not a sound has come in half a second of listening, not even the room's hush: the microphone gives nothing.
    var isDeaf: Bool { phase == .recording && sounds.isEmpty && began.duration(to: .now) > .seconds(0.5) }

    /// The longest a recording runs, and so the most one costs: about 0.17 points.
    static let longest: TimeInterval = 60

    /// What was said, as recorded, to be written out.
    struct Recording {
        let audio: Data
        let seconds: TimeInterval
    }

    private static let model = "gpt-transcribe"
    private static let prompt = Prompts.text("transcribe-prompt")

    @ObservationIgnored private let log = Logger(subsystem: "com.chenye.cue", category: "dictation")
    @ObservationIgnored private var recorder: VoiceRecorder?
    /// Which recording this is, for what is heard to be known as its own.
    @ObservationIgnored private var recordings = 0
    /// What was heard this last second: read as the bars are drawn (`voice`), rather than watched, coming as often as it does.
    @ObservationIgnored private var sounds: [VoiceRecorder.Sound] = []
    /// When it began to listen.
    @ObservationIgnored private var began = ContinuousClock.now
    /// What the phone's audio, taken to listen, is given back with (`SoundSession`).
    @ObservationIgnored private var sound: Int?
    /// Whoever listening is about to start for: a second tap meanwhile starts nothing.
    @ObservationIgnored private var startingFor: String?
    /// Waiting for what `stop` writes out, when the recording ran to its end by itself.
    @ObservationIgnored private var ended: ((Result<String, Error>) -> Void)?
    /// How many times listening was cancelled, for a recording being written out meanwhile to know it was.
    @ObservationIgnored private var cancellations = 0
    /// What was said last, when it couldn't be written out: tried again (`retry`), rather than said again.
    @ObservationIgnored private var unwritten: Recording?

    private init() {}

    func isListening(for owner: String) -> Bool { self.owner == owner && phase == .recording }

    /// How loud the voice was at `time` in each of `VoiceMeter`'s bands, 0–1, between the fiftieths of a second heard
    /// either side of it. Nil with nothing listened to, or nothing heard of late.
    func voice(at time: TimeInterval) -> [Double]? {
        guard phase == .recording, let first = sounds.first, let last = sounds.last, time - last.time < 0.3 else { return nil }
        guard let next = sounds.firstIndex(where: { $0.time > time }) else { return last.bands }
        guard next > 0 else { return first.bands }
        let before = sounds[next - 1], after = sounds[next]
        let along = (time - before.time) / (after.time - before.time)
        return zip(before.bands, after.bands).map { $0 + ($1 - $0) * along }
    }

    /// What recording `number` has just heard, and how loud it was in decibels below full scale.
    private func hear(_ new: [VoiceRecorder.Sound], decibels: Double, in number: Int) {
        guard number == recordings, phase == .recording else { return }
        sounds += new
        if let now = new.last?.time { sounds.removeAll { now - $0.time > 1 } }
        loudest = max(loudest, min(max((decibels + 50) / 45, 0), 1))
    }

    /// Starts listening for `owner`, once the microphone is allowed. Whether it did.
    func start(for owner: String, ended: @escaping (Result<String, Error>) -> Void) async throws -> Bool {
        guard phase == .idle, startingFor == nil else { return false }
        startingFor = owner
        defer { startingFor = nil }
        let cancelled = cancellations
        #if DEBUG
        let stood = VoiceRecorder.standIn != nil
        #else
        let stood = false
        #endif
        if !stood {
            guard await AVAudioApplication.requestRecordPermission() else { throw DictationError.microphoneOff }
            // Let go of meanwhile (`HoldToSpeak`).
            guard cancelled == cancellations else { return false }
        }
        self.owner = owner
        self.ended = ended
        unwritten = nil
        sounds = []
        loudest = 0
        recordings += 1
        let number = recordings
        let recorder = VoiceRecorder { [weak self] sounds, decibels in
            Task { @MainActor in self?.hear(sounds, decibels: decibels, in: number) }
        }
        do {
            if !stood { sound = try await SoundSession.shared.take(for: .listening) }
            if cancelled == cancellations { try await recorder.start() }
        } catch {
            log.error("Could not listen: \(String(describing: error), privacy: .public)")
            giveBack()
            if cancelled == cancellations { self.owner = nil }
            throw DictationError.couldNotRecord
        }
        // Cancelled while the audio was taken, or the microphone opened: the field has gone.
        guard cancelled == cancellations else {
            end(recorder)
            return false
        }
        self.recorder = recorder
        began = .now
        phase = .recording
        Task {
            try? await Task.sleep(for: .seconds(Self.longest))
            guard recorder === self.recorder, phase == .recording, let ended = self.ended else { return }
            ended(await finish())
        }
        return true
    }

    /// Stops listening, and writes out what was said.
    func stop() async -> Result<String, Error> {
        guard phase == .recording else { return .failure(CancellationError()) }
        // Tapped again at once: there is nothing to write out yet.
        if sounds.isEmpty, began.duration(to: .now) < .seconds(0.5) {
            cancel()
            return .failure(CancellationError())
        }
        return await finish()
    }

    /// Stops listening for `owner`, and hands over what was said, once the microphone has closed, for it to have written
    /// out itself (`text(of:)`), while the next thing may already be listened to. Nil if it wasn't listening.
    func take(for owner: String) -> Task<Recording, Error>? {
        guard isListening(for: owner) else { return nil }
        self.owner = nil
        phase = .idle
        return recorded()
    }

    /// Whether what was said last is still to be written out, after it couldn't be.
    var canRetry: Bool { unwritten != nil }

    /// Writes out for `owner` what was said last, after it couldn't be.
    func retry(for owner: String) async -> Result<String, Error> {
        guard phase == .idle, let unwritten else { return .failure(CancellationError()) }
        self.owner = owner
        return await write(unwritten)
    }

    /// Stops listening for `owner`, or being about to, keeping nothing; whatever else is listened to is left alone.
    func cancel(for owner: String) {
        if self.owner == owner || startingFor == owner { cancel() }
    }

    /// Stops listening, keeping nothing.
    func cancel() {
        cancellations += 1
        unwritten = nil
        telling = nil
        ended = nil
        owner = nil
        phase = .idle
        if let recorder { end(recorder) }
        recorder = nil
    }

    /// Closes the microphone, keeping nothing, and gives the audio back after it.
    private func end(_ recorder: VoiceRecorder) {
        let sound = sound
        self.sound = nil
        Task {
            _ = await recorder.stop()
            if let sound { await SoundSession.shared.giveBack(sound) }
        }
    }

    /// Lets what other apps play go on.
    private func giveBack() {
        guard let sound else { return }
        self.sound = nil
        Task { await SoundSession.shared.giveBack(sound) }
    }

    private func finish() async -> Result<String, Error> {
        // At once, for the bars to draw in as it is tapped: closing the microphone takes a moment.
        phase = .transcribing
        let cancelled = cancellations
        do {
            let recording = try await recorded().value
            guard cancelled == cancellations else { return .failure(CancellationError()) }
            return await write(recording)
        } catch {
            log.error("Nothing was recorded: \(String(describing: error), privacy: .public)")
            guard cancelled == cancellations else { return .failure(CancellationError()) }
            owner = nil
            phase = .idle
            return .failure(error)
        }
    }

    /// Ends the recording, there and then for the next to begin; the microphone is closed, and what was recorded made
    /// small, after that, off the main thread.
    private func recorded() -> Task<Recording, Error> {
        let recorder = recorder, sound = sound
        self.recorder = nil
        self.sound = nil
        ended = nil
        return Task {
            let samples = await recorder?.stop() ?? []
            if let sound { Task { await SoundSession.shared.giveBack(sound) } }
            let audio = try await Task.detached { try VoiceRecorder.encoded(samples) }.value
            return Recording(audio: audio, seconds: Double(samples.count) / VoiceRecorder.sampleRate)
        }
    }

    /// Writes out what was said; kept, when it can't be, to be tried again (`retry`).
    private func write(_ recording: Recording) async -> Result<String, Error> {
        phase = .transcribing
        let cancelled = cancellations
        let said: Result<String, Error>
        do {
            said = .success(try await text(of: recording))
        } catch {
            said = .failure(error)
        }
        // Cancelled while it was written out: what was said goes nowhere, and a field listening since is left be.
        guard cancelled == cancellations else { return .failure(CancellationError()) }
        if case .failure = said { unwritten = recording } else { unwritten = nil }
        owner = nil
        phase = .idle
        return said
    }

    /// What `recording` says, from OpenAI, through Cue's server or with the user's key.
    func text(of recording: Recording) async throws -> String {
        do {
            return try await Self.transcribe(recording)
        } catch {
            log.error("Dictation failed: \(String(describing: error), privacy: .public)")
            throw error
        }
    }

    /// What was said, as words rather than a sentence, for the wall, which takes words: OpenAI writes even a single word
    /// out as a sentence, "Serendipity.", and the full stop would be taken for part of the word.
    nonisolated static func words(in said: String) -> String {
        var words = said.trimmingCharacters(in: .whitespacesAndNewlines)
        if let last = words.last, ".。".contains(last) { words.removeLast() }
        return words
    }

    private static func transcribe(_ recording: Recording) async throws -> String {
        var request: URLRequest
        switch try AIAccess.require() {
        case .ownKey(let key):
            request = URLRequest(url: URL(string: "https://api.openai.com/v1/audio/transcriptions")!)
            request.httpMethod = "POST"
            request.timeoutInterval = 60
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
            let boundary = "cue-\(UUID().uuidString)"
            request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
            request.httpBody = form(boundary: boundary, audio: recording.audio, fields: [
                ("model", model), ("prompt", prompt), ("languages[]", "zh"), ("languages[]", "en"),
            ])
        case .points:
            request = try CueServer.request("v1/transcribe", json: [
                "audio": recording.audio.base64EncodedString(), "seconds": recording.seconds,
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
