import AVFoundation
import XCTest
@testable import Cue

/// Reading aloud: where voices are kept, and what is taken for a reading.
final class ReadAloudTests: XCTestCase {
    /// The names voices have been kept under since 2026-10-06, on phones, in iCloud and on the server: were the first to
    /// change, every word's voice would be asked for again.
    func testVoicesKeepTheirNames() {
        XCTAssertEqual(ReadAloud.names(for: "lighthouse"), [
            "56a32ae95c2eb3e37cc8fe82909773d8f41433b63514251747b22f0cead8ced3",
            "c2b8f58dc5772ec31488418dc16f7ed7d7c59166a49c1e5e0c5984d02c11f2f6",
        ])
    }

    /// A reading is one that says the text, whichever way it is written, and nothing else.
    func testWhatIsSaidIsTheText() {
        for (text, transcript) in [("What do you mean by that?", "\"What do you mean by that?\""), ("façade", "Facade."),
                                   ("AT&T", "AT&T"), ("Don’t underestimate me.", "Don't underestimate me."), ("24/7", "24/7")] {
            XCTAssertEqual(ReadAloud.said(transcript), ReadAloud.said(text), text)
        }
        for (text, transcript) in [("I want to die.", "I’m really sorry you’re feeling that way."), ("hello", "Hello! How can I help?"),
                                   ("AT&T", "\"AT&"), ("take for granted", "take for")] {
            XCTAssertNotEqual(ReadAloud.said(transcript), ReadAloud.said(text), text)
        }
    }

    /// A sixth of a second of a tone, as an MP3, which is what OpenAI sends and nothing here can write.
    private static let tone = Data(base64Encoded: """
        //NExAASeGqcP1gYAAu2SWgM7Z2w9d6p1juO8BfwznNJzOUxhLRopsTh+XyykpKSkpKTAEwfB8H31AhwfP5QMSnKB/h739Hv6Pf/DAPn6wICGgH+
        U9/QgAJBBgsIbmNT//NExAkUSPaUA5xoAmYnTx0gtBYvnWw8YJLh1QumURUYNBS4b6nNgEdAdIHr+J8I0F2JH/HKOEyHsPb/zEul0yLxe/KgqIgr
        /BURBUFf+WCoKiI8CtUAUWeAqH2h6Xlu//NExAoR+FpUd94AAFH0taYFIQRg9C9GBsE2YNYZhzZr2GXoGSYPIPhgdgaGB+AwDABUAqarSn6nuf1f
        s/f/0aaLP//p/9n+r0fSFkgGV4Ya2oACQBMDAaMPSBN6b5Mj//NExBUS0Fo8TO/0QIBTAgQfE0fhcjMKVBBz8TDTmzFBizaKip3Lhy3hjatdGmz+
        ++706dFn+tSqtBT7Ow77/9OjYiqiftliKYCAgwhBUxqGo8Ok40TGwhDLjOY4+Qwf//NExBwWmnY0AO/ETMBsjASwJEwAwBABIA+IAAwvOl4yx55B
        l7L//91fstP7WU3606fb/T3T/vbtrRk7/ev+lG9Kw2lCZLbxrKxtVRagAIJ6TPOzRIMWCQHE+c9hoZ3D//NExBQSuFY8Tu/0QOmBCBUZgb7oyYBg
        CxmP7GAahUsKBU/mlwPB1GZtTbnb496xv6O379ytfo9qNvf92orR7dnu3d4aHlXOWfIQBDAUAiME4IQwcAOzE2ELMJsJMwmA//NExBwYaL5MEV5A
        AKY1mPcjE1HuMcIOwwbAXAUDaYEoCpgDgFhgB6823n6SklFJepwFAWGS7/onLu9oLnvy58oCDgQOUCQwsDwf6T6v//93/LUxISEglMoFBX+bGhgG
        //NExA0UePKYAZt4AFQINhQJ/zYiRQgHCIjAP8CAXkcbcaSq/5aFvVanbnalz/+7ZFtgiPYtdQv//AiXiQ45YKD+JxGIGCUkzlCgnLl1f6CiEkxB
        TUU0LjCqqqqqqqqq//NExA4AAANIAcAAAKqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqq
        qqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqq
        """, options: .ignoreUnknownCharacters)!

