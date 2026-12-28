import Foundation

/// How firmly each word is held, and what follows from it: FSRS-6, the Free Spaced Repetition Scheduler, the most accurate
/// open model of forgetting (Anki has it built in), with its published default parameters. Each word keeps how firmly it
/// is held (stability: the days until the chance of recalling it falls to 90%) and how hard it is (difficulty, 1–10);
/// with the days since it was last seen, they give the chance it is remembered now, and the day it is to be seen again.
/// From these the words of each day are chosen (`ReviewPlan`). The user never sees any of it (user, 2026-10-07:
/// "我们自己…单词什么时候出现是有科学的这个方法来计算的"). Checked on the day: remembered each time it is due, a word comes
/// back after 2, 11, 46, 163 days; twenty more reviews the same day leave it as firmly held as one; a 30-day word
/// forgotten drops to 2.3.
///
/// Days are review's own (`DayEnd`), counted whole, as they were where FSRS was fitted: a word seen last night is a day
/// old this morning. In days of 24 hours, as they were counted until 2026-12-24, a word seen at ten at night and again at
/// eight the next evening had been seen twice in a day, which counts for next to nothing: every evening's review a little
/// earlier than the last was lost.
enum Recall {
    struct State: Codable, Hashable {
        var stability: Double
        var difficulty: Double
        var reviewedAt: Date
        /// Not remembered the last time it came up, and not since: review owes it until it is. Nil in states kept
        /// before review knew (2026-10-10).
        var forgotten: Bool?
    }

    /// How many words the user means to remember each day (`DailyGoalSheet`), kept on the phone.
    static let goalKey = "dailyGoal"
    static let defaultGoal = 30
    static var dailyGoal: Int {
        let goal = UserDefaults.standard.integer(forKey: goalKey)
        return goal > 0 ? goal : defaultGoal
    }

    /// How a day of review stands: what its ring shows, in review and on the widgets. A word counts as remembered once,
    /// while its last answer today is that it was: the ring goes back as one is forgotten (user, 2026-10-10: "这个进度条
    /// 可增可退？全完成就多个 check？"), never by itself as the day goes on (2026-10-18: "有时候我再看下来的时候，它会返回").
    struct Today: Equatable {
        /// The words to remember each day; for a deck Ask AI handed over, every one of its own.
        var goal: Int
        /// The words answered today: remembered, and not.
        var remembered = 0
        var forgotten = 0
        /// The words not answered yet: the day's (`ReviewPlan.ready`), and the others.
        var ready = 0
        var others = 0

        var answered: Int { remembered + forgotten }

        /// How many words remembered close the ring: as many as the goal, or all there are to review when that is fewer
        /// (user, 2026-12-24: "别…背得太重复了": a wall of 35 words used to ask for 30 of them every day, due or not).
        /// None on a day with nothing to review, which is done from the start.
        var target: Int { min(goal, answered + ready) }

        /// Going on past the goal, the ring goes round again, as often as the goal is reached (user, 2026-12-24: "圆环转第二
        /// 圈…那转吧，转吧"): how often it has been, and how far the ring has come this time.
        var rounds: Int { remembered > target ? (remembered - 1) / goal : 0 }
        var progress: Double {
            guard remembered > target else { return target > 0 ? Double(remembered) / Double(target) : 1 }
            let before = rounds * goal
            return Double(remembered - before) / Double(min(goal, answered + ready + others - before))
        }

        /// How many words may still come up that haven't today: what is left of the round. None once all its words have, or
        /// as long as fewer are remembered than the rounds before it asked for (user, 2026-12-24: "我在最后有几个单词不会的
        /// 时候，他不应该给我出新单词，对不对？他应该是把今天这三十个全背会了为止").
        var fresh: Int {
            let first = answered < target
            guard first || remembered >= max(target, answered / goal * goal) else { return 0 }
            return min(first ? target : (answered / goal + 1) * goal, answered + ready + others) - answered
        }
    }

    /// How many of the words were remembered today.
    static func rememberedToday(_ states: [State?], at now: Date) -> Int {
        let start = dayStart(at: now)
        return states.count { state in state.map { $0.reviewedAt >= start && $0.forgotten != true } ?? false }
    }

    /// Whether confetti falls for the answer that took the day from `before` to `today`: as the ring closes, and each time
    /// it does again, for whoever makes up for a day missed to know that they have (user, 2026-12-24: "达成第二次的时候，我
    /// 希望的话同样给我撒一次花…前一天没背，他第二天…想补背的时候，他能知道"). Once for each, however often a word is
    /// forgotten and remembered again: how far it last fell for is kept.
    static func celebrates(from before: Today, to today: Today, at now: Date,
                           in defaults: UserDefaults = .standard) -> Bool {
        guard today.remembered > before.remembered else { return false }
        let day = dayStart(at: now).timeIntervalSinceReferenceDate
        let first = defaults.double(forKey: "celebratedDay") != day
        if today.remembered % today.goal == 0 {
            guard first || today.remembered > defaults.integer(forKey: "celebratedWords") else { return false }
        } else {
            // A day of fewer words than the goal: once all are remembered, and not for each one more.
            guard first, today.remembered == today.target, before.remembered < before.target else { return false }
        }
        defaults.set(day, forKey: "celebratedDay")
        defaults.set(today.remembered, forKey: "celebratedWords")
        return true
    }

