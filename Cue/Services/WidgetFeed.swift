import SwiftData
import UIKit
import WidgetKit

/// Writes out what the widgets show (`WidgetSnapshot`) as the app leaves the screen, which is when the widgets are seen:
/// the words of the day's review in turn, those not remembered today first, then as they come up; today's review, as
/// review's ring has it, and from each of the next days' starts; and the words' pictures, made small.
enum WidgetFeed {
    /// How many words the widgets show in turn, an hour each: a day's.
    private static let count = 24
    /// A picture's longer side, in pixels: the medium widget shows it 128 pt wide, three pixels to a point.
    private static let pictureSide: CGFloat = 384

    static func update(in context: ModelContext) {
        let all = (try? context.fetch(FetchDescriptor<Word>())) ?? []
        let pool = all.filter { $0.entry != nil && !$0.hiddenFromReview && !$0.awaitsHeadword }
        let now = Date.now
        let states = ReviewPlan.states(of: pool)
        let plan = ReviewPlan(of: pool, states: states, at: now)
        let byID = Dictionary(pool.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let owed = plan.words.filter { states[$0]?.forgotten == true }
        var taken = Set<UUID>()
        let shown = (owed + plan.ready + plan.others + plan.words).filter { taken.insert($0).inserted }
            .prefix(count).compactMap { byID[$0] }
        // A picture's file is named by its word and its size, so a word drawn again gets a new one.
        let named = shown.map { word in (word, word.imageData.map { "\(word.id.uuidString)-\($0.count).png" }) }
        let words = named.map { word, picture in
            WidgetWord(id: word.id, word: word.text, summary: word.entry?.summary ?? "", picture: picture,
                       example: word.entry?.parts.first?.senses.first?.example)
        }
        let today = ReviewPlan.today(of: ReviewQueue.pool(of: all, at: now), at: now)
        var review = [WidgetSnapshot.Stage(from: now, progress: today.progress, rounds: today.rounds)]
        var day = now
        for _ in 0..<7 {
            day = Recall.dayEnd(at: day)
            // Nothing reviewed on it yet: its ring empty, or closed from the start with nothing to review.
            let asks = pool.contains { Recall.isDue(states[$0.id], since: $0.createdAt, at: day) }
            review.append(.init(from: day, progress: asks ? 0 : 1, rounds: 0))
        }
        let snapshot = WidgetSnapshot(words: words, review: review)
        let kept = WidgetSnapshot.keptPictures()
        let wanted = Set(named.compactMap(\.1))
        let new = named.compactMap { word, picture -> (String, Data)? in
            guard let picture, !kept.contains(picture), let data = word.imageData else { return nil }
            return (picture, data)
        }
        let stale = kept.subtracting(wanted)
        let side = pictureSide
        // Made small off the main thread, the app kept running for it after it has left the screen.
        let keepAlive = KeepAlive("Updating the widgets")
        Task {
            await Task.detached(priority: .utility) {
                // First, as it makes the folder the pictures go in.
                try? snapshot.write()
                for (name, data) in new {
                    guard let image = UIImage(data: data), let url = WidgetSnapshot.picture(named: name) else { continue }
                    let scale = min(side / image.size.width, side / image.size.height, 1)
                    let size = CGSize(width: (image.size.width * scale).rounded(), height: (image.size.height * scale).rounded())
                    try? image.preparingThumbnail(of: size)?.pngData()?.write(to: url, options: .atomic)
                }
                for name in stale {
                    if let url = WidgetSnapshot.picture(named: name) { try? FileManager.default.removeItem(at: url) }
                }
            }.value
            WidgetCenter.shared.reloadAllTimelines()
            keepAlive.end()
        }
    }
}
