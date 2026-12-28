import SwiftData
import XCTest
@testable import Cue

/// The words of a day of review and the order they are dealt in, whole days of it answered card by card as `ReviewView`
/// does: the next card dealt while the one in play is still unanswered.
@MainActor
final class ReviewPlanTests: XCTestCase {
    /// In the evening of a day of review.
    private let now = Recall.dayStart(at: Date(timeIntervalSinceReferenceDate: 820_000_000)).addingTimeInterval(15 * 3600)
    private var random = Seeded(state: 20_261_224)

    /// The same numbers every time.
    private struct Seeded: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return state ^ (state >> 29)
        }
    }

    // MARK: A wall

    private struct Wall {
        var words: [Word] = []
        var states: [UUID: Recall.State] = [:]
    }

    /// Its id from the same numbers too: between words alike it decides.
    private func word(_ text: String, savedAt date: Date) -> Word {
        let word = Word(text: text, entry: WordEntry(summary: text, parts: []), createdAt: date)
        word.id = withUnsafeBytes(of: (random.next(), random.next())) { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)) }
        return word
    }

    private func word(_ text: String, added days: Double) -> Word {
        word(text, savedAt: now.addingTimeInterval(-days * 86_400))
    }

    /// So many words of each kind: due again, hardly held, never reviewed, not due yet, and added today.
    private func wall(due: Int = 0, hardly: Int = 0, new: Int = 0, later: Int = 0, added: Int = 0) -> Wall {
        var wall = Wall()
        func add(_ kind: String, _ count: Int, added days: (Int) -> Double, _ state: (Int) -> Recall.State?) {
            for index in 0..<count {
                let word = word("\(kind) \(index)", added: days(index))
                wall.words.append(word)
                wall.states[word.id] = state(index)
            }
        }
        func ago(_ days: Int) -> Date { now.addingTimeInterval(-Double(days) * 86_400) }
        add("due", due, added: { 90 + Double($0) }) {
            let stability = 2 + Double($0 * 7 % 30)
            return .init(stability: stability, difficulty: 2 + Double($0 % 7), reviewedAt: ago(Int(stability) + 1 + $0 % 40),
                         forgotten: false)
        }
        add("hardly", hardly, added: { 60 + Double($0) }) {
            .init(stability: 0.2 + Double($0 % 5) / 10, difficulty: 5 + Double($0 % 5), reviewedAt: ago(1 + $0 % 60),
                  forgotten: $0 % 2 == 0)
        }
        add("new", new, added: { 1 + Double($0) / 3 }) { _ in nil }
        add("later", later, added: { 30 + Double($0) }) {
            .init(stability: 20 + Double($0), difficulty: 3, reviewedAt: ago(1 + $0 % 9), forgotten: false)
        }
        add("added", added, added: { Double($0 + 1) / 1000 }) { _ in nil }
        return wall
    }

    private func kinds(_ ids: some Sequence<UUID>, of wall: Wall) -> [String] {
        let names = Dictionary(uniqueKeysWithValues: wall.words.map { ($0.id, $0.text) })
        return ids.map { String(names[$0]!.prefix { $0 != " " }) }
    }

    private func names(_ ids: some Sequence<UUID>, of wall: Wall) -> [String] {
        let names = Dictionary(uniqueKeysWithValues: wall.words.map { ($0.id, $0.text) })
        return ids.map { names[$0]! }
    }

    // MARK: A sitting

    /// Review as `ReviewView` runs it: a card in play, the next already under it.
    private struct Sitting {
        var words: [Word]
        var states: [UUID: Recall.State]
        var goal: Int
        var handed: Bool
        var now: Date
        var queue = ReviewQueue()
        var top: ReviewQueue.Card?
        var under: ReviewQueue.Card?
        var today = Recall.Today(goal: 1)
        /// The words shown, in turn, and whether each was remembered.
        var shown: [(word: UUID, remembered: Bool)] = []

        init(_ wall: Wall, goal: Int, handed: Bool = false, at now: Date) {
            (words, states, self.goal, self.handed, self.now) = (wall.words, wall.states, goal, handed, now)
            open()
        }

        /// Opened anew, as after the app was closed: nothing is known but what the words hold.
        mutating func open() {
            queue = ReviewQueue()
            queue.take(words, states: states, handed: handed, at: now)
            top = queue.next(after: nil, states: states, goal: goal, at: now)
            under = top.flatMap { queue.next(after: $0.word, states: states, goal: goal, at: now) }
            measure()
        }

        mutating func measure() { today = queue.today(states: states, goal: goal, at: now) }

        /// Whether the word has been remembered today.
        func knows(_ word: UUID) -> Bool {
            guard let state = states[word], state.forgotten != true else { return false }
            return !(state.reviewedAt < Recall.dayStart(at: now))
        }

        mutating func answer(_ remembered: Bool) {
            guard let card = top else { return XCTFail("no card") }
            now += 9
            states[card.word] = Recall.reviewed(states[card.word], remembered: remembered, at: now)
            shown.append((card.word, remembered))
            measure()
            top = under
            under = top.flatMap { queue.next(after: $0.word, states: states, goal: goal, at: now) }
        }
    }

    // MARK: The days' words

    /// In turn two of the words missed within a week, the latest seen first, and one due and still in time, the longest
    /// overdue for its wait first; one in eight is one to start on, in turn the newest never reviewed and the one that has
    /// waited longest. A kind that has run out leaves its places to the other two, and the last of them all to the words to
    /// start on.
    func testInTurn() {
        for wall in [wall(due: 40, hardly: 90, new: 40, later: 20, added: 5), wall(due: 90, hardly: 12, new: 9),
                     wall(due: 9, hardly: 90, new: 40, added: 3)] {
            let plan = ReviewPlan(of: wall.words, states: wall.states, at: now)
            let words = Dictionary(uniqueKeysWithValues: wall.words.map { ($0.id, $0) })
            XCTAssertEqual(Set(plan.ready), Set(wall.words.map(\.id).filter {
                let kind = words[$0]!.text.prefix { $0 != " " }
                return kind != "later" && kind != "added"
            }))
            XCTAssertEqual(Set(plan.ready).count, plan.ready.count)
            func days(_ id: UUID) -> Int {
                DayEnd.shared.days(from: wall.states[id]?.reviewedAt ?? words[id]!.createdAt, to: now)
            }
            enum Kind { case missed, due, start }
            func kind(_ id: UUID) -> Kind {
                guard let state = wall.states[id] else { return .start }
                let wait = max(1, Int(state.stability.rounded()))
                guard days(id) <= 3 * wait + 4 else { return .start }
                return state.forgotten == true || wait == 1 ? .missed : .due
            }
            /// What puts a word in its turn among its kind, the least first.
            func turn(_ id: UUID) -> Double {
                let state = wall.states[id]!
                return kind(id) == .missed ? Double(days(id)) + state.stability / 10
                    : -Double(days(id)) / Double(max(1, Int(state.stability.rounded())))
            }
            var left = plan.ready, starts: [Bool] = []
            for (place, id) in plan.ready.enumerated() {
                let kinds = Set(left.map(kind))
                let wanted: [Kind] = place % 8 == 3 ? [.start, .missed, .due]
                    : place % 3 == 1 ? [.due, .missed, .start] : [.missed, .due, .start]
                XCTAssertEqual(kind(id), wanted.first(where: kinds.contains), "\(place)")
                if kind(id) == .start {
                    let starting = left.filter { kind($0) == .start }
                    let newest = starting.filter { wall.states[$0] == nil }.max { words[$0]!.createdAt < words[$1]!.createdAt }
                    let longest = starting.map(days).max()
                    XCTAssertTrue(id == newest || days(id) == longest, "\(place)")
                    if place % 8 == 3, place < 30, newest != nil { starts.append(id == newest) }
                } else {
                    XCTAssertEqual(turn(id), left.filter { kind($0) == kind(id) }.map(turn).min()!, accuracy: 1e-9, "\(place)")
                }
                left.removeFirst()
            }
            // Of the four in thirty, two are new.
            if starts.count == 4 { XCTAssertEqual(starts.count { $0 }, 2) }
            // Those added today first of the others, the newest first; then the ones not due.
            let added = wall.words.count { $0.text.hasPrefix("added") }
            XCTAssertEqual(names(plan.others.prefix(added), of: wall), (0..<added).map { "added \($0)" })
            XCTAssertTrue(Set(kinds(plan.others.dropFirst(added), of: wall)).isSubset(of: ["later"]))
        }
    }

    /// A goal of five has only one word to start on a day: whatever days it is reviewed on, both kinds come. (By odd and
    /// even days, whoever reviewed every other day never saw a new one: 2026-12-24.)
    func testBothKindsToStartOn() {
        let wall = wall(due: 40, hardly: 40, new: 40)
        for rhythm in 1...14 {
            for first in 0..<rhythm {
                let new = (0..<30).count { session in
                    let day = now.addingTimeInterval(Double(first + session * rhythm) * 86_400)
                    return wall.states[ReviewPlan(of: wall.words, states: wall.states, at: day).ready[3]] == nil
                }
                XCTAssertTrue((9...21).contains(new), "every \(rhythm) days: \(new) of 30")
            }
        }
    }

    /// After a day with more words missed than the next has places, that one brings others too: it isn't the same words
    /// again (user, 2026-11-01: "不能说每天都是同样的 50 个单词作为目标"). The rest of the missed are back within three days,
    /// when no more are missed on them.
    func testDaysAfterManyMissed() {
        var wall = wall(due: 60, new: 60)
        var missed: Set<UUID> = []
        for index in 0..<40 {
            let word = word("missed \(index)", added: 90)
            missed.insert(word.id)
            wall.words.append(word)
            wall.states[word.id] = .init(stability: 0.1 + Double(index) / 100, difficulty: 7, reviewedAt: now - 86_400,
                                         forgotten: false)
        }
        var sitting = Sitting(wall, goal: 30, at: now), back: [Int] = []
        for _ in 0..<3 {
            sitting.open()
            sitting.shown = []
            while sitting.today.progress < 1 { sitting.answer(true) }
            let words = Set(sitting.shown.map(\.word))
            XCTAssertEqual(words.count, 30)
            // Never reviewed; and due, or long unseen.
            XCTAssertGreaterThanOrEqual(kinds(words, of: wall).count { $0 == "new" }, 2)
            XCTAssertGreaterThanOrEqual(kinds(words, of: wall).count { $0 == "due" }, 9)
            missed.subtract(words)
            back.append(40 - missed.count)
            sitting.now += 86_400
        }
        XCTAssertEqual(back.first, 17)
        XCTAssertEqual(back.last, 40)
    }

    /// Review taken up again after a pause of up to a week begins with the words missed last. After a longer one those are
    /// forgotten again, and wait as ones long unseen: first come all the words once remembered that are about to be. (For
    /// some hours of 2026-12-24 the missed ones came first after up to three weeks: whoever reviews every week or two then
    /// saw the same forgotten words each time, and lost those they knew.)
    func testAfterAPause() {
        for days in [1, 2, 7, 8, 14, 60] {
            var wall = wall(new: 40)
            func add(_ kind: String, _ count: Int, stability: Double) {
                for index in 0..<count {
                    let word = word("\(kind) \(index)", added: 90)
                    wall.words.append(word)
                    wall.states[word.id] = .init(stability: stability, difficulty: 6,
                                                 reviewedAt: now.addingTimeInterval(-Double(days) * 86_400),
                                                 forgotten: kind == "missed" && index % 2 == 0)
                }
            }
            add("missed", 40, stability: 0.2)
            // Due after a day, or as long as the pause is.
            add("known", 40, stability: max(Double(days), 2))
            let plan = ReviewPlan(of: wall.words, states: wall.states, at: now)
            var day = Dictionary(kinds(plan.ready.prefix(30), of: wall).map { ($0, 1) }, uniquingKeysWith: +)
            if days > 7 {
                // Two of the words to start on are the ones that have waited longest, missed or never reviewed.
                XCTAssertLessThanOrEqual(day["missed"] ?? 0, 2)
                day["new", default: 0] += day.removeValue(forKey: "missed") ?? 0
            }
            XCTAssertEqual(day, days == 1 ? ["missed": 26, "new": 4] : days <= 7 ? ["missed": 17, "known": 9, "new": 4]
                : ["known": 26, "new": 4], "\(days)")
            // Those not among today's still come, if nothing else is left.
            XCTAssertEqual(kinds(plan.ready, of: wall).count { $0 == "missed" }, 40)
        }
    }

    /// A word remembered is one of those due until three times its wait and four days more have passed, and then waits as
    /// one long unseen; of those due, the one longest overdue for its wait comes first.
    func testInTimeAndNoLonger() {
        /// Which of the words, each held so firmly and last seen so many days ago, are among the day's, and in what order.
        func order(_ held: [(stability: Double, days: Int)]) -> [Int] {
            var full = wall(new: 40)
            let ids = held.enumerated().map { index, held in
                let word = word("held \(index)", added: 200)
                full.words.append(word)
                full.states[word.id] = .init(stability: held.stability, difficulty: 5,
                                             reviewedAt: now.addingTimeInterval(-Double(held.days) * 86_400),
                                             forgotten: false)
                return word.id
            }
            return ReviewPlan(of: full.words, states: full.states, at: now).ready.compactMap(ids.firstIndex(of:))
        }
        XCTAssertEqual(order([(2.3, 2), (2.3, 9), (11, 30), (46, 47), (46, 45)]), [1, 2, 3, 0])
        for (wait, last) in [(2, 10), (11, 37), (46, 142)] {
            for (days, first) in [(wait, true), (last, true), (last + 1, false)] {
                // With one that has waited longer than any, never reviewed.
                var full = wall(new: 40)
                full.words.append(word("old", added: 400))
                let word = word("held", added: 5)
                full.words.append(word)
                full.states[word.id] = .init(stability: Double(wait), difficulty: 5,
                                             reviewedAt: now.addingTimeInterval(-Double(days) * 86_400), forgotten: false)
                let ready = ReviewPlan(of: full.words, states: full.states, at: now).ready
                XCTAssertEqual(ready.first == word.id, first, "\(wait): \(days)")
                XCTAssertTrue(ready.contains(word.id))
            }
        }
    }

    func testAKindThatRunsShort() {
        func day(_ wall: Wall) -> [String: Int] {
            let plan = ReviewPlan(of: wall.words, states: wall.states, at: now)
            XCTAssertEqual(Set(plan.ready).count, plan.ready.count)
            return Dictionary(kinds(plan.ready.prefix(30), of: wall).map { ($0, 1) }, uniquingKeysWith: +)
        }
        for (due, hardly, new, later) in [(40, 40, 4, 0), (40, 0, 40, 0), (0, 40, 40, 0), (40, 0, 0, 9), (0, 40, 0, 9)] {
            let day = day(wall(due: due, hardly: hardly, new: new, later: later))
            XCTAssertEqual(day.values.reduce(0, +), 30)
            XCTAssertNil(day["later"])
            // Never without the new ones, as long as there are any.
            XCTAssertGreaterThanOrEqual(day["new"] ?? 0, min(new, 2))
        }
        XCTAssertEqual(day(wall(new: 40, later: 40)), ["new": 30])
        XCTAssertEqual(day(wall(due: 3, hardly: 2, new: 4, later: 40)), ["due": 3, "hardly": 2, "new": 4])
        XCTAssertEqual(day(wall(later: 40)), [:])
        XCTAssertEqual(day(wall()), [:])
    }

    /// A wall's first day, its words can't wait until tomorrow; and nor on a day with nothing else to review.
    func testWordsAddedToday() {
        for wall in [wall(added: 12), wall(later: 9, added: 12)] {
            var plan = ReviewPlan(of: wall.words, states: wall.states, at: now)
            XCTAssertEqual(names(plan.ready, of: wall).sorted(), (0..<12).map { "added \($0)" }.sorted())
            // Some of them answered, the rest are still the day's.
            var states = wall.states
            for id in plan.ready.prefix(5) { states[id] = Recall.reviewed(nil, remembered: true, at: now) }
            let left = Array(plan.ready.dropFirst(5))
            plan = ReviewPlan(of: wall.words, states: states, at: now)
            XCTAssertEqual(plan.ready, left)
        }
        // With one word from before today to review, they wait: once it has been answered, too.
        let wall = wall(due: 1, added: 12)
        var plan = ReviewPlan(of: wall.words, states: wall.states, at: now)
        XCTAssertEqual(names(plan.ready, of: wall), ["due 0"])
        XCTAssertEqual(plan.others.count, 12)
        var states = wall.states
        states[plan.ready[0]] = Recall.reviewed(states[plan.ready[0]], remembered: true, at: now)
        plan = ReviewPlan(of: wall.words, states: states, at: now)
        XCTAssertEqual(plan.ready, [])
        // Tomorrow they are the new ones.
        let tomorrow = now.addingTimeInterval(86_400)
        XCTAssertEqual(ReviewPlan(of: wall.words, states: states, at: tomorrow).ready.count, 12)
    }

    /// The day's words are the same whenever and wherever they are worked out: review closed and opened again after every
    /// card, words added meanwhile, and whatever was answered how.
    func testTheSameAllDay() {
        for wall in [wall(due: 40, hardly: 40, new: 40, later: 20), wall(due: 4, hardly: 9, new: 14, later: 20),
                     wall(due: 14, new: 2, later: 9), wall(new: 9), wall(hardly: 50, later: 3)] {
            var wall = wall
            let plan = ReviewPlan(of: wall.words, states: wall.states, at: now)
            for (index, id) in plan.ready.enumerated() {
                let left = ReviewPlan(of: wall.words, states: wall.states, at: now.addingTimeInterval(Double(index)))
                XCTAssertEqual(left.ready, Array(plan.ready.dropFirst(index)))
                wall.states[id] = Recall.reviewed(wall.states[id], remembered: Bool.random(using: &random), at: now)
                wall.words.append(word("more \(index)", added: 0.001))
            }
        }
    }

    // MARK: A day card by card

    /// Exactly as many words as the goal come up, and until every one of them is remembered none but those (user,
    /// 2026-12-24: "他应该是把今天这三十个全背会了为止"), never one again with fewer than five others between.
    func testUntilAllAreRemembered() {
        for goal in [5, 10, 30, 50] {
            for chance in [1.0, 0.8, 0.6, 0.3, 0.1] {
                for trial in 0..<6 {
                    let wall = wall(due: 40, hardly: 40, new: 40, later: 20, added: 3)
                    let words = Set(ReviewPlan(of: wall.words, states: wall.states, at: now).ready.prefix(goal))
                    var sitting = Sitting(wall, goal: goal, at: now)
                    var last = 0.0
                    while sitting.today.progress < 1 {
                        XCTAssertTrue(words.contains(sitting.top!.word))
                        // A word already remembered today is not likely to be missed again.
                        let known = sitting.knows(sitting.top!.word)
                        sitting.answer(Double.random(in: 0..<1, using: &random) < (known ? 0.95 : chance))
                        XCTAssertEqual(sitting.today.target, goal)
                        XCTAssertEqual(sitting.today.rounds, 0)
                        XCTAssertLessThanOrEqual(abs(sitting.today.progress - last), 1.0001 / Double(goal))
                        last = sitting.today.progress
                        guard sitting.shown.count < 3000 else { return XCTFail("never done") }
                    }
                    XCTAssertEqual(Set(sitting.shown.map(\.word)), words, "\(goal), \(chance), \(trial)")
                    XCTAssertTrue(words.allSatisfy { sitting.states[$0]?.forgotten == false })
                    var seen: [UUID: Int] = [:]
                    for (index, card) in sitting.shown.enumerated() {
                        if let before = seen[card.word] {
                            XCTAssertGreaterThan(index - before, min(5, goal - 2), "\(goal), \(chance)")
                        }
                        seen[card.word] = index
                    }
                }
            }
        }
    }

    /// Closed and opened again at any point of it, the day still has the same words, and no others.
    func testUntilAllAreRememberedWithBreaks() {
        for trial in 0..<40 {
            let wall = wall(due: 20, hardly: 20, new: 20, later: 20, added: 3)
            let words = Set(ReviewPlan(of: wall.words, states: wall.states, at: now).ready.prefix(15))
            var sitting = Sitting(wall, goal: 15, at: now)
            while sitting.today.progress < 1, sitting.shown.count < 1000 {
                sitting.answer(Double.random(in: 0..<1, using: &random) < 0.6)
                if Int.random(in: 0..<6, using: &random) == 0 { sitting.open() }
            }
            XCTAssertEqual(Set(sitting.shown.map(\.word)), words, "\(trial)")
        }
    }

    /// A word missed comes back after twenty other cards, though the day's words haven't all been seen.
    func testBackAfterTwenty() {
        var sitting = Sitting(wall(due: 40, hardly: 40, new: 40), goal: 50, at: now)
        let missed = sitting.top!.word
        sitting.answer(false)
        var between = 0
        while sitting.top!.word != missed {
            sitting.answer(true)
            between += 1
        }
        XCTAssertEqual(between, 20)
        XCTAssertEqual(sitting.today.forgotten, 1)
        sitting.answer(true)
        XCTAssertEqual(sitting.today.forgotten, 0)
        XCTAssertEqual(sitting.today.remembered, 21)
    }

    /// Past the goal the ring goes round again, with as many words more, not begun before the first are all remembered.
    func testRoundAfterRound() {
        var sitting = Sitting(wall(due: 40, hardly: 40, new: 40, later: 20, added: 3), goal: 30, at: now)
        let ready = ReviewPlan(of: sitting.words, states: sitting.states, at: now).ready
        var closed: [Int] = []
        while sitting.today.remembered < 100, sitting.shown.count < 2000 {
            let before = sitting.today
            sitting.answer(Double.random(in: 0..<1, using: &random) < 0.8)
            let today = sitting.today
            if today.progress == 1, before.progress < 1 { closed.append(today.remembered) }
            XCTAssertEqual(today.rounds, today.remembered == 0 ? 0 : (today.remembered - 1) / 30)
            // Never more words than the round has while one of them isn't remembered.
            XCTAssertLessThanOrEqual(today.answered, (before.remembered + before.forgotten) / 30 * 30 + 30)
            if today.answered > 30 { XCTAssertGreaterThanOrEqual(sitting.shown.count, 30) }
        }
        XCTAssertEqual(Array(Set(closed)).sorted(), [30, 60, 90])
        // In the day's order, round after round.
        var seen = Set<UUID>()
        let order = sitting.shown.map(\.word).filter { seen.insert($0).inserted }
        XCTAssertEqual(order, Array(ready.prefix(order.count)))
    }

    /// The day done, a word of the next round never comes up before every word of the last has been remembered. Only when
    /// one already remembered is missed again as the next round is about to begin does its first word, under that card
    /// already, still come: the one after it waits.
    func testNoNewWordWhileOneIsOwed() {
        for known in [1, 0.9, 0.6] {
            for _ in 0..<30 {
                var sitting = Sitting(wall(due: 40, hardly: 40, new: 40, later: 20), goal: 10, at: now)
                var seen = Set<UUID>()
                var before = sitting.today, news = 0
                for _ in 0..<250 {
                    let today = sitting.today, card = sitting.top!.word
                    let new = seen.insert(card).inserted
                    news = new ? news + 1 : 0
                    if new, today.remembered < today.answered / 10 * 10 {
                        // All were remembered as it was dealt.
                        XCTAssertEqual(before.remembered, before.answered / 10 * 10)
                        XCTAssertEqual(news, 1)
                        XCTAssertLessThan(known, 1)
                    }
                    before = today
                    sitting.answer(Double.random(in: 0..<1, using: &random) < (sitting.knows(card) ? known : 0.7))
                }
            }
        }
    }

    // MARK: Few words

    /// With fewer to review than the goal, those are the day's; done, the ones not due come for whoever goes on, the ring
    /// staying closed as long as they are remembered.
    func testFewerThanTheGoal() {
        var sitting = Sitting(wall(due: 4, hardly: 3, new: 5, later: 40), goal: 30, at: now)
        XCTAssertEqual(sitting.today.target, 12)
        while sitting.today.progress < 1 { sitting.answer(Double.random(in: 0..<1, using: &random) < 0.7) }
        XCTAssertEqual(Set(sitting.shown.map(\.word)).count, 12)
        // The last card may have had one of those already remembered under it.
        while sitting.today.answered == 12 { sitting.answer(true) }
        for _ in 0..<17 {
            XCTAssertEqual(sitting.today.progress, 1)
            sitting.answer(true)
        }
        XCTAssertEqual(sitting.today.remembered, 30)
        sitting.answer(true)
        while sitting.today.remembered < 31 { sitting.answer(true) }
        XCTAssertEqual(sitting.today.rounds, 1)
        XCTAssertEqual(sitting.today.progress, 1.0 / 22, accuracy: 1e-9)
    }

    func testNothingToReview() {
        var sitting = Sitting(wall(later: 12), goal: 30, at: now)
        XCTAssertEqual(sitting.today.target, 0)
        XCTAssertEqual(sitting.today.progress, 1)
        // For whoever goes on all the same, without an end.
        for _ in 0..<100 { sitting.answer(true) }
        XCTAssertEqual(sitting.today.progress, 1)
        XCTAssertEqual(sitting.today.remembered, 12)
        // One forgotten opens the ring, until it is remembered.
        sitting.answer(false)
        XCTAssertEqual(sitting.today.progress, 11.0 / 12, accuracy: 1e-9)
        while sitting.today.forgotten > 0 { sitting.answer(true) }
        XCTAssertEqual(sitting.today.progress, 1)
    }

    /// From one word up, there is always a next card, no word twice running if there is another, and the day gets done.
    func testAFewWords() {
        for count in 1...8 {
            for later in [0, 1, 4] {
                var sitting = Sitting(wall(due: count, later: later), goal: 5, at: now)
                var last: UUID?
                for index in 0..<120 {
                    guard let top = sitting.top else { return XCTFail("no card with \(count) and \(later)") }
                    if count + later > 1 { XCTAssertNotEqual(top.word, last, "\(count) and \(later), card \(index)") }
                    last = top.word
                    sitting.answer(index > 60 || index % 3 > 0)
                }
                XCTAssertEqual(sitting.today.forgotten, 0)
                XCTAssertEqual(sitting.today.answered, count + later)
            }
        }
        XCTAssertNil(Sitting(wall(), goal: 5, at: now).top)
    }

    // MARK: Decks, changes and days

    /// Every card of a deck Ask AI handed over is its day's, due or not; then it goes on without an end.
    func testDeck() {
        var sitting = Sitting(wall(due: 3, hardly: 2, new: 2, later: 6, added: 2), goal: .max, handed: true, at: now)
        XCTAssertEqual(sitting.today.target, 15)
        XCTAssertEqual(sitting.today.progress, 0)
        while sitting.today.progress < 1 { sitting.answer(Double.random(in: 0..<1, using: &random) < 0.7) }
        XCTAssertEqual(sitting.today.remembered, 15)
        for _ in 0..<60 { sitting.answer(true) }
        XCTAssertEqual(sitting.today.progress, 1)
        XCTAssertEqual(sitting.today.rounds, 0)
        sitting.answer(false)
        XCTAssertEqual(sitting.today.progress, 14.0 / 15, accuracy: 1e-9)
    }

    /// A card of a deck left out of review before it has been seen goes from the deck as well, and doesn't come back as the
    /// words are taken up anew: the ring was full with 14 of 14, and then 14 of 15. Put back meanwhile, it comes again; and
    /// words left out before are the deck's all the same.
    func testADeckWordLeftOut() {
        let wall = wall(due: 3, hardly: 2, new: 2, later: 6, added: 2)
        let before = wall.words.first { $0.text == "later 5" }!
        before.hiddenFromReview = true
        var sitting = Sitting(wall, goal: .max, handed: true, at: now)
        XCTAssertEqual(sitting.today.target, 15)
        let left = sitting.under!.word, word = wall.words.first { $0.id == left }!
        func takeUp() {
            sitting.queue.take(sitting.words, states: sitting.states, handed: true, at: sitting.now)
            sitting.measure()
        }
        sitting.queue.leaveOut(left)
        word.hiddenFromReview = true
        sitting.under = sitting.queue.next(after: sitting.top?.word, states: sitting.states, goal: .max, at: now)
        for _ in 0..<3 {
            takeUp()
            XCTAssertEqual(sitting.today.target, 14)
            sitting.answer(true)
        }
        while sitting.today.progress < 1 { sitting.answer(true) }
        XCTAssertEqual(sitting.today.remembered, 14)
        XCTAssertFalse(sitting.shown.contains { $0.word == left })
        XCTAssertTrue(sitting.shown.contains { $0.word == before.id })
        takeUp()
        XCTAssertEqual([sitting.today.remembered, sitting.today.target], [14, 14])
        word.hiddenFromReview = false
        takeUp()
        XCTAssertEqual([sitting.today.remembered, sitting.today.target], [14, 15])
    }

    func testGoalChangedInTheDay() {
        var sitting = Sitting(wall(due: 40, hardly: 40, new: 40), goal: 30, at: now)
        for _ in 0..<20 { sitting.answer(true) }
        XCTAssertEqual(sitting.today.progress, 20.0 / 30, accuracy: 1e-9)
        // Lowered to what has been done, and under it.
        sitting.goal = 20
        sitting.measure()
        XCTAssertEqual([sitting.today.progress, Double(sitting.today.rounds)], [1, 0])
        sitting.goal = 15
        sitting.measure()
        XCTAssertEqual([sitting.today.progress, Double(sitting.today.rounds)], [5.0 / 15, 1])
        // Raised.
        sitting.goal = 50
        sitting.measure()
        XCTAssertEqual([sitting.today.progress, Double(sitting.today.rounds)], [20.0 / 50, 0])
        for _ in 0..<30 { sitting.answer(true) }
        XCTAssertEqual(sitting.today.progress, 1)
        XCTAssertEqual(Set(sitting.shown.map(\.word)).count, 50)
    }

    /// Those missed the day before are the next day's first, however many others have waited longer, and its ring is empty.
    func testTheNextDay() {
        var sitting = Sitting(wall(due: 90, hardly: 90, new: 90), goal: 30, at: now)
        var missed = Set<UUID>()
        for index in 0..<30 {
            if index % 5 == 0 { missed.insert(sitting.top!.word) }
            sitting.answer(index % 5 != 0)
        }
        while sitting.today.progress < 1 { sitting.answer(true) }
        XCTAssertEqual(missed.count, 6)
        let answered = Set(sitting.shown.prefix(30).map(\.word))
        sitting.now = Recall.dayEnd(at: now).addingTimeInterval(3 * 3600)
        sitting.open()
        XCTAssertEqual(sitting.today, .init(goal: 30, ready: sitting.today.ready, others: sitting.today.others))
        XCTAssertEqual(sitting.today.progress, 0)
        let plan = ReviewPlan(of: sitting.words, states: sitting.states, at: sitting.now)
        XCTAssertEqual(plan.ready.count + plan.others.count, 270)
        func interval(_ id: UUID) -> Int { Recall.interval(of: sitting.states[id]!) }
        // In the places of those missed lately, those to be seen again after a day, the least firmly held of them first. One
        // held long before it was missed may hold for a day or two more.
        let again = answered.filter { interval($0) == 1 }
        XCTAssertGreaterThanOrEqual(missed.intersection(again).count, 3)
        let first = plan.ready.enumerated().filter { $0.offset % 8 != 3 && $0.offset % 3 != 1 }.map(\.element)
            .prefix(again.count)
        XCTAssertEqual(Set(first), again)
        let held = first.map { sitting.states[$0]!.stability }
        XCTAssertEqual(held, held.sorted())
        // The others aren't back until they are due.
        for id in answered { XCTAssertEqual(plan.others.contains(id), interval(id) > 1) }
    }

    /// Weeks of review on a wall with hundreds of words waiting, a few added each day, some days without any review: the
    /// words missed come back the next time, those remembered before their time is over (`ReviewPlan.inTime`), a word that
    /// never came back counted as late, and there are new ones every day (user, 2026-12-24: "别让大家白背了，或者背得太重复
    /// 了，或者背得不够重复"). Also for a learner who forgets far faster than FSRS expects: each chance raised to the `power`.
    func testWeeksOfReview() {
        for (goal, more, skipped, power) in [(30, 1, 0.25, 1.0), (30, 1, 0.25, 2), (30, 2, 0.4, 1), (30, 2, 0.4, 2),
                                             (30, 5, 0.4, 1), (50, 5, 0.2, 1), (50, 5, 0.2, 2)] {
            var wall = wall(due: 120, hardly: 60, new: 100, later: 30)
            var now = now, missed: Set<UUID> = [], back: [Bool] = [], soon: [Bool] = [], late: [Bool] = []
            var newOnes: [Int] = []
            /// By word: until which day it is back in time, and after how many it is due.
            var due: [UUID: (by: Int, days: Int)] = [:]
            func came(_ due: (by: Int, days: Int), on day: Int) {
                if due.days <= 7 { soon.append(day <= due.by) } else { late.append(day <= due.by) }
            }
            for day in 0..<60 {
                now = Recall.dayEnd(at: now).addingTimeInterval(15 * 3600)
                for index in 0..<more {
                    wall.words.append(word("more \(day) \(index)", savedAt: now.addingTimeInterval(-3600)))
                }
                guard Double.random(in: 0..<1, using: &random) >= skipped else { continue }
                var sitting = Sitting(wall, goal: goal, at: now)
                var first = Set<UUID>(), missedNow = Set<UUID>()
                while sitting.today.progress < 1, sitting.shown.count < 1000 {
                    let id = sitting.top!.word, state = sitting.states[id]
                    guard first.insert(id).inserted else {
                        sitting.answer(Double.random(in: 0..<1, using: &random) < 0.7)
                        continue
                    }
                    if let due = due.removeValue(forKey: id) { came(due, on: day) }
                    let chance = state.map { pow(Recall.chance(of: $0, since: now, at: now), power) } ?? 0.36
                    let knew = Double.random(in: 0..<1, using: &random) < chance
                    if !knew { missedNow.insert(id) }
                    sitting.answer(knew)
                    let days = Recall.interval(of: sitting.states[id]!)
                    if knew { due[id] = (day + 3 * days + 4, days) }
                }
                XCTAssertEqual(first.count, goal)
                back += missed.map(first.contains)
                newOnes.append(first.count { wall.states[$0] == nil })
                // One held long, and missed, holds a day or two more: it comes when that is over.
                missed = missedNow.filter { Recall.interval(of: sitting.states[$0]!) == 1 }
                wall.states = sitting.states
            }
            for due in due.values where due.by < 60 { came(due, on: 60) }
            func share(_ kind: [Bool]) -> Double { Double(kind.count { $0 }) / Double(kind.count) }
            print("WEEKS \(goal) \(more) \(skipped) \(power): missed", back.count, share(back), "due in a week", soon.count,
                  share(soon), "later", late.count, share(late), "new a day at least", newOnes.min()!)
            XCTAssertGreaterThan(min(back.count, soon.count, late.count), 30)
            // Over six other rows of numbers it was never less than .91, .99 or .88, and 1.
            XCTAssertGreaterThan(share(back), 0.9)
            XCTAssertGreaterThan(share(soon), power > 1 ? 0.85 : 0.97)
            XCTAssertGreaterThan(share(late), 0.99)
            XCTAssertGreaterThan(newOnes.min()!, 0)
        }
    }

    /// A word missed, and left out of review or deleted, goes from the day, and another takes its place.
    func testAWordLeftOut() {
        for deleted in [false, true] {
            let wall = wall(due: 20, hardly: 20, new: 20)
            var sitting = Sitting(wall, goal: 10, at: now)
            for index in 0..<9 { sitting.answer(index != 8) }
            XCTAssertEqual([sitting.today.remembered, sitting.today.forgotten], [8, 1])
            let owed = sitting.shown.last!.word
            if deleted { sitting.queue.remove(owed) } else { sitting.queue.leaveOut(owed) }
            sitting.measure()
            XCTAssertEqual([sitting.today.remembered, sitting.today.forgotten, sitting.today.fresh], [8, 0, 2])
            while sitting.today.progress < 1 { sitting.answer(true) }
            XCTAssertEqual(sitting.shown.filter { $0.word == owed }.count, 1)
        }
    }

    /// One remembered today and left out of review since comes up no more, and counts for the day still: a day that is done
    /// stays done, now, opened anew, and where it is worked out from the words alone.
    func testAKnownWordLeftOut() {
        let wall = wall(due: 20, hardly: 20, new: 20, later: 9)
        var sitting = Sitting(wall, goal: 10, at: now)
        while sitting.today.progress < 1 { sitting.answer(Double.random(in: 0..<1, using: &random) < 0.7) }
        let done = sitting.today, order = ReviewPlan(of: sitting.words, states: sitting.states, at: sitting.now).ready
        // The card in play, one of those known already, and another.
        let known = sitting.top!.word
        XCTAssertTrue(sitting.knows(known))
        let other = sitting.shown.map(\.word).first { $0 != known }!
        for id in [known, other] {
            sitting.queue.leaveOut(id)
            wall.words.first { $0.id == id }!.hiddenFromReview = true
        }
        sitting.measure()
        XCTAssertEqual(sitting.today, done)
        for word in wall.words {
            word.recall = sitting.states[word.id]
            word.entryData = Data()
        }
        let pool = ReviewQueue.pool(of: wall.words, at: sitting.now)
        XCTAssertEqual(pool.count, wall.words.count)
        XCTAssertEqual(ReviewPlan.today(of: pool, goal: 10, at: sitting.now), done)
        sitting.open()
        XCTAssertEqual(sitting.today, done)
        // The words to come are the same.
        XCTAssertEqual(ReviewPlan(of: sitting.words, states: sitting.states, at: sitting.now).ready, order)
        let before = sitting.shown.count
        for _ in 0..<60 { sitting.answer(Double.random(in: 0..<1, using: &random) < 0.8) }
        XCTAssertFalse(sitting.shown.dropFirst(before).contains { $0.word == known || $0.word == other })
        // The next day they are gone altogether; and so today is one left out before it had been remembered.
        let tomorrow = Recall.dayEnd(at: sitting.now) + 3600
        XCTAssertEqual(ReviewQueue.pool(of: wall.words, at: tomorrow).count, wall.words.count - 2)
        XCTAssertEqual(ReviewPlan(of: wall.words, states: ReviewPlan.states(of: wall.words), at: tomorrow).words.count,
                       wall.words.count - 2)
        let fresh = wall.words.first { $0.text == "later 8" }!
        fresh.hiddenFromReview = true
        XCTAssertFalse(ReviewQueue.pool(of: wall.words, at: sitting.now).contains { $0.id == fresh.id })
        // Of a deck they are the deck's all the same.
        XCTAssertEqual(ReviewPlan(of: wall.words, states: ReviewPlan.states(of: wall.words), handed: true, at: tomorrow).ready.count,
                       wall.words.count)
    }

    /// A card already out as the words are taken up anew stays through the day; not once its word was reviewed elsewhere,
    /// unless its answer shows; and into the next day only one somebody is still at as it begins, dealt or its answer shown
    /// in the last five minutes: none left out overnight, whether the app slept until the morning or was there as the day
    /// began (Cue for Mac).
    func testCardsAlreadyOut() {
        let end = Recall.dayEnd(at: now), wall = wall(due: 20, hardly: 20, new: 20)
        /// Whether one dealt then still stands at `date`.
        func stands(dealt: Date, at date: Date, shown: Date? = nil, changed: Bool = false) -> Bool {
            var sitting = Sitting(wall, goal: 10, at: dealt)
            sitting.queue.take(sitting.words, states: sitting.states, handed: false, at: date)
            return sitting.queue.stands(sitting.top!, shown: shown, changed: changed, at: date)
        }
        for date in [now + 3600, end - 1] {
            XCTAssertTrue(stands(dealt: now, at: date))
            XCTAssertTrue(stands(dealt: now, at: date, shown: now + 60))
            XCTAssertFalse(stands(dealt: now, at: date, changed: true))
            XCTAssertTrue(stands(dealt: now, at: date, shown: now + 60, changed: true))
        }
        // As the day ends, and in the morning.
        for (date, reading) in [(end + 1, true), (end + 200, true), (end + 400, false), (end + 5 * 3600, false)] {
            XCTAssertFalse(stands(dealt: now, at: date))
            XCTAssertFalse(stands(dealt: now, at: date, shown: now + 60))
            XCTAssertEqual(stands(dealt: now, at: date, shown: end - 20), reading)
            XCTAssertEqual(stands(dealt: end - 30, at: date), reading)
            XCTAssertEqual(stands(dealt: end - 30, at: date, shown: end - 20), reading)
            XCTAssertFalse(stands(dealt: end - 30, at: date, changed: true))
            XCTAssertEqual(stands(dealt: end - 30, at: date, shown: end - 20, changed: true), reading)
        }
        // Dealt on the new day, it is one of that day's; and not once its word is left out.
        var sitting = Sitting(wall, goal: 10, at: end + 5 * 3600)
        let card = sitting.top!
        XCTAssertTrue(sitting.queue.stands(card, shown: nil, changed: false, at: end + 9 * 3600))
        sitting.queue.leaveOut(card.word)
        XCTAssertFalse(sitting.queue.stands(card, shown: end + 9 * 3600, changed: false, at: end + 9 * 3600))
    }

    // MARK: Forgetting

    /// FSRS-6's own figures, worked out apart from this code.
    func testForgetting() {
        var state = Recall.reviewed(nil, remembered: true, at: now)
        var days = 0
        let intervals = (0..<4).map { _ in
            days += Recall.interval(of: state)
            defer { state = Recall.reviewed(state, remembered: true, at: DayEnd.shared.start(days, daysAfter: now) + 9) }
            return Recall.interval(of: state)
        }
        XCTAssertEqual(intervals, [2, 11, 46, 163])
        let forgotten = Recall.reviewed(.init(stability: 30, difficulty: 5, reviewedAt: now - 30 * 86_400), remembered: false,
                                        at: now)
        XCTAssertEqual(forgotten.stability, 2.324, accuracy: 0.001)
        XCTAssertEqual(forgotten.difficulty, 8.342, accuracy: 0.001)
    }

    /// Seen at ten in the evening and again at eight the next: a day has passed, and counts as one.
    func testDaysAreWhole() {
        let first = Recall.dayStart(at: now).addingTimeInterval(18 * 3600)
        let state = Recall.reviewed(nil, remembered: false, at: first)
        let next = Recall.reviewed(state, remembered: true, at: first.addingTimeInterval(22 * 3600))
        XCTAssertEqual(next.stability, 1.89, accuracy: 0.01)
        // The same evening it is practice: the forgetting was counted, and is only paid off.
        let later = Recall.reviewed(state, remembered: true, at: first.addingTimeInterval(600))
        XCTAssertEqual(later.stability, state.stability)
        XCTAssertEqual(later.reviewedAt, state.reviewedAt)
        XCTAssertEqual(later.forgotten, false)
        XCTAssertTrue(Recall.isDue(later, since: first - 86_400, at: first.addingTimeInterval(22 * 3600)))
        XCTAssertFalse(Recall.isDue(later, since: first - 86_400, at: first.addingTimeInterval(700)))
    }

    /// Worked out as review opens and as it writes: not to be felt, with thousands of words.
    func testQuick() {
        let wall = wall(due: 900, hardly: 900, new: 900, later: 1100, added: 50)
        let start = Date.now
        let plan = ReviewPlan(of: wall.words, states: wall.states, at: now)
        let planned = Date.now.timeIntervalSince(start)
        var queue = ReviewQueue()
        queue.take(wall.words, states: wall.states, handed: false, at: now)
        let dealing = Date.now
        for _ in 0..<20 { _ = queue.next(after: nil, states: wall.states, goal: 30, at: now) }
        let dealt = Date.now.timeIntervalSince(dealing) / 20
        print("PLAN \(plan.words.count) words: planned in \(Int(planned * 1000)) ms, a card dealt in \(dealt * 1000) ms")
        XCTAssertLessThan(planned, 0.5)
        XCTAssertLessThan(dealt, 0.03)
    }
}