    /// When review's day began, and when it ends: at an hour the user picks (`DayEnd`).
    static func dayStart(at now: Date) -> Date { DayEnd.shared.start(of: now) }
    static func dayEnd(at now: Date) -> Date { DayEnd.shared.end(of: now) }

    // MARK: FSRS-6

    /// Its defaults, w0…w20 (open-spaced-repetition, "The Algorithm").
    private static let w: [Double] = [0.212, 1.2931, 2.3065, 8.2956, 6.4133, 0.8334, 3.0194, 0.001, 1.8722, 0.1666,
                                      0.796, 1.4835, 0.0614, 0.2629, 1.6483, 0.6014, 1.8729, 0.5425, 0.0912, 0.0658,
                                      0.1542]
    private static let decay = -w[20]
    /// Makes the chance of recall exactly 90% after `stability` days.
    private static let factor = pow(0.9, 1 / decay) - 1

    /// The chance of recalling a word `days` after it was last seen.
    static func chance(days: Double, stability: Double) -> Double {
        pow(1 + factor * max(days, 0) / stability, decay)
    }

    /// The chance the word is remembered today, from its state as review keeps it, and when it was saved. A word never
    /// reviewed counts as seen once, and not known, when it was added (it was looked up because it wasn't).
    static func chance(of state: State?, since saved: Date, at now: Date) -> Double {
        chance(days: Double(DayEnd.shared.days(from: state?.reviewedAt ?? saved, to: now)),
               stability: state?.stability ?? w[0])
    }

    /// The days after its last review a word is due again: as its chance of recall falls to 90%, FSRS's usual, and never
    /// the same day.
    static func interval(of state: State) -> Int { max(1, Int(min(state.stability, 36_500).rounded())) }

    /// Whether a word is to be reviewed today: due, or not remembered the last time and not since, or never reviewed and
    /// added before today.
    static func isDue(_ state: State?, since saved: Date, at now: Date) -> Bool {
        guard let state else { return saved < dayStart(at: now) }
        return state.forgotten == true
            || DayEnd.shared.days(from: state.reviewedAt, to: now) >= interval(of: state)
    }

    /// The state after a review. Review asks only whether the word was remembered: FSRS's Good (3) or Again (1).
    static func reviewed(_ state: State?, remembered: Bool, at now: Date) -> State {
        guard var state else {
            return State(stability: w[remembered ? 2 : 0], difficulty: clamped(initialDifficulty(remembered ? 3 : 1)),
                         reviewedAt: now, forgotten: !remembered)
        }
        let days = DayEnd.shared.days(from: state.reviewedAt, to: now)
        // Forgotten earlier today, it is practice: its forgetting was counted then, and remembering it only pays it off.
        if days > 0 || state.forgotten != true {
            (state.stability, state.difficulty) = memory(state, after: days, remembered: remembered)
            state.reviewedAt = now
        }
        state.forgotten = !remembered
        return state
    }

    /// How firmly a word is held, and how hard it is, once reviewed again after so many days.
    private static func memory(_ state: State, after days: Int, remembered: Bool) -> (stability: Double, difficulty: Double) {
        let g: Double = remembered ? 3 : 1
        let s = state.stability, d = state.difficulty
        var stability: Double
        if days < 1 {
            // Again the same day: remembering it then adds next to nothing, and less the firmer it is held.
            var increase = exp(w[17] * (g - 3 + w[18])) * pow(s, -w[19])
            if remembered { increase = max(increase, 1) }
            stability = s * increase
        } else {
            let r = chance(days: Double(days), stability: s)
            if remembered {
                stability = s * (1 + exp(w[8]) * (11 - d) * pow(s, -w[9]) * (exp((1 - r) * w[10]) - 1))
            } else {
                let longTerm = w[11] * pow(d, -w[12]) * (pow(s + 1, w[13]) - 1) * exp((1 - r) * w[14])
                stability = min(longTerm, s / exp(w[17] * w[18]))
            }
        }
        // Harder for each word forgotten, with a pull towards the easiest a word starts as.
        let damped = d - w[6] * (g - 3) * (10 - d) / 9
        return (max(stability, 0.001), clamped(w[7] * initialDifficulty(4) + (1 - w[7]) * damped))
    }

    private static func initialDifficulty(_ g: Double) -> Double { w[4] - exp(w[5] * (g - 1)) + 1 }
    private static func clamped(_ difficulty: Double) -> Double { min(max(difficulty, 1), 10) }
}
