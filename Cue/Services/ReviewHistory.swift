import Foundation
import SwiftData

/// The days the user has reviewed, for review's streak and its calendar (`StreakSheet`; user, 2026-12-16: "加一个
/// Streak 的这个图标…点到那个图标上之后的话，有一个日历的弹窗…有助于激励我们每天背单词"). A day counts towards the
/// streak once its goal was met: as many words remembered that day as it asked (`Recall.Today.target`), the day's ring
/// closed; and a day with nothing to review, whose ring was closed from the start, counts by itself.
///
/// Days are noted as review goes (`ReviewDay`, from 2026-12-16 on). Before that, and on a device with an older Cue, only
/// each word's latest review is known, which stands in: a day then counts the words last reviewed on it, fewer than it
/// had if some came up again later, never more; and is noted as such (`notePastDays`) before more of them do.
enum ReviewHistory {
    struct Day: Hashable {
        var remembered: Int
        /// The words it asked for; none if there was nothing to review.
        var goal: Int
        /// Noted at the time, rather than worked out from the words' latest reviews.
        var noted: Bool

        var met: Bool { remembered >= goal && (goal > 0 || noted) }
    }

    /// The days in a row with their goals met, up to today (or yesterday, while today's isn't met yet: a streak runs on
    /// until a whole day goes by), and the most there have been.
    struct Streak: Equatable {
        var current: Int
        var best: Int
    }

