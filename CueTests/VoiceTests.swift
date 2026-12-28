import XCTest
@testable import Cue

/// How the voice is heard: its three bands of pitch, for the bars that go with it, and what is recorded of it.
@MainActor
final class VoiceTests: XCTestCase {
    /// 16 kHz samples of each part in turn: a tone `decibels` below full scale, its waves running on from one part to the
    /// next, or with no tone, silence.
    private func samples(_ parts: [(frequency: Double, decibels: Double?, seconds: Double)]) -> [Float] {
        var samples: [Float] = []
        var phase = 0.0
        for part in parts {
            let amplitude = part.decibels.map { pow(10, $0 / 20) * 2.0.squareRoot() } ?? 0
            for _ in 0..<Int(part.seconds * 16_000) {
                samples.append(Float(amplitude * sin(phase)))
                phase += 2 * .pi * part.frequency / 16_000
            }
        }
        return samples
    }

    /// What a meter makes of `samples`, a tenth of a second at a time, as the microphone hands them on.
    private func levels(_ samples: [Float]) -> [[Double]] {
        let meter = VoiceMeter()
        return stride(from: 0, to: samples.count, by: 1600).flatMap { start in
            meter.levels(of: Array(samples[start..<min(start + 1600, samples.count)]))
        }
    }

    /// Each whole fiftieth of a second has a level for each bar; what is short of one waits for the next.
    func testEachFiftiethOfASecondHasALevelForEachBar() {
        let meter = VoiceMeter()
        let first = meter.levels(of: samples([(200, -20, 1000.0 / 16_000)]))
        XCTAssertEqual(first.count, 3)
        XCTAssertTrue(first.allSatisfy { $0.count == 3 && $0.allSatisfy { (0...1).contains($0) } })
        // 40 samples left over and 600 more: two fiftieths.
        XCTAssertEqual(meter.levels(of: [Float](repeating: 0, count: 600)).count, 2)
    }

    func testSilenceAndTheRoomsHushMoveNothing() {
        XCTAssertTrue(levels(samples([(0, nil, 1)])).allSatisfy { $0 == [0, 0, 0] })
        var seed: UInt32 = 1
        let hush = (0..<16_000).map { _ -> Float in
            seed = seed &* 1_664_525 &+ 1_013_904_223
            return Float(Int32(bitPattern: seed >> 1) % 113 - 56) / 32_768
        }
        XCTAssertTrue(levels(hush).allSatisfy { $0 == [0, 0, 0] })
    }

    /// A low sound lifts the first bar and not the last; a high one, as an "s" is, the last and not the first.
    func testALowSoundLiftsTheFirstBarAndAHighOneTheLast() throws {
        let low = try XCTUnwrap(levels(samples([(150, -20, 1)])).last)
        XCTAssertEqual(low[0], 1)
        XCTAssertEqual(low[2], 0)
        let high = try XCTUnwrap(levels(samples([(3000, -20, 1)])).last)
        XCTAssertEqual(high[2], 1)
        XCTAssertEqual(high[0], 0)
    }

    /// A syllable 12 dB quieter stands lower, until the band's loudest of late has fallen back to it.
    func testAQuieterSyllableStandsLower() throws {
        let all = levels(samples([(150, -20, 1), (150, -32, 3)]))
        XCTAssertEqual(all[49][0], 1)
        XCTAssertTrue((0.3...0.9).contains(all[51][0]))
        XCTAssertEqual(try XCTUnwrap(all.last)[0], 1)
    }

    /// What was said is as long and as loud in the file OpenAI is sent.
    func testWhatWasSaidIsKept() throws {
        let said = samples([(0, nil, 0.5), (300, -20, 1), (0, nil, 0.5)])
        let audio = try VoiceRecorder.encoded(said)
        let file = URL.temporaryDirectory.appending(path: "voice-tests.m4a")
        defer { try? FileManager.default.removeItem(at: file) }
        try audio.write(to: file)
        let heard = try VoiceRecorder.samples(in: file)
        XCTAssertEqual(Double(heard.count), Double(said.count), accuracy: 2200)
        XCTAssertEqual(VoiceMeter.decibels(of: heard[14_000..<18_000]), -20, accuracy: 1.5)
        XCTAssertLessThan(VoiceMeter.decibels(of: heard[1000..<5000]), -50)
    }

