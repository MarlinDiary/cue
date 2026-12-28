import Foundation

/// When a day of review ends: on the hour, from midnight to 6 in the morning, as picked in Settings (`DayEndPicker`;
/// user, 2026-12-22: "一天结束的时间能不能不一定是二十四点，它可以是什么凌晨一点啊，可以凌晨两点啊，这东西是可以调的才对");
/// until one is, at 4, as Anki's does, so a review late at night counts for the day it belongs to.
///
/// An hour counts from when it is picked: the days before stay as they were counted, or a late night's words would count
/// for two days, or for none. So each hour is kept with the moment it counts from, alike on all the user's devices, as
/// the days themselves are (`ReviewDay`), through iCloud's key-value store.
@Observable
final class DayEnd {
    static let shared = DayEnd(kept: .standard)

    static let hours = 0...6
    private static let usual = 4

    private struct Rule: Equatable {
        var since: Date
        var hour: Int
    }

    private var rules = [Rule(since: Date(timeIntervalSinceReferenceDate: 0), hour: usual)]
    /// When today began. It changes as the day ends, for the ring and the streak to start over while they show.
    private(set) var today = Date.distantPast

    @ObservationIgnored private let kept: UserDefaults?
    @ObservationIgnored private var turning: Task<Void, Never>?
    private static let key = "dayEnds"

    /// `kept`: where this device keeps the hours; without it (in a test) they are kept nowhere.
    init(kept: UserDefaults? = nil) {
        self.kept = kept
        if let rules = Self.rules(in: kept?.array(forKey: Self.key)) { self.rules = rules }
    }

    /// Follows the hour picked on the user's other devices, and the day as it ends.
    func start() {
        NotificationCenter.default.addObserver(forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.takeUp() }
        }
        NSUbiquitousKeyValueStore.default.synchronize()
        takeUp()
        turn()
    }

    /// The hour days end at.
    var hour: Int { rules.last?.hour ?? Self.usual }

    /// Has days end at `hour` from now on. Once the day has ended by the hour before, a later one has it go on after all,
    /// with what was reviewed since.
    func pick(_ hour: Int, at now: Date = .now) {
        guard hour != self.hour else { return }
        let calendar = Calendar.current
        let day = start(of: now)
        let goesOn = calendar.startOfDay(for: Self.start(of: now, endingAt: hour)) < calendar.startOfDay(for: day)
        let since = goesOn ? day : now
        rules.removeAll { $0.since >= since }
        if self.hour != hour { rules.append(Rule(since: since, hour: hour)) }
        guard let kept else { return }
        let list = rules.map { ["since": $0.since, "hour": $0.hour] as [String: Any] }
        kept.set(list, forKey: Self.key)
        NSUbiquitousKeyValueStore.default.set(list, forKey: Self.key)
        turn()
    }

    /// When the day `date` falls in began.
    func start(of date: Date) -> Date {
        var index = rules.lastIndex { $0.since <= date } ?? 0
        var start = Self.start(of: date, endingAt: rules[index].hour)
        // It had begun before its hour was picked: then by the hour before that one, or, if that one's day was still going
        // on, with the picking.
        while index > 0, start <= rules[index].since {
            let since = rules[index].since
            index -= 1
            let before = Self.start(of: since.addingTimeInterval(-1), endingAt: rules[index].hour)
            guard Calendar.current.isDate(before, inSameDayAs: start) else { return since }
            start = before
        }
        return start
    }

    /// When the day `date` falls in ends, and the next begins.
    func end(of date: Date) -> Date {
        let calendar = Calendar.current
        var day = calendar.dateComponents([.year, .month, .day], from: start(of: date))
        day.day = (day.day ?? 0) + 1
        day.hour = (rules.last { $0.since <= date } ?? rules[0]).hour
        return calendar.date(from: day) ?? date.addingTimeInterval(86_400)
    }

    /// How many days on from the one `date` falls in the one `later` falls in is: none if they are the same, one for the
    /// next, however few hours have passed.
    func days(from date: Date, to later: Date) -> Int {
        let calendar = Calendar.current
        return calendar.dateComponents([.day], from: calendar.startOfDay(for: start(of: date)),
                                       to: calendar.startOfDay(for: start(of: later))).day ?? 0
    }

    /// When the day `count` days on from the one `date` falls in begins.
    func start(_ count: Int, daysAfter date: Date) -> Date {
        let calendar = Calendar.current
        var day = calendar.dateComponents([.year, .month, .day], from: start(of: date))
        day.day = (day.day ?? 0) + count
        day.hour = hour
        return calendar.date(from: day) ?? date.addingTimeInterval(Double(count) * 86_400)
    }

    private static func start(of date: Date, endingAt hour: Int) -> Date {
        let calendar = Calendar.current
        var day = calendar.dateComponents([.year, .month, .day], from: date)
        day.hour = hour
        if let start = calendar.date(from: day), start <= date { return start }
        day.day = (day.day ?? 0) - 1
        return calendar.date(from: day) ?? date
    }

    /// Takes up what iCloud has: the hour picked last, on whichever device.
    private func takeUp() {
        let list = NSUbiquitousKeyValueStore.default.array(forKey: Self.key)
        guard let rules = Self.rules(in: list), rules != self.rules else { return }
        self.rules = rules
        kept?.set(list, forKey: Self.key)
        turn()
    }

    private func turn() {
        let now = Date.now
        let start = start(of: now)
        if today != start { today = start }
        let rest = end(of: now).timeIntervalSince(now)
        turning?.cancel()
        turning = Task { [weak self] in
            // Left to itself, a long sleep may run a minute over.
            try? await Task.sleep(for: .seconds(rest), tolerance: .seconds(1))
            if !Task.isCancelled { self?.turn() }
        }
    }

    private static func rules(in list: [Any]?) -> [Rule]? {
        let rules = (list ?? []).compactMap { item -> Rule? in
            guard let item = item as? [String: Any], let since = item["since"] as? Date,
                  let hour = item["hour"] as? Int, hours.contains(hour) else { return nil }
            return Rule(since: since, hour: hour)
        }
        return rules.isEmpty ? nil : rules
    }
}
