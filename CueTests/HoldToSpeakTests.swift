import XCTest
@testable import Cue

/// What Add a Word, held down to speak, makes of what was said and of where the finger went.
@MainActor
final class HoldToSpeakTests: XCTestCase {
    func testWordsLoseTheSentencesFullStop() {
        XCTAssertEqual(Dictation.words(in: "Serendipity."), "Serendipity")
        XCTAssertEqual(Dictation.words(in: " Break a leg. \n"), "Break a leg")
        XCTAssertEqual(Dictation.words(in: "缘分。"), "缘分")
        XCTAssertEqual(Dictation.words(in: "How are you?"), "How are you?")
        XCTAssertEqual(Dictation.words(in: "Anchor, compass, lantern."), "Anchor, compass, lantern")
    }

    func testNothingSaidIsNoWord() {
        XCTAssertEqual(Dictation.words(in: ""), "")
        XCTAssertEqual(Dictation.words(in: " . "), "")
    }

    /// Kept a little off the button, all round; let go of beyond.
    func testFingerSlidesOff() {
        let circle = CGRect(x: 394, y: 432, width: 48, height: 48)
        func keeps(_ x: CGFloat, _ y: CGFloat) -> Bool { HoldToSpeak.keeps(CGPoint(x: x, y: y), on: circle) }
        XCTAssertTrue(keeps(418, 456))
        XCTAssertTrue(keeps(360, 456))
        XCTAssertFalse(keeps(350, 456))
        XCTAssertTrue(keeps(418, 400))
        XCTAssertFalse(keeps(418, 385))
        XCTAssertTrue(keeps(418, 510))
        XCTAssertFalse(keeps(418, 530))
    }
}