    /// Four kilobytes a second, past what the file begins with.
    func testWhatWasSaidIsSmall() throws {
        let second = (0..<16_000).map { _ in Float.random(in: -0.2...0.2) }
        let short = try VoiceRecorder.encoded(second), long = try VoiceRecorder.encoded((0..<11).flatMap { _ in second })
        XCTAssertLessThan(short.count, 40_000)
        XCTAssertEqual(Double(long.count - short.count) / 10, 4000, accuracy: 800)
    }

    func testNothingRecordedIsNoRecording() {
        XCTAssertThrowsError(try VoiceRecorder.encoded([]))
    }
}

/// Add a Word's sign, from the ＋ into the bars, the dots and the ✓, and back into the ＋.
@MainActor
final class AddWordSignTests: XCTestCase {
    private var now = Date(timeIntervalSinceReferenceDate: 0)

    private func pass(_ seconds: Double, _ sign: AddWordSign) {
        for _ in 0..<Int(seconds * 120) {
            now += 1.0 / 120
            sign.move(to: now, calm: false)
        }
    }

    private func assertIsPlus(_ sign: AddWordSign, line: UInt = #line) {
        let plus = sign.drawing(thin: 0.2)
        let ends = plus.strokes.map { [$0.from.x, $0.from.y, $0.to.x, $0.to.y] }
        for (end, expected) in zip(ends, [[-0.9, 0, 0, 0], [0, -0.9, 0, 0.9], [0, 0, 0.9, 0]]) {
            for (is_, should) in zip(end, expected) { XCTAssertEqual(is_, should, accuracy: 0.01, line: line) }
        }
        XCTAssertEqual(plus.width, 0.2, accuracy: 0.002, line: line)
        XCTAssertTrue(plus.strokes.allSatisfy { $0.light > 0.99 }, line: line)
        XCTAssertEqual(sign.shareInButton, 1, line: line)
        XCTAssertEqual(sign.shareOverFinger, 0, line: line)
    }

    func testStartsAsThePlus() {
        let sign = AddWordSign()
        XCTAssertTrue(sign.isStill)
        assertIsPlus(sign)
    }

    /// Held, it has gone up over the finger as bars; let go of, it is back in the button as dots, then the ＋.
    func testHeldAndLetGoOf() {
        let sign = AddWordSign()
        sign.look = .bars
        pass(0.6, sign)
        XCTAssertFalse(sign.isStill)
        XCTAssertEqual(sign.shareInButton, 0)
        XCTAssertEqual(sign.shareOverFinger, 1)
        sign.look = .dots
        pass(0.6, sign)
        XCTAssertEqual(sign.shareInButton, 1)
        XCTAssertEqual(sign.shareOverFinger, 0)
        let dots = sign.drawing(thin: 0.2)
        XCTAssertTrue(dots.strokes.allSatisfy { abs($0.from.x - $0.to.x) < 0.03 && abs($0.from.y - $0.to.y) < 0.03 })
        sign.look = .plus
        pass(1, sign)
        XCTAssertTrue(sign.isStill)
        assertIsPlus(sign)
    }

    func testTicked() {
        let sign = AddWordSign()
        sign.look = .dots
        pass(0.5, sign)
        sign.look = .tick
        pass(1, sign)
        let tick = sign.drawing(thin: 0.2)
        // One line, down and up again: its strokes meet at the corner.
        XCTAssertEqual(tick.strokes[0].to.x, tick.strokes[2].from.x, accuracy: 0.01)
        XCTAssertGreaterThan(tick.strokes[0].to.y, tick.strokes[0].from.y)
        XCTAssertLessThan(tick.strokes[2].to.y, tick.strokes[2].from.y)
        sign.look = .plus
        pass(1.5, sign)
        XCTAssertTrue(sign.isStill)
        assertIsPlus(sign)
    }
}
