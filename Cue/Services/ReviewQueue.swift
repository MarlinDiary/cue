import Foundation

/// Which word review shows next: a word not remembered, once a few other cards have passed; otherwise the word most
/// likely forgotten now (`Recall`), never one of the last few dealt, so a card never comes twice running while there
/// are others to show. There is always a next card. Review deals one card ahead, the card under the one in play.
struct ReviewQueue {
    struct Card: Equatable, Identifiable {
        var word: UUID
        /// Shown again because it wasn't remembered a few cards ago.
        var comeback: Bool
        /// Tells one showing from the next, even of the same word.
        var serial: Int
        var id: Int { serial }
    }

    private var shown: [UUID] = []
    /// Words not remembered, and how many cards are still to be dealt before each comes back.
    private var comebacks: [UUID: Int] = [:]
    private var serial = 0

    /// How many other cards come between two showings of a word: three, or as many as there are.
    private static func gap(_ count: Int) -> Int { min(3, max(count - 1, 0)) }

    /// The word that comes next, and whether it is back because it wasn't remembered.
    private func choose(among words: [Word], states: [UUID: Recall.State], at now: Date) -> (word: UUID, comeback: Bool)? {
        guard !words.isEmpty else { return nil }
        let ids = Set(words.map(\.id))
        if let due = comebacks.first(where: { $0.value <= 0 && ids.contains($0.key) })?.key { return (due, true) }
        let recent = Set(shown.suffix(Self.gap(words.count)))
        // A word forgotten and not remembered since comes first, as the most likely forgotten: so too in a later review
        // the same day, when its comeback, here, is gone.
        let chances = Dictionary(words.map { word in
            let state = states[word.id]
            return (word.id, state?.forgotten == true ? 0 : Recall.chance(of: state, since: word.createdAt, at: now))
        }, uniquingKeysWith: { a, _ in a })
        let pick = words.filter { !recent.contains($0.id) }.min { a, b in
            let ca = chances[a.id] ?? 1, cb = chances[b.id] ?? 1
            return ca != cb ? ca < cb : a.createdAt < b.createdAt
        }
        return ((pick ?? words[0]).id, false)
    }

    mutating func next(among words: [Word], states: [UUID: Recall.State], at now: Date) -> Card? {
        guard let (word, comeback) = choose(among: words, states: states, at: now) else { return nil }
        // Dealt, whether as a comeback or in its turn, it no longer has one owed.
        comebacks[word] = nil
        for key in comebacks.keys { comebacks[key, default: 0] -= 1 }
        shown.append(word)
        if shown.count > 8 { shown.removeFirst(shown.count - 8) }
        serial += 1
        return Card(word: word, comeback: comeback, serial: serial)
    }

    /// The word wasn't remembered: it comes back once a few other cards have been dealt.
    mutating func forgot(_ word: UUID, among count: Int) {
        comebacks[word] = Self.gap(count)
    }

    #if DEBUG
    /// Deals `word` first, whatever its turn.
    mutating func start(with word: UUID) -> Card {
        shown.append(word)
        serial += 1
        return Card(word: word, comeback: false, serial: serial)
    }
    #endif
}
