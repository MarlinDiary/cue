import XCTest
@testable import Cue

/// When confetti falls in review: as the day's goal is reached, and each time as many words again are remembered.
@MainActor
final class CelebrationTests: XCTestCase {
    private static let suite = "celebration-tests"
    private var defaults: UserDefaults!
    private let now = Date(timeIntervalSinceReferenceDate: 820_000_000)

    override func setUp() async throws {
        defaults = UserDefaults(suiteName: Self.suite)
        defaults.removePersistentDomain(forName: Self.suite)
    }

    override func tearDown() async throws { defaults.removePersistentDomain(forName: Self.suite) }

    /// The counts of words remembered confetti fell at, of `counts` as they came one after another, on a day with `ready`
    /// words to review and `others` besides.
    private func falls(_ counts: [Int], goal: Int = 30, ready: Int = 384, others: Int = 0, at now: Date? = nil) -> [Int] {
        // As many answered as have been remembered at the most.
        var most = 0
        func day(_ remembered: Int) -> Recall.Today {
            most = max(most, remembered)
            return .init(goal: goal, remembered: remembered, forgotten: most - remembered, ready: max(ready - most, 0),
                         others: min(others, ready + others - most))
        }
        let days = counts.map(day)
        return zip(days, days.dropFirst()).filter { before, today in
            Recall.celebrates(from: before, to: today, at: now ?? self.now, in: defaults)
        }.map(\.1.remembered)
    }

    func testEachTimeAsManyWordsAreRemembered() {
        XCTAssertEqual(falls(Array(0...95)), [30, 60, 90])
    }

    func testForgottenAndRememberedAgain() {
        XCTAssertEqual(falls([28, 29, 30, 29, 30, 31, 30, 29, 30, 31]), [30])
        XCTAssertEqual(falls([58, 59, 60, 59, 60, 61, 60, 59, 60]), [60])
    }

    /// Changed in the day, the goal is a new one to reach.
    func testGoalChanged() {
        XCTAssertEqual(falls(Array(0...35)), [30])
        XCTAssertEqual(falls(Array(35...55), goal: 50), [50])
        XCTAssertEqual(falls(Array(55...75), goal: 10), [60, 70])
    }

    func testAnotherDay() {
        XCTAssertEqual(falls(Array(0...65)), [30, 60])
        let tomorrow = now.addingTimeInterval(86_400)
        // The first answer of a day counts from the day before's words, no longer today's.
        XCTAssertEqual(falls([65] + Array(1...61), at: tomorrow), [30, 60])
    }

    /// Once, as all there are to review are remembered; and as many as the goal, for whoever goes on.
    func testFewerWordsThanTheGoal() {
        XCTAssertEqual(falls(Array(0...12), ready: 12), [12])
        XCTAssertEqual(falls([12, 11, 12], ready: 12), [])
        XCTAssertEqual(falls(Array(12...70), ready: 12, others: 90), [30, 60])
        XCTAssertEqual(falls([0, 0], ready: 0), [])
    }

    /// The ring closed from the start, with nothing to review: only the goal itself is something to celebrate.
    func testNothingToReview() {
        XCTAssertEqual(falls(Array(0...40), ready: 0, others: 90), [30])
    }

    func testWordsRememberedToday() {
        func state(_ hoursAgo: Double, forgotten: Bool?) -> Recall.State {
            Recall.State(stability: 3, difficulty: 5, reviewedAt: Recall.dayStart(at: now).addingTimeInterval(-hoursAgo * 3600),
                         forgotten: forgotten)
        }
        let states = [nil, state(1, forgotten: false), state(-1, forgotten: true), state(-1, forgotten: false),
                      state(-2, forgotten: nil), state(0, forgotten: false)]
        XCTAssertEqual(Recall.rememberedToday(states, at: now), 3)
    }

    /// How far round the ring is, and how often it has been round.
    func testRing() {
        func ring(_ remembered: Int, _ forgotten: Int = 0, ready: Int, others: Int = 0, goal: Int = 30) -> [Double] {
            let today = Recall.Today(goal: goal, remembered: remembered, forgotten: forgotten, ready: ready, others: others)
            return [today.progress, Double(today.rounds)]
        }
        XCTAssertEqual(ring(0, ready: 300), [0, 0])
        XCTAssertEqual(ring(15, 3, ready: 300), [0.5, 0])
        XCTAssertEqual(ring(30, ready: 300), [1, 0])
        XCTAssertEqual(ring(36, ready: 300), [0.2, 1])
        XCTAssertEqual(ring(60, ready: 300), [1, 1])
        XCTAssertEqual(ring(63, ready: 300), [0.1, 2])
        // One forgotten again on the second time round, and so many that the first is open again.
        XCTAssertEqual(ring(35, 1, ready: 300), [5.0 / 30, 1])
        XCTAssertEqual(ring(27, 9, ready: 300), [0.9, 0])
        // Fewer to review than the goal, then the others besides; none at all; and the last time round, of fewer words.
        XCTAssertEqual(ring(6, ready: 6, others: 90), [0.5, 0])
        XCTAssertEqual(ring(20, ready: 0, others: 90), [1, 0])
        XCTAssertEqual(ring(0, ready: 0, others: 90), [1, 0])
        XCTAssertEqual(ring(0, ready: 0), [1, 0])
        XCTAssertEqual(ring(35, ready: 5), [0.5, 1])
        XCTAssertEqual(ring(40, ready: 0), [1, 1])
        // A deck: every one of its words.
        XCTAssertEqual(ring(3, 1, ready: 8, goal: .max), [0.25, 0])
        XCTAssertEqual(ring(12, ready: 0, goal: .max), [1, 0])
    }
}
