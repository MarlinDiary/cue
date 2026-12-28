import Accelerate
import AVFoundation
import CryptoKit

/// A text read aloud by OpenAI, asked for with the user's own key; for points, Cue's server does the same
/// (server/src/reading.ts). Its last model that did nothing but read, gpt-4o-mini-tts, is shut down on 2027-01-06, and
/// the one that took its place talks. So what it says is checked before anyone hears it: now and then it makes a
/// recording of nothing, or answers a text instead of reading it out (one in a hundred each, on 360 texts, 2026-12-27;
/// the old one made as many of nothing).
nonisolated enum ReadAloud {
    private static let model = "gpt-audio-1.5"
    /// One of the two voices OpenAI recommends for the best quality.
    private static let voice = "marin"
    private static let instructions = Prompts.text("reading-instructions")
    private static let formerInstructions = Prompts.text("speech-instructions")
    /// What isn't right the first time is, nearly always, the second.
    private static let takes = 2

    /// A text's voice, as its file and in the store (`Voice`), named by everything that shapes its sound: as the model
    /// before read it, which is played on, and as it is read now.
    static func names(for text: String) -> [String] {
        [["gpt-4o-mini-tts", voice, formerInstructions, text], [model, voice, instructions, text]].map { shaping in
            SHA256.hash(data: Data(shaping.joined(separator: "\u{1F}").utf8)).map { String(format: "%02x", $0) }.joined()
        }
    }

    /// No take of a text was a reading of it.
    struct Unread: Error {}

    /// Has `text` read, as an MP3.
    @concurrent
    static func ask(_ text: String, key: String) async throws -> Data {
        var request = URLRequest(url: URL(string: "https://api.openai.com/v1/chat/completions")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: [
            "model": model, "modalities": ["text", "audio"], "audio": ["voice": voice, "format": "mp3"],
            "temperature": 0.6, "max_completion_tokens": mostTokens(for: text), "store": false,
            "messages": [["role": "system", "content": instructions],
                         ["role": "user", "content": Prompts.text("reading-request", ["text": text])]],
        ])
        for _ in 1...takes {
            let (data, response) = try await URLSession.shared.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode
            // OpenAI's way of saying that a take came to all it may: it went on and on.
            if status == 400, String(decoding: data, as: UTF8.self).contains("max_tokens") { continue }
            guard status == 200 else { throw URLError(.badServerResponse) }
            let answer = try JSONDecoder().decode(Answer.self, from: data)
            guard let spoken = answer.choices.first?.message.audio, said(spoken.transcript) == said(text),
                  let sound = Data(base64Encoded: spoken.data) else { continue }
            let file = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).mp3")
            defer { try? FileManager.default.removeItem(at: file) }
            try sound.write(to: file)
            if await isHeard(file) { return sound }
        }
        throw Unread()
    }

    private struct Answer: Decodable {
        struct Choice: Decodable { var message: Message }
        struct Message: Decodable { var audio: Spoken? }
        struct Spoken: Decodable { var data, transcript: String }
        var choices: [Choice]
    }

    /// The most tokens a take may come to: three times what it should, 20 a second, for 0.8 seconds and a twelfth of one
    /// a character, or a quarter of one for a figure or a Chinese character. No reading came to that; what isn't one goes
    /// on and on.
    private static func mostTokens(for text: String) -> Int {
        let slow = text.unicodeScalars.count { ("0"..."9").contains($0) || (0x2E80...0xFFEF).contains($0.value) }
        return Int(60 * (0.8 + Double(text.count - slow) / 12 + Double(slow) / 4)) + 50
    }

    /// What a text says, however it is written: its letters and figures alone.
    static func said(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).filter { $0.isLetter || $0.isNumber }
    }

    /// Whether anything can be heard in a voice. The loudest moment of one with nothing in it came to 58 decibels below
    /// full scale at the most, and of any other to 15 at the least (875 of them, 2026-12-27).
    @concurrent
    static func isHeard(_ voice: URL) async -> Bool {
        guard let file = try? AVAudioFile(forReading: voice),
              let second = AVAudioPCMBuffer(pcmFormat: file.processingFormat,
                                            frameCapacity: AVAudioFrameCount(file.processingFormat.sampleRate)) else { return false }
        // A second at a time, up to the first with something in it.
        while file.framePosition < file.length, (try? file.read(into: second)) != nil, second.frameLength > 0,
              let samples = second.floatChannelData?[0] {
            if vDSP.maximumMagnitude(UnsafeBufferPointer(start: samples, count: Int(second.frameLength))) > 0.01 { return true }
        }
        return false
    }
}
