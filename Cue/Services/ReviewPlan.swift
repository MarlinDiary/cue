import Foundation

/// The words of a day of review, and the order they come up in: as many as the day's goal, the same all day, on every
/// device and after a restart (user, 2026-12-24: "这三十个单词，难道不应该是今天就固定就是这三十个了吗？"). Nothing is
/// kept of it: it is worked out from what each word holds, and a word not answered yet holds what it did as the day
/// began.
///
/// The words of each kind take turns. Of every three places two are for those to be seen again after a single day, the
/// latest seen first: the ones missed lately, and hard ones remembered once since. The third is for those remembered
/// that are due, the one longest overdue for its wait first. Both only as long as they are in time: until three times
/// the wait and four days have passed, which for one missed is a week. And one place in eight is for a word to start
/// on: in turn the newest never reviewed, and the one that has waited longest, never reviewed, or not seen again in
/// time. Once none missed or due are left, the rest of the day is for those.
///
/// No kind waits until another is through, or it is learnt in vain. With every word missed first, as it was for some
/// hours on 2026-12-24, the ones remembered on the days before were hardly ever back in time; with the likeliest still
/// known first of those due, the ones that had waited longest were passed over until they were forgotten; with those
/// missed kept up for three weeks, they were forgotten again by then, and from whoever reviews every week or two they
/// took the places of the ones that could still be kept; and without words to start on, a day could be the last one
/// over again (user, 2026-11-01: "不能说每天都是同样的 50 个单词作为目标").
///
/// It is measured by whether anything is learnt in vain, not seen again before its time is over (user, 2026-12-24: "别
/// 让大家白背了，或者背得太重复了，或者背得不够重复"; "总觉得可能还是没那么正确的"): carried on for four months on a
/// wall of hundreds of words, a few added each day, some days without any review, by four memories, one as FSRS expects
/// it and three that forget far faster. Of the words remembered 0 to 9 in 100 are lost so, where it was 14 to 31 with every
/// word missed first, and 6 to 60 before that, with a third each of words due, hardly held and new, those worth most
/// first. Of those missed 89 to 100 in 100 are back the next day of review, for 1 to 14 with the thirds, and 60 to 78
/// in 100 cards are remembered as they come up, for 48 to 67. With a week or two between days of review 6 to 12 in 100
/// are lost, for a quarter and all of them. The price: whoever forgets no faster than FSRS expects, or not by much,
/// knows up to a fifth fewer words in the end than with the thirds, on a sixth fewer cards a day; with a goal of 40
/// instead of 30, about as many.
struct ReviewPlan {
    /// The day's words not answered yet, in turn: the round under way takes the first of them, the next round the ones
    /// after those.
    private(set) var ready: [UUID] = []
    /// The others not answered yet, for whoever goes on when none are left: the words added today, which come up from
    /// tomorrow on, and those not due, the most likely forgotten first.
    private(set) var others: [UUID] = []
    /// Every word that can come up, answered today or not, as they were given.
    private(set) var words: [UUID] = []
    /// Those left out of review once they had been remembered today: they come up no more, and count for the day still.
    /// Without them a day that was done was one word short again (user, 2026-10-18: "今天一天已经完成了…它会返回，就是变成没
    /// 完成的状态"): the card in play as the ring closes is one already known, the likeliest to be let go of.
    private(set) var leftOut: [UUID] = []

    /// Whether a word last seen so many days ago, and due after `interval`, is still in time: one missed for a week, so
    /// that it is for whoever reviews once a week.
    private static func inTime(_ days: Int, _ interval: Int) -> Bool { days <= 3 * interval + 4 }
    /// Whether a place in the day is for a word to start on, or for one due: of the first five one and two, for a goal of
    /// five to bring every kind.
    private static func starts(_ place: Int) -> Bool { place % 8 == 3 }
    private static func keeps(_ place: Int) -> Bool { place % 3 == 1 }

