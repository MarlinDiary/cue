import AVFoundation
import os

/// The microphone, for `Dictation`: what is said is kept as 16 kHz samples, made small for OpenAI once it is over
/// (`encoded`), and heard as it comes in, a tenth of a second at a time, in `VoiceMeter`'s bands.
///
/// Started and stopped on a queue of its own, one after another. Either takes a few tenths of a second on the phone, and
/// held the screen still on the main thread, where `AVAudioRecorder` was started and stopped until 2026-12-24: just as Add
/// a Word's sign was turning into its bars, and back.
nonisolated final class VoiceRecorder: @unchecked Sendable {
    /// What a fiftieth of a second sounded like, and when it was heard.
    struct Sound: Sendable {
        let time: TimeInterval
        let bands: [Double]
    }

    static let sampleRate = 16_000.0

    private static let queue = DispatchQueue(label: "com.chenye.cue.microphone", qos: .userInitiated)

    private let engine = AVAudioEngine()
    /// Whether the engine has been started: one that hasn't, a file standing in for it, isn't touched to stop it, which
    /// would open the microphone there and then.
    private var isOn = false
    private var converter: AVAudioConverter?
    private var changes: (any NSObjectProtocol)?
    private let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false)!
    private let meter = VoiceMeter()
    /// Told of each tenth of a second as it is heard, and how loud it was in decibels below full scale, off the main thread.
    private let onHeard: @Sendable ([Sound], Double) -> Void
    /// What was recorded, added to on the microphone's own thread.
    private let samples = OSAllocatedUnfairLock(initialState: [Float]())

    init(onHeard: @escaping @Sendable ([Sound], Double) -> Void) {
        self.onHeard = onHeard
    }

    /// Starts recording, the phone's audio taken for it (`SoundSession`).
    func start() async throws {
        try await withCheckedThrowingContinuation { (started: CheckedContinuation<Void, Error>) in
            Self.queue.async { started.resume(with: Result { try self.begin() }) }
        }
    }

    /// Stops recording, once it has started if it is still about to, and returns what was recorded.
    func stop() async -> [Float] {
        await withCheckedContinuation { (stopped: CheckedContinuation<[Float], Never>) in
            Self.queue.async {
                self.end()
                stopped.resume(returning: self.samples.withLock { $0 })
            }
        }
    }

    private func begin() throws {
        #if DEBUG
        if let file = Self.standIn { return play(try Self.samples(in: URL(fileURLWithPath: file))) }
        #endif
        try listen()
        engine.prepare()
        try engine.start()
        isOn = true
        // A headset put on or taken off stops the engine: the recording goes on with what is there now.
        changes = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine,
                                                         queue: nil) { [weak self] _ in
            Self.queue.async { self?.restart() }
        }
    }

    private func end() {
        #if DEBUG
        playing?.cancel()
        #endif
        if let changes { NotificationCenter.default.removeObserver(changes) }
        changes = nil
        guard isOn else { return }
        isOn = false
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
    }

    private func restart() {
        guard isOn else { return }
        engine.inputNode.removeTap(onBus: 0)
        guard (try? listen()) != nil else { return }
        engine.prepare()
        try? engine.start()
    }

    private func listen() throws {
        let input = engine.inputNode
        let heard = input.outputFormat(forBus: 0)
        guard heard.sampleRate > 0, heard.channelCount > 0, let converter = AVAudioConverter(from: heard, to: format) else {
            throw DictationError.couldNotRecord
        }
        converter.downmix = true
        self.converter = converter
        input.installTap(onBus: 0, bufferSize: AVAudioFrameCount(heard.sampleRate / 10), format: heard) { [weak self] buffer, _ in
            guard let self, let samples = Self.converted(buffer, by: converter) else { return }
            hear(samples)
        }
    }

    private func hear(_ new: [Float]) {
        samples.withLock { $0 += new }
        let now = Date.timeIntervalSinceReferenceDate
        let levels = meter.levels(of: new)
        let sounds = levels.enumerated().map { index, bands in
            Sound(time: now - Double(levels.count - 1 - index) * VoiceMeter.blockDuration, bands: bands)
        }
        onHeard(sounds, VoiceMeter.decibels(of: new))
    }

    /// `buffer` as the converter has it: what it hasn't used of it yet, it keeps for the next.
    private static func converted(_ buffer: AVAudioPCMBuffer, by converter: AVAudioConverter) -> [Float]? {
        let ratio = converter.outputFormat.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 16
        guard let output = AVAudioPCMBuffer(pcmFormat: converter.outputFormat, frameCapacity: capacity) else { return nil }
        var isGiven = false
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, input in
            input.pointee = isGiven ? .noDataNow : .haveData
            defer { isGiven = true }
            return isGiven ? nil : buffer
        }
        guard status != .error, output.frameLength > 0, let channel = output.floatChannelData else { return nil }
        return Array(UnsafeBufferPointer(start: channel[0], count: Int(output.frameLength)))
    }

    /// What was recorded, as a small AAC file.
    static func encoded(_ samples: [Float]) throws -> Data {
        let url = URL.temporaryDirectory.appending(path: "said-\(UUID().uuidString).m4a")
        defer { try? FileManager.default.removeItem(at: url) }
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 32_000,
        ]
        let file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        guard !samples.isEmpty, let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat,
                                                              frameCapacity: AVAudioFrameCount(samples.count)),
              let channel = buffer.floatChannelData else { throw DictationError.couldNotRecord }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { channel[0].update(from: $0.baseAddress!, count: $0.count) }
        try file.write(from: buffer)
        file.close()
        return try Data(contentsOf: url)
    }

    #if DEBUG
    /// `-dictationFile <path>`: that recording stands for what is said, for the simulator, which hears nothing;
    /// `-dictationQuiet YES`: with nothing said over it.
    static var standIn: String? { UserDefaults.standard.string(forKey: "dictationFile") }
    private var playing: Task<Void, Never>?

    /// `said` heard as the microphone hears, a tenth of a second at a time, over and over for as long as it is listened to.
    private func play(_ said: [Float]) {
        let quiet = UserDefaults.standard.bool(forKey: "dictationQuiet")
        let tenth = Int(Self.sampleRate / 10)
        playing = Task.detached { [self] in
            var start = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
                let end = min(start + tenth, said.count)
                hear(quiet ? [Float](repeating: 0, count: tenth) : Array(said[start..<end]))
                start = end < said.count ? end : 0
            }
        }
    }

    static func samples(in url: URL) throws -> [Float] {
        let file = try AVAudioFile(forReading: url)
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false)!
        guard let converter = AVAudioConverter(from: file.processingFormat, to: format),
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))
        else { return [] }
        converter.downmix = true
        try file.read(into: buffer)
        return converted(buffer, by: converter) ?? []
    }
    #endif
}
