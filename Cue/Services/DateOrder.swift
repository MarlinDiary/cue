import Foundation

/// Whether a date is at or after another, or at or before it, from the `<` Foundation has always had. Foundation's own
/// `>=` and `<=`, new in iOS 27.2, are missing from the 27.2 beta on the user's iPhone Air (24B5084k), which says it is
/// 27.2 all the same: the app called them there, the call went nowhere, and the app closed whenever it compared two
/// dates, the day's progress as it went into the background and a card's words as they came in (crash reports from
/// 2026-11-20 on; user, 2026-11-24: "ios上面的怎么用了闪退"…"我不想暂时不想升级，所以…帮我…修改软件吧"). Declared
/// here, these are the ones the app's own code calls.
extension Date {
    static func >= (lhs: Date, rhs: Date) -> Bool { !(lhs < rhs) }
    static func <= (lhs: Date, rhs: Date) -> Bool { !(rhs < lhs) }
}
