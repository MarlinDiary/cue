import Foundation
import SwiftData

/// Which card review deals next: the day's words one after another (`ReviewPlan`), and a word not remembered again and
/// again until it is, as from the foot of a pile (user, 2026-12-24: "把今天这三十个全背会了为止"). It comes back once 20
/// other cards have passed, or sooner when no new ones are left, but never with fewer than 5 between: the further apart
/// a word is called to mind, the longer it stays (Karpicke and Bauernschmidt, 2011: a week later 26% of words recalled
/// once were still known, no more of those then recalled three times running, but 64% of those recalled three times with
/// ten others between, and 75% with thirty; it used to come back after three). At the end, with only a word or two still
/// not known, words already remembered today come between, those hardest to keep first: never a new one. There is always
/// a next card. Review deals one card ahead, the card under the one in play.
struct ReviewQueue {
    struct Card: Equatable, Identifiable {
        var word: UUID
        /// Tells one showing from the next, even of the same word.
        var serial: Int
        /// When it was dealt.
        var dealt: Date
        var id: Int { serial }
    }

    /// The words of review, oldest first: every one with an entry and not left out, and those left out today once they had
    /// been remembered, which only count (`ReviewPlan.leftOut`); or of a deck Ask AI handed over, its cards still on the
    /// wall, left out of review or not, in its own order.
    static func pool(in context: ModelContext, deck: Chat.Deck? = nil) -> [Word] {
        let all = (try? context.fetch(FetchDescriptor<Word>(sortBy: [SortDescriptor(\.createdAt)]))) ?? []
        guard let deck else { return pool(of: all) }
        let byID = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return deck.words.compactMap { byID[$0] }.filter { $0.entryData != nil }
    }

    static func pool(of words: [Word], at now: Date = .now) -> [Word] {
        let start = Recall.dayStart(at: now)
        return words.filter { word in
            guard word.entryData != nil else { return false }
            guard word.hiddenFromReview else { return true }
            return word.recall.map { $0.reviewedAt >= start && $0.forgotten != true } ?? false
        }
    }

    private var plan = ReviewPlan()
    /// When the day began whose words these are.
    private var day = Date.distantPast
    /// The cards dealt so far, and which of them was each word's last.
    private var serial = 0
    private var dealt: [UUID: Int] = [:]

    /// The other cards that come at least between two showings of a word, as long as there are as many; and those after
    /// which a word not remembered comes back though the day's words haven't all been seen.
    private static let apart = 5
    private static let away = 20

    /// Takes up the day's words as they stand: as review opens, and as the wall has changed.
    mutating func take(_ words: [Word], states: [UUID: Recall.State], handed: Bool, at now: Date) {
        let leftOut = Set(plan.leftOut)
        plan = ReviewPlan(of: words, states: states, handed: handed, at: now)
        day = Recall.dayStart(at: now)
        // A deck has its words left out of review as well, but not those left out as it was reviewed.
        guard handed else { return }
        for word in words where word.hiddenFromReview && leftOut.contains(word.id) { plan.leaveOut(word.id) }
    }

    mutating func leaveOut(_ word: UUID) { plan.leaveOut(word) }
    mutating func remove(_ word: UUID) { plan.remove(word) }

    /// Whether a card already out stays, the words taken up anew: if its word still comes up, and hasn't been reviewed
    /// elsewhere meanwhile (`changed`), or its answer shows. As the day ends only one somebody is still at: dealt within
    /// the last five minutes, or its answer shown (`shown`: since when). Review left open overnight had last night's card,
    /// of a word known already, as the first of the new day's (2026-12-24); with its answer showing, having looked at it
    /// the night before would have counted as remembering it.
    func stands(_ card: Card, shown: Date?, changed: Bool, at now: Date) -> Bool {
        guard plan.words.contains(card.word), shown != nil || !changed else { return false }
        return card.dealt >= day || now.timeIntervalSince(shown ?? card.dealt) < 300
    }

    func today(states: [UUID: Recall.State], goal: Int, at now: Date) -> Recall.Today {
        plan.today(states: states, goal: goal, at: now)
    }

    /// The next card, under or after the one of `top`: whichever way that one is answered, if it hasn't been.
    mutating func next(after top: UUID?, states: [UUID: Recall.State], goal: Int, at now: Date) -> Card? {
        guard let word = choose(after: top, states: states, goal: goal, at: now) else { return nil }
        serial += 1
        dealt[word] = serial
        return Card(word: word, serial: serial, dealt: now)
    }

    private func choose(after top: UUID?, states: [UUID: Recall.State], goal: Int, at now: Date) -> UUID? {
        let start = Recall.dayStart(at: now)
        func answered(_ word: UUID) -> Bool { states[word].map { $0.reviewedAt >= start } ?? false }
        func owed(_ word: UUID) -> Bool { states[word]?.forgotten == true }
        /// How many other cards have been dealt since it was; one not dealt since review opened, longer ago than any.
        func since(_ word: UUID) -> Int { dealt[word].map { serial - $0 } ?? .max }
        let seen = plan.words.filter { $0 != top && answered($0) }
        if let word = seen.filter(owed).max(by: { since($0) < since($1) }), since(word) >= Self.away { return word }
        // A word of the round not seen yet. One in play has its place in the round already.
        let new = (plan.ready + plan.others).first { $0 != top && !answered($0) }
        let inPlay = top.map { plan.words.contains($0) && !answered($0) } ?? false
        if let new, today(states: states, goal: goal, at: now).fresh > (inPlay ? 1 : 0) { return new }
        // One not known yet, or those between: the hardly held first, each kind from the longest ago.
        func rank(_ word: UUID) -> Int {
            since(word) < Self.apart ? 3 : owed(word) ? 0 : (states[word]?.stability ?? 0) < 1 ? 1 : 2
        }
        let again = seen.min { a, b in
            let (ra, rb) = (rank(a), rank(b))
            return ra != rb ? ra < rb : since(a) > since(b)
        }
        return again ?? new ?? top.flatMap { plan.words.contains($0) ? $0 : nil }
    }

    #if DEBUG
    /// Deals `word` first, whatever its turn.
    mutating func start(with word: UUID) -> Card {
        serial += 1
        dealt[word] = serial
        return Card(word: word, serial: serial, dealt: .now)
    }
    #endif
}