    /// The key of the review day a moment falls in: that day's date as `yyyy-MM-dd`, the day beginning when review's does
    /// (`Recall.dayStart`).
    static func key(for date: Date) -> String {
        let start = Recall.dayStart(at: date)
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: start)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// Midday of the day a key names, for stepping from day to day across changes of clock.
    static func date(of key: String) -> Date? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return Calendar.current.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12))
    }

    /// Notes today's count, from every word's latest review, as today's record: called as review writes its answers. Its
    /// goal once met stays met, though a word be forgotten again, or the daily goal raised, that same day.
    static func noteToday(of words: [Word], in context: ModelContext, goal: Int = Recall.dailyGoal, at now: Date = .now) {
        let remembered = Recall.rememberedToday(words.map(\.recall), at: now)
        let target = ReviewPlan.today(of: ReviewQueue.pool(of: words, at: now), goal: goal, at: now).target
        let key = key(for: now)
        let records = (try? context.fetch(FetchDescriptor<ReviewDay>(predicate: #Predicate { $0.day == key }))) ?? []
        if let record = records.max(by: { $0.remembered < $1.remembered }) {
            guard record.remembered != remembered || record.goal != target else { return }
            if record.remembered >= record.goal, remembered < target {
                guard remembered > record.remembered else { return }
            } else {
                record.goal = target
            }
            record.remembered = remembered
            record.updatedAt = now
        } else if remembered > 0 {
            context.insert(ReviewDay(day: key, remembered: remembered, goal: target, at: now))
        }
    }

    /// Notes the days before today that the words' latest reviews tell more of than any record does: reviewed on a device
    /// whose Cue notes none, or heard of only since. Reviewed again, a word leaves the day it was on, which then counts
    /// one fewer, until a day whose goal was met no longer has it (2026-12-22: a day's words remembered on an iPad with
    /// an older Cue were due again two days later). So this runs as the app comes up, as words come from
    /// iCloud, and before any answer is written. `words`: every word, if they are at hand.
    static func notePastDays(of words: [Word]? = nil, in context: ModelContext, goal: Int = Recall.dailyGoal,
                             at now: Date = .now) {
        let words = words ?? (try? context.fetch(FetchDescriptor<Word>())) ?? []
        let today = Recall.dayStart(at: now)
        var counts: [String: Int] = [:]
        for word in words {
            guard let state = word.recall, state.forgotten != true, state.reviewedAt < today else { continue }
            counts[key(for: state.reviewedAt), default: 0] += 1
        }
        guard !counts.isEmpty else { return }
        let noted = Dictionary(grouping: (try? context.fetch(FetchDescriptor<ReviewDay>())) ?? [], by: \.day)
        var changed = false
        for (day, count) in counts {
            if let record = noted[day]?.max(by: { $0.remembered < $1.remembered }) {
                guard record.remembered < count else { continue }
                record.remembered = count
                record.updatedAt = now
            } else {
                context.insert(ReviewDay(day: day, remembered: count, goal: min(goal, words.count), at: now))
            }
            changed = true
        }
        if changed { try? context.save() }
    }

    /// Notes the days there was nothing to review on (`restDays`), today too, before an answer changes the words they are
    /// told by. Only then, not as words come from iCloud: with half of them here, a day would seem to have had none due.
    static func noteRestDays(of words: [Word], in context: ModelContext, at now: Date = .now) {
        let records = (try? context.fetch(FetchDescriptor<ReviewDay>())) ?? []
        for day in restDays(words: words, reviewed: records.map(\.day), at: now) {
            context.insert(ReviewDay(day: day, remembered: 0, goal: 0, at: now))
        }
    }

    /// The days after the last with any review, up to today, that had nothing to review: nothing reviewed since, the
    /// words are as they were then. None once a word has been reviewed today.
    private static func restDays(words: [Word], reviewed: [String], at now: Date) -> [String] {
        let last = words.compactMap(\.recall?.reviewedAt).max()
        guard let last, last < Recall.dayStart(at: now) else { return [] }
        let pool = ReviewQueue.pool(of: words, at: now).map { (state: $0.recall, saved: $0.createdAt) }
        guard !pool.isEmpty else { return [] }
        var days: [String] = []
        var day = Recall.dayEnd(at: max(last, reviewed.max().flatMap(date(of:)) ?? last))
        while day <= now, !pool.contains(where: { Recall.isDue($0.state, since: $0.saved, at: day) }) {
            days.append(key(for: day))
            day = Recall.dayEnd(at: day)
        }
        return days
    }

    /// Lets go of the count of a day that had begun, and by the hour just picked has not (`DayEnd.pick`): its words count
    /// for the day before it, which goes on.
    static func forgetDaysAhead(in context: ModelContext, at now: Date = .now) {
        let today = key(for: now)
        let ahead = ((try? context.fetch(FetchDescriptor<ReviewDay>())) ?? []).filter { $0.day > today }
        guard !ahead.isEmpty else { return }
        ahead.forEach(context.delete)
        try? context.save()
    }

    /// Every day with review in it, or with nothing to review, by key: noted, or as the words' latest reviews tell.
    static func days(words: [Word], records: [ReviewDay], goal: Int = Recall.dailyGoal, at now: Date = .now) -> [String: Day] {
        let target = min(goal, max(words.count, 1))
        var days: [String: Day] = [:]
        for word in words {
            guard let state = word.recall, state.forgotten != true else { continue }
            days[key(for: state.reviewedAt), default: Day(remembered: 0, goal: target, noted: false)].remembered += 1
        }
        for record in records where !record.day.isEmpty {
            var day = days[record.day] ?? Day(remembered: 0, goal: target, noted: true)
            if record.remembered >= day.remembered || !day.noted {
                day.remembered = max(day.remembered, record.remembered)
                day.goal = record.goal
            }
            day.noted = true
            days[record.day] = day
        }
        for day in restDays(words: words, reviewed: records.map(\.day), at: now) where days[day] == nil {
            days[day] = Day(remembered: 0, goal: 0, noted: true)
        }
        return days
    }

    static func streak(in days: [String: Day], at now: Date = .now) -> Streak {
        let calendar = Calendar.current
        func step(_ date: Date, by days: Int) -> Date { calendar.date(byAdding: .day, value: days, to: date) ?? date }
        // Midday of today's review day.
        var date = Self.date(of: key(for: now)) ?? now
        if days[key(for: date)]?.met != true { date = step(date, by: -1) }
        var current = 0
        while days[key(for: date)]?.met == true {
            current += 1
            date = step(date, by: -1)
        }
        var best = current
        for (key, day) in days where day.met {
            guard let start = Self.date(of: key), days[Self.key(for: step(start, by: -1))]?.met != true else { continue }
            var run = 0
            var next = start
            while days[Self.key(for: next)]?.met == true {
                run += 1
                next = step(next, by: 1)
            }
            best = max(best, run)
        }
        return Streak(current: current, best: best)
    }
}
