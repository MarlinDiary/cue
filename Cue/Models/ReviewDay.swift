import Foundation
import SwiftData

/// A day of review as it was noted at the time (`ReviewHistory`): how many words were remembered that day, and the goal
/// then. Each word keeps only its latest review, so without these a day's count fades as its words come up again on later
/// days. Kept in iCloud with the words, for every device's calendar. Two devices can each note the same day before they
/// have heard from each other; the larger count is the day's.
@Model
final class ReviewDay {
    /// The day, as `yyyy-MM-dd` of the day review counts it for (review's day begins at 4 in the morning).
    var day: String = ""
    var remembered: Int = 0
    var goal: Int = 0
    var updatedAt: Date = Date.distantPast

    init(day: String, remembered: Int, goal: Int, at now: Date = .now) {
        self.day = day
        self.remembered = remembered
        self.goal = goal
        updatedAt = now
    }
}
