import XCTest
@testable import Cue

/// A long conversation's oldest messages let go twenty at a time, so what goes up with a question begins the same way
/// for ten questions on end, for OpenAI's prompt cache to serve.
@MainActor
final class ChatWindowTests: XCTestCase {
    func testAllGoUpToEighty() {
        for count in 0...80 {
            XCTAssertEqual(Chats.forgotten(of: count), 0, "\(count)")
        }
    }

    func testLetGoTwentyAtATime() {
        var before = 0
        for count in 81...400 {
            let forgotten = Chats.forgotten(of: count)
            XCTAssertEqual(forgotten % 20, 0, "\(count)")
            XCTAssertLessThanOrEqual(count - forgotten, 80, "\(count)")
            XCTAssertGreaterThan(count - forgotten, 60, "\(count)")
            XCTAssertGreaterThanOrEqual(forgotten, before, "\(count)")
            before = forgotten
        }
    }

    /// A question and its answer at a time, from the 41st question (the 81st message): the first message to go up
    /// stays the same for ten questions running.
    func testTheBeginningHoldsForTenQuestions() {
        let starts = stride(from: 81, through: 279, by: 2).map { Chats.forgotten(of: $0) }
        for first in stride(from: 0, to: starts.count, by: 10) {
            XCTAssertEqual(Set(starts[first..<first + 10]).count, 1, "questions \(41 + first)–\(50 + first)")
        }
    }
}