    /// Two seconds, of which `seconds` have a tone in them, from `start` on.
    private func recording(_ decibels: Double?, from start: Double = 0, seconds: Double) throws -> URL {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 24_000, channels: 1))
        let count = AVAudioFrameCount(2 * 24_000)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count))
        buffer.frameLength = count
        for at in 0..<Int(count) {
            let sounds = (start...(start + seconds)).contains(Double(at) / 24_000)
            let amplitude = decibels.map { sounds ? pow(10, $0 / 20) : 0 } ?? 0
            buffer.floatChannelData![0][at] = Float(amplitude * sin(Double(at) / 9))
        }
        let file = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).wav")
        try AVAudioFile(forWriting: file, settings: format.settings).write(from: buffer)
        return file
    }

    /// Nothing at all, and the hiss of a recording with nothing in it, aren't heard; a voice is, however little of it.
    func testARecordingOfNothingIsTold() async throws {
        let (nothing, hiss) = (try recording(nil, seconds: 0), try recording(-55, seconds: 2))
        let (voice, short) = (try recording(-18, seconds: 2), try recording(-18, seconds: 0.1))
        let late = try recording(-18, from: 1.9, seconds: 0.1)
        let heard = await [ReadAloud.isHeard(nothing), ReadAloud.isHeard(hiss), ReadAloud.isHeard(voice), ReadAloud.isHeard(short),
                           ReadAloud.isHeard(late),
                           ReadAloud.isHeard(URL.temporaryDirectory.appending(path: "none.mp3"))]
        XCTAssertEqual(heard, [false, false, true, true, true, false])
    }

    /// With the user's own key: what is no reading (nothing in it, an answer, one that goes on and on) is asked for once
    /// more, and given up after that; anything else that goes wrong is asked no more, and isn't taken for a text AI
    /// wouldn't read.
    func testATextIsReadAgainOnce() async throws {
        let voice = Self.tone
        // Two seconds of frames with nothing in them (server/src/mock.ts).
        let hush = Data((0..<41).flatMap { _ in [0xFF, 0xF3, 0x84, 0xC0] + [UInt8](repeating: 0, count: 188) })
        func said(_ words: String, _ sound: Data) -> (Int, String) {
            (200, #"{"choices": [{"message": {"audio": {"data": "\#(sound.base64EncodedString())", "transcript": "\#(words)"}}}]}"#)
        }
        let right = said("It was serendipity.", voice)
        let silent = said("It was serendipity.", hush), answer = said("How lovely!", voice)
        let endless = (400, #"{"error": {"message": "Could not finish the message because max_tokens or model output limit was reached."}}"#)
        URLProtocol.registerClass(OpenAIStand.self)
        defer { URLProtocol.unregisterClass(OpenAIStand.self) }
        func read(_ answers: (Int, String)...) async -> (outcome: String, asked: Int) {
            OpenAIStand.answers = answers
            OpenAIStand.asked = []
            do {
                let sound = try await ReadAloud.ask("It was serendipity.", key: "key")
                return (sound == voice ? "read" : "something else", OpenAIStand.asked.count)
            } catch {
                return (error is ReadAloud.Unread ? "unread" : "failed", OpenAIStand.asked.count)
            }
        }
        for (answers, outcome, asked) in [([right], "read", 1), ([silent, right], "read", 2), ([answer, right], "read", 2),
                                          ([endless, right], "read", 2), ([answer, endless], "unread", 2), ([silent, silent], "unread", 2),
                                          ([(401, "{}")], "failed", 1), ([(429, "{}")], "failed", 1), ([answer, (500, "")], "failed", 2)] {
            let got = switch answers.count { case 1: await read(answers[0]); default: await read(answers[0], answers[1]) }
            XCTAssertEqual(got.outcome, outcome)
            XCTAssertEqual(got.asked, asked)
        }
        // What is sent, as the server sends it (server/src/reading.ts).
        _ = await read(right)
        XCTAssertEqual(OpenAIStand.asked.first as NSDictionary?, [
            "model": "gpt-audio-1.5", "modalities": ["text", "audio"], "audio": ["voice": "marin", "format": "mp3"],
            "temperature": 0.6, "max_completion_tokens": 193, "store": false,
            "messages": [["role": "system", "content": Prompts.text("reading-instructions")],
                         ["role": "user", "content": "Read this aloud, word for word, and say nothing else:\n\n\"It was serendipity.\""]],
        ] as NSDictionary)
    }
}

/// OpenAI made up: each request gets the next of `answers`.
private nonisolated final class OpenAIStand: URLProtocol {
    nonisolated(unsafe) static var answers: [(Int, String)] = []
    nonisolated(unsafe) static var asked: [[String: Any]] = []

    override class func canInit(with request: URLRequest) -> Bool { request.url?.host() == "api.openai.com" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        var body = Data()
        if let stream = request.httpBodyStream {
            stream.open()
            var piece = [UInt8](repeating: 0, count: 4096)
            while case let count = stream.read(&piece, maxLength: piece.count), count > 0 { body.append(contentsOf: piece[..<count]) }
            stream.close()
        }
        Self.asked.append((try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:])
        let (status, answer) = Self.answers.isEmpty ? (404, "") : Self.answers.removeFirst()
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!,
                            cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(answer.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
