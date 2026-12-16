import SwiftData
import SwiftUI

/// Review's streak, a flame and the days in a row, at the top of review; tapped, it opens the calendar (`StreakSheet`;
/// user, 2026-12-16: "是不是加一个 Streak 的这个图标，然后点到那个图标上之后的话，有一个日历的弹窗"). The flame takes colour
/// only while a streak is running.
struct StreakLabel: View {
    var streak: Int
    /// With its days beside it, where the bar along the top has room for a word: as a symbol alone the system showed only
    /// the flame there. Down the side of the screen (iPhone Duo) the column takes symbols only, so there it is the flame.
    var showsDays = true

    var body: some View {
        Group {
            if showsDays, streak > 0 {
                HStack(spacing: 4) {
                    flame
                    Text(streak, format: .number)
                        .font(.body.weight(.semibold))
                        .monospacedDigit()
                        .contentTransition(.numericText(value: Double(streak)))
                }
                .padding(.horizontal, 4)
            } else {
                Label { Text("Streak") } icon: { flame }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Streak, \(streak) days")
    }

    private var flame: some View {
        Image(systemName: streak > 0 ? "flame.fill" : "flame")
            .foregroundStyle(streak > 0 ? AnyShapeStyle(.orange) : AnyShapeStyle(.primary))
    }
}

/// The flame and the days in a row, over the month's calendar (`MonthCalendar`), and nothing else: no title, no words,
/// no ✕ (it goes as sheets do, swiped down), the system's glass as the daily goal's sheet has, and only as tall as what
/// it shows (user, 2026-12-16, of a first try with a title, lines of text, a note and a sheet the height of the screen:
/// "字不可以多吧？…好丑"; then of a fitted, opaque one with a ✕: "为什么没有做到像我们调整 Daily Goal 那样的那种透明程度？
/// 为什么非得弄这么高？…它不要有个叉叉呀…下滑关闭就行了吧").
struct StreakSheet: View {
    @Query private var words: [Word]
    @Query private var records: [ReviewDay]
    @AppStorage(Recall.goalKey) private var goal = Recall.defaultGoal
    /// The first of the month shown.
    @State private var month = StreakSheet.firstOfMonth(.now)
    /// How tall what it shows is: the sheet is that tall.
    @State private var height: CGFloat = 420

    var body: some View {
        let days = shownDays
        let streak = ReviewHistory.streak(in: days)
        VStack(spacing: 22) {
            header(streak)
            MonthCalendar(month: $month, days: days, earliest: days.keys.min())
        }
        .padding(.top, 30)
        .padding(.bottom, 16)
        .padding(.horizontal, 18)
        .frame(maxWidth: 440)
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        #if os(macOS)
        .frame(width: 420)
        .fixedSize(horizontal: false, vertical: true)
        #endif
        .presentationDetents([.height(height)])
        .animation(.smooth(duration: 0.3), value: height)
    }

    /// The days review was done in, by key; with `-streakDays <n>` (DEBUG), that many more met, ending yesterday, shown
    /// only, as review's label shows them.
    private var shownDays: [String: ReviewHistory.Day] {
        var days = ReviewHistory.days(words: words, records: records, goal: goal)
        #if DEBUG
        let fake = UserDefaults.standard.integer(forKey: "streakDays")
        if fake > 0 {
            for back in 1...fake {
                let date = Calendar.current.date(byAdding: .day, value: -back, to: .now) ?? .now
                days[ReviewHistory.key(for: date)] = .init(remembered: goal, goal: goal, noted: true)
            }
        }
        #endif
        return days
    }

    /// The flame and the days in a row, the flame as tall as the figures and centred on them: drawn at the number's own
    /// size it stood half as tall again, and set on the number's baseline it sat low beside it ("火焰和这个数字的话，总感觉
    /// 高度都不太一样").
    private func header(_ streak: ReviewHistory.Streak) -> some View {
        HStack(alignment: .center, spacing: 8) {
            Image(systemName: streak.current > 0 ? "flame.fill" : "flame")
                .font(.system(size: Self.numberSize * 0.66, weight: .bold))
                .foregroundStyle(streak.current > 0 ? AnyShapeStyle(.orange) : AnyShapeStyle(.tertiary))
            Text(streak.current, format: .number)
                .font(.system(size: Self.numberSize, weight: .bold, design: .rounded))
                .monospacedDigit()
                .contentTransition(.numericText(value: Double(streak.current)))
                // Centred on its figures, which stand from the baseline to the cap height, not on its line.
                .alignmentGuide(VerticalAlignment.center) { $0[.firstTextBaseline] - Self.numberSize * 0.705 / 2 }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(streak.current) days in a row, best \(streak.best)")
    }

    private static let numberSize: CGFloat = 46

    static func firstOfMonth(_ date: Date) -> Date {
        let calendar = Calendar.current
        let start = Recall.dayStart(at: date)
        return calendar.date(from: calendar.dateComponents([.year, .month], from: start)) ?? start
    }
}

/// A month's days in weeks, with one kind of mark: the days the goal was met filled soft green, days met one after
/// another run together into one band, so a streak is seen as one; every other day is its number alone. Rings round
/// every day, in a first try, read as odd ("这个圆圈…是不是最漂亮的…会不会有更漂亮的画法"); then a dot under days short
/// of their goal and today's progress round today, beside the bands, made three kinds of mark (user, 2026-12-16: "它有
/// 几种啊？有三种…indicator"). Today's progress is review's own ring. The month before and after a tap away.
private struct MonthCalendar: View {
    @Binding var month: Date
    var days: [String: ReviewHistory.Day]
    /// The earliest day with any review: no going back past its month.
    var earliest: String?

    private var calendar: Calendar { .current }

    /// A day's place: as tall as wide enough for a band to pass through it.
    static let rowHeight: CGFloat = 34
    static let mark: CGFloat = 32

    var body: some View {
        let todayKey = ReviewHistory.key(for: .now)
        let weeks = weeks()
        VStack(spacing: 10) {
            HStack {
                Button("Previous Month", systemImage: "chevron.backward") { move(by: -1) }
                    .disabled(!canGoBack)
                Spacer()
                Text(month, format: .dateTime.month(.wide))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Next Month", systemImage: "chevron.forward") { move(by: 1) }
                    .disabled(!canGoForward)
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .font(.subheadline.weight(.semibold))
            .tint(.secondary)
            .padding(.horizontal, 6)

            HStack(spacing: 0) {
                ForEach(Array(weekdaySymbols.enumerated()), id: \.offset) { _, symbol in
                    Text(symbol)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .frame(maxWidth: .infinity)
                }
            }

            VStack(spacing: 6) {
                ForEach(Array(weeks.enumerated()), id: \.offset) { _, week in
                    let marks = week.map { date in date.flatMap { days[ReviewHistory.key(for: $0)] } }
                    HStack(spacing: 0) {
                        ForEach(Array(week.enumerated()), id: \.offset) { _, date in
                            if let date {
                                let key = ReviewHistory.key(for: date)
                                DayMark(number: calendar.component(.day, from: date), day: days[key],
                                        isToday: key == todayKey, isFuture: key > todayKey)
                            } else {
                                Color.clear.frame(maxWidth: .infinity)
                            }
                        }
                    }
                    .frame(height: Self.rowHeight)
                    // The days met, one band for each run of them in the week, under their numbers.
                    .background { Bands(met: marks.map { $0?.met == true }, height: Self.mark) }
                }
            }
        }
        .animation(.smooth(duration: 0.3), value: month)
    }

    /// The week's days in the order this calendar starts its weeks, as their shortest names.
    private var weekdaySymbols: [String] {
        let symbols = calendar.veryShortStandaloneWeekdaySymbols
        let first = calendar.firstWeekday - 1
        return Array(symbols[first...] + symbols[..<first])
    }

    /// The month's days at midday in weeks, with empty places before the first day and after the last.
    private func weeks() -> [[Date?]] {
        guard let range = calendar.range(of: .day, in: .month, for: month) else { return [] }
        let firstWeekday = calendar.component(.weekday, from: month)
        let leading = (firstWeekday - calendar.firstWeekday + 7) % 7
        let days: [Date?] = range.compactMap { day in
            calendar.date(byAdding: DateComponents(day: day - 1, hour: 12), to: month)
        }
        var cells = Array(repeating: nil, count: leading) + days
        cells += Array(repeating: nil, count: (7 - cells.count % 7) % 7)
        return stride(from: 0, to: cells.count, by: 7).map { Array(cells[$0..<$0 + 7]) }
    }

    private var canGoBack: Bool {
        guard let earliest, let date = ReviewHistory.date(of: earliest) else { return false }
        return StreakSheet.firstOfMonth(date) < month
    }

    private var canGoForward: Bool { month < StreakSheet.firstOfMonth(.now) }

    private func move(by months: Int) {
        month = calendar.date(byAdding: .month, value: months, to: month) ?? month
    }
}

/// The bands under a week's days met: one rounded band from the first of each run to its last, a circle for a day met
/// alone, drawn as one shape each so nothing overlaps or seams.
private struct Bands: View {
    var met: [Bool]
    var height: CGFloat

    var body: some View {
        Canvas { context, size in
            let cell = size.width / CGFloat(max(met.count, 1))
            var index = 0
            while index < met.count {
                guard met[index] else { index += 1; continue }
                var end = index
                while end + 1 < met.count, met[end + 1] { end += 1 }
                let rect = CGRect(x: (CGFloat(index) + 0.5) * cell - height / 2, y: (size.height - height) / 2,
                                  width: CGFloat(end - index) * cell + height, height: height)
                context.fill(Path(roundedRect: rect, cornerRadius: height / 2), with: .color(.green.opacity(0.2)))
                index = end + 1
            }
        }
    }
}

/// A day's number: green on a day met (its band drawn by `Bands`), in bold today, faint on a day to come.
private struct DayMark: View {
    var number: Int
    var day: ReviewHistory.Day?
    var isToday: Bool
    var isFuture: Bool

    var body: some View {
        let met = day?.met == true
        Text(number, format: .number)
            .font(.system(size: 15, weight: met || isToday ? .semibold : .regular, design: .rounded))
            .foregroundStyle(met ? AnyShapeStyle(Color.green) : isFuture ? AnyShapeStyle(.quaternary)
                             : isToday ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibility)
    }

    private var accessibility: String {
        guard let day else { return "\(number)" }
        return day.met ? "\(number), goal met" : "\(number), \(day.remembered) of \(day.goal) words"
    }
}
