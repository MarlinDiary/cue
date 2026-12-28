import SwiftData
import XCTest
@testable import Cue

/// The days review's streak is counted by: met as the day's ring closed, and a day with nothing to review by itself.
@MainActor
final class ReviewHistoryTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }
    /// In the evening of a day of review.
    private let now = Recall.dayStart(at: Date(timeIntervalSinceReferenceDate: 820_000_000)).addingTimeInterval(15 * 3600)

    override func setUp() async throws {
        let schema = Schema([Word.self, Conversation.self, Voice.self, ReviewDay.self])
        container = try ModelContainer(for: schema, configurations: ModelConfiguration(
            schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none))
    }

    override func tearDown() async throws { container = nil }

    private func ago(_ days: Int) -> Date { now.addingTimeInterval(-Double(days) * 86_400) }

    @discardableResult
    private func add(_ count: Int, added days: Int, stability: Double? = nil, reviewed: Int = 0, forgotten: Bool = false) -> [Word] {
        (0..<count).map { index in
            let word = Word(text: "word \(index)", entry: WordEntry(summary: "", parts: []), createdAt: ago(days))
            word.recall = stability.map {
                Recall.State(stability: $0, difficulty: 5, reviewedAt: ago(reviewed), forgotten: forgotten)
            }
            context.insert(word)
            return word
        }
    }

    private var words: [Word] { (try? context.fetch(FetchDescriptor<Word>(sortBy: [SortDescriptor(\.text)]))) ?? [] }
    private var records: [String: [Int]] {
        let all = (try? context.fetch(FetchDescriptor<ReviewDay>())) ?? []
        XCTAssertEqual(Set(all.map(\.day)).count, all.count)
        return Dictionary(uniqueKeysWithValues: all.map { ($0.day, [$0.remembered, $0.goal]) })
    }

    private func key(_ days: Int) -> String { ReviewHistory.key(for: ago(days)) }

    private func streak(at date: Date? = nil) -> Int {
        let records = (try? context.fetch(FetchDescriptor<ReviewDay>())) ?? []
        return ReviewHistory.streak(in: ReviewHistory.days(words: words, records: records, goal: 30, at: date ?? now),
                                    at: date ?? now).current
    }

    /// Answers given and written, as review writes them.
    private func answer(_ given: [Word], remembered: Bool = true, goal: Int = 30, at date: Date? = nil) {
        let date = date ?? now
        ReviewHistory.notePastDays(of: words, in: context, goal: goal, at: date)
        ReviewHistory.noteRestDays(of: words, in: context, at: date)
        for word in given { word.recall = Recall.reviewed(word.recall, remembered: remembered, at: date) }
        ReviewHistory.noteToday(of: words, in: context, goal: goal, at: date)
    }

    func testMetAsTheRingCloses() {
        let words = add(40, added: 9)
        answer(Array(words.prefix(29)))
        XCTAssertEqual(records, [key(0): [29, 30]])
        XCTAssertEqual(streak(), 0)
        answer([words[29]])
        XCTAssertEqual(records, [key(0): [30, 30]])
        XCTAssertEqual(streak(), 1)
        // One forgotten again, or a higher goal, and it stays met; its words still count up.
        answer([words[29]], remembered: false)
        XCTAssertEqual(records, [key(0): [30, 30]])
        answer([words[30], words[31]], goal: 50)
        XCTAssertEqual(records, [key(0): [31, 30]])
        XCTAssertEqual(streak(), 1)
    }

    /// Fewer to review than the goal: those close the day.
    func testFewerThanTheGoal() {
        let due = add(7, added: 9, stability: 3, reviewed: 5)
        let later = add(40, added: 9, stability: 50, reviewed: 5)
        answer(due)
        XCTAssertEqual(records[key(0)], [7, 7])
        XCTAssertEqual(streak(), 1)
        answer([later[0]], remembered: false)
        XCTAssertEqual(records[key(0)], [7, 7])
        answer([later[0], later[1]])
        XCTAssertEqual(records[key(0)], [9, 9])
    }

    /// Two days with nothing to review, then today: the streak runs on through them, before today's first answer and
    /// after it.
    func testDaysWithNothingToReview() {
        add(6, added: 20, stability: 3, reviewed: 3)
        context.insert(ReviewDay(day: key(3), remembered: 6, goal: 6, at: ago(3)))
        context.insert(ReviewDay(day: key(4), remembered: 5, goal: 5, at: ago(4)))
        XCTAssertEqual(streak(), 4)
        XCTAssertEqual(records.count, 2)
        answer([words[0]])
        XCTAssertEqual(records, [key(4): [5, 5], key(3): [6, 6], key(2): [0, 0], key(1): [0, 0], key(0): [1, 6]])
        XCTAssertEqual(streak(), 4)
        answer(Array(words.dropFirst()))
        XCTAssertEqual(streak(), 5)
    }

    /// A day missed with words to review ends the streak, however long after.
    func testADayMissed() {
        add(6, added: 20, stability: 1, reviewed: 3)
        context.insert(ReviewDay(day: key(3), remembered: 6, goal: 6, at: ago(3)))
        XCTAssertEqual(streak(), 0)
        answer(words)
        XCTAssertEqual(records, [key(3): [6, 6], key(0): [6, 6]])
        XCTAssertEqual(streak(), 1)
        // The days until they are due again count by themselves; the one they are due on, once it has gone by, ends it.
        let rest = Recall.interval(of: words[0].recall!)
        XCTAssertGreaterThan(rest, 1)
        for day in 1..<rest { XCTAssertEqual(streak(at: now + Double(day) * 86_400), 1 + day) }
        XCTAssertEqual(streak(at: now + Double(rest) * 86_400), rest)
        XCTAssertEqual(streak(at: now + Double(rest + 1) * 86_400), 0)
        // One word more, never reviewed, is due the day after it was added.
        add(1, added: 0)
        XCTAssertEqual(streak(at: now + 86_400), 1)
        XCTAssertEqual(streak(at: now + 2 * 86_400), 0)
    }

    /// Nothing to review today either: it counts, and one tried all the same and forgotten doesn't undo it.
    func testNothingToReviewToday() {
        let words = add(6, added: 20, stability: 9, reviewed: 1)
        XCTAssertEqual(streak(), 2)
        answer([words[0]], remembered: false)
        XCTAssertEqual(records[key(0)], [0, 0])
        answer([words[1], words[2]])
        XCTAssertEqual(records[key(0)], [2, 0])
        XCTAssertEqual(streak(), 2)
        answer([words[0]])
        XCTAssertEqual(records[key(0)], [3, 3])
        XCTAssertEqual(streak(), 2)
    }

    /// Not told from words still coming from iCloud: nothing is noted but as answers are written.
    func testNotNotedAsWordsCome() {
        add(6, added: 20, stability: 9, reviewed: 4)
        ReviewHistory.notePastDays(of: words, in: context, goal: 30, at: now)
        XCTAssertEqual(records, [key(4): [6, 6]])
        // Reviewed today on another device, which has noted what there was.
        let words = self.words
        words[0].recall?.reviewedAt = now - 60
        answer([words[1]])
        XCTAssertEqual(Set(records.keys), [key(4), key(0)])
    }
}
