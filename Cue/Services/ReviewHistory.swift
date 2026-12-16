import Foundation
import SwiftData

/// The days the user has reviewed, for review's streak and its calendar (`StreakSheet`; user, 2026-12-16: "加一个
/// Streak 的这个图标…点到那个图标上之后的话，有一个日历的弹窗…有助于激励我们每天背单词"). A day counts towards the
/// streak once its goal was met: as many words remembered that day as the daily goal asked, the day's ring closed.
///
/// Days are noted as review goes (`ReviewDay`, from 2026-12-16 on). Before that only each word's latest review is known,
/// which stands in: a day then counts the words last reviewed on it, fewer than it had if some came up again later, never
/// more.
enum ReviewHistory {
    struct Day: Hashable {
        var remembered: Int
        var goal: Int
        /// Noted at the time, rather than worked out from the words' latest reviews.
        var noted: Bool

        var met: Bool { goal > 0 && remembered >= goal }
        var fraction: Double { goal > 0 ? min(Double(remembered) / Double(goal), 1) : 0 }
    }

    /// The days in a row with their goals met, up to today (or yesterday, while today's isn't met yet: a streak runs on
    /// until a whole day goes by), and the most there have been.
    struct Streak: Equatable {
        var current: Int
        var best: Int
    }

    /// The key of the review day a moment falls in: that day's date as `yyyy-MM-dd`, the day beginning at 4 in the
    /// morning as review's does (`Recall.dayStart`).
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

    /// Notes today's count, from every word's latest review, as today's record: called as review writes its answers.
    static func noteToday(in context: ModelContext, goal: Int = Recall.dailyGoal, at now: Date = .now) {
        let words = (try? context.fetch(FetchDescriptor<Word>())) ?? []
        let start = Recall.dayStart(at: now)
        let remembered = words.count { word in
            word.recall.map { $0.reviewedAt >= start && $0.forgotten != true } ?? false
        }
        // As the ring counts it: of every word, when there are fewer than the goal.
        let target = min(goal, words.count)
        let key = key(for: now)
        let records = (try? context.fetch(FetchDescriptor<ReviewDay>(predicate: #Predicate { $0.day == key }))) ?? []
        if let record = records.max(by: { $0.remembered < $1.remembered }) {
            guard record.remembered != remembered || record.goal != target else { return }
            record.remembered = remembered
            record.goal = target
            record.updatedAt = now
        } else if remembered > 0 {
            context.insert(ReviewDay(day: key, remembered: remembered, goal: target, at: now))
        }
    }

    /// Every day with review in it, by key: noted, or as the words' latest reviews tell.
    static func days(words: [Word], records: [ReviewDay], goal: Int = Recall.dailyGoal) -> [String: Day] {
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
                if record.goal > 0 { day.goal = record.goal }
            }
            day.noted = true
            days[record.day] = day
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