    /// `states`: each word's as review keeps it, none for one never reviewed. `handed`: of a deck Ask AI handed over every
    /// word is the day's, due or not.
    init(of words: [Word] = [], states: [UUID: Recall.State] = [:], handed: Bool = false, at now: Date = .now) {
        /// A word, and what puts it in its turn, the least first.
        struct Turn {
            var id: UUID
            var order: (Double, Double)
        }
        let dayStart = Recall.dayStart(at: now)
        var again: [Turn] = [], due: [Turn] = [], slipped: [Turn] = [], later: [Turn] = []
        // Never reviewed.
        var new: [Word] = [], added: [Word] = []
        // How many were answered today, and whether any the wall had before today was.
        var answered = 0, began = false
        for word in words {
            if word.hiddenFromReview, !handed {
                guard let state = states[word.id], state.reviewedAt >= dayStart, state.forgotten != true else { continue }
                leftOut.append(word.id)
                answered += 1
                began = began || word.createdAt < dayStart
                continue
            }
            self.words.append(word.id)
            guard let state = states[word.id] else {
                if word.createdAt < dayStart { new.append(word) } else { added.append(word) }
                continue
            }
            if state.reviewedAt >= dayStart {
                answered += 1
                began = began || word.createdAt < dayStart
                continue
            }
            let days = DayEnd.shared.days(from: state.reviewedAt, to: now), interval = Recall.interval(of: state)
            let missed = state.forgotten == true || interval == 1
            if !missed, days < interval {
                let chance = Recall.chance(days: Double(days), stability: state.stability)
                later.append(Turn(id: word.id, order: (chance, 0)))
            } else if !Self.inTime(days, interval) {
                slipped.append(Turn(id: word.id, order: (state.reviewedAt.timeIntervalSinceReferenceDate, 0)))
            } else if missed {
                again.append(Turn(id: word.id, order: (Double(days), state.stability)))
            } else {
                due.append(Turn(id: word.id, order: (-Double(days) / Double(interval), state.stability)))
            }
        }
        // With nothing else to review as the day began, as on the wall's first, the words added today are the day's.
        if handed || !began && again.isEmpty && due.isEmpty && slipped.isEmpty && new.isEmpty {
            new += added
            added = []
        }
        func inOrder(_ turns: [Turn]) -> ArraySlice<UUID> {
            turns.sorted { $0.order != $1.order ? $0.order < $1.order : $0.id.uuidString < $1.id.uuidString }.map(\.id)[...]
        }
        func bySaved(_ words: [Word], newestFirst: Bool) -> [Turn] {
            words.map { word in
                let saved = word.createdAt.timeIntervalSinceReferenceDate
                return Turn(id: word.id, order: (newestFirst ? -saved : saved, 0))
            }
        }
        var taken: Set<UUID> = []
        func next(of words: inout ArraySlice<UUID>) -> UUID? {
            while let word = words.popFirst() {
                if taken.insert(word).inserted { return word }
            }
            return nil
        }
        var latest = inOrder(again), pressing = inOrder(due)
        var newest = inOrder(bySaved(new, newestFirst: true))
        var longest = inOrder(slipped + bySaved(new, newestFirst: false))
        /// A word to start on, of the two kinds in turn.
        func nextToStart(_ turn: Int) -> UUID? {
            turn.isMultiple(of: 2) ? next(of: &newest) ?? next(of: &longest) : next(of: &longest) ?? next(of: &newest)
        }
        // By its place in the day, which the words answered so far have taken: however many those are, the ones left are
        // the same. Which of the two to start on comes first changes from day to day, for a goal of a few words to bring
        // both, and by the golden section, which brings both whatever the days between: with the days counted off by twos,
        // whoever reviewed every other day saw only the one.
        let days = Double(DayEnd.shared.days(from: Date(timeIntervalSinceReferenceDate: 0), to: now))
        let turn = (days * 0.618034).truncatingRemainder(dividingBy: 1) < 0.5 ? 0 : 1
        for place in answered..<answered + again.count + due.count + slipped.count + new.count {
            let word = if Self.starts(place) {
                nextToStart(place / 8 + turn)
            } else if Self.keeps(place) {
                next(of: &pressing) ?? next(of: &latest)
            } else {
                next(of: &latest) ?? next(of: &pressing)
            }
            // Once no word missed or due is left, the rest of the day is for words to start on; and the other way round.
            guard let word = word ?? nextToStart(place + turn) ?? next(of: &latest) ?? next(of: &pressing) else { break }
            ready.append(word)
        }
        others = Array(inOrder(bySaved(added, newestFirst: true))) + Array(inOrder(later))
        if handed { (ready, others) = (ready + others, []) }
    }

    /// Takes a word out, left out of review.
    mutating func leaveOut(_ word: UUID) {
        guard words.contains(word) else { return }
        remove(word)
        leftOut.append(word)
    }

    /// Takes a word out, deleted.
    mutating func remove(_ word: UUID) {
        ready.removeAll { $0 == word }
        others.removeAll { $0 == word }
        words.removeAll { $0 == word }
    }

    /// How the day stands with the words answered since, by their states now.
    func today(states: [UUID: Recall.State], goal: Int, at now: Date) -> Recall.Today {
        let start = Recall.dayStart(at: now)
        var today = Recall.Today(goal: goal)
        for word in words {
            guard let state = states[word], state.reviewedAt >= start else { continue }
            if state.forgotten == true { today.forgotten += 1 } else { today.remembered += 1 }
        }
        today.remembered += leftOut.count { id in
            states[id].map { $0.reviewedAt >= start && $0.forgotten != true } ?? false
        }
        func left(_ words: [UUID]) -> Int { words.count { states[$0].map { $0.reviewedAt < start } ?? true } }
        today.ready = left(ready)
        today.others = left(others)
        return today
    }

    /// How today stands, from the words themselves (`ReviewQueue.pool`), where no review is under way.
    static func today(of words: [Word], goal: Int = Recall.dailyGoal, at now: Date = .now) -> Recall.Today {
        let states = Self.states(of: words)
        return ReviewPlan(of: words, states: states, at: now).today(states: states, goal: goal, at: now)
    }

    static func states(of words: [Word]) -> [UUID: Recall.State] {
        Dictionary(words.compactMap { word in word.recall.map { (word.id, $0) } }, uniquingKeysWith: { first, _ in first })
    }
}
