import SwiftUI
import WidgetKit

/// Cue's widgets: a word from the wall, and today's review (user, 2026-10-18: "小组件要不要做一下"). They show what the
/// app writes out for them as it leaves the screen (`WidgetSnapshot`), and a tap opens the word's page, or review.
@main
struct CueWidgets: WidgetBundle {
    var body: some Widget {
        WordWidget()
        ReviewWidget()
    }
}

// MARK: - A word

/// One word of the wall at a time, a new one every hour, as review deals them (`WidgetFeed`).
struct WordWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "word", provider: WordTimeline()) { entry in
            WordWidgetEntry(entry: entry)
        }
        .configurationDisplayName("Word")
        .description("A word from your wall that’s up for review, a new one every hour.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct WordShown: TimelineEntry {
    let date: Date
    /// None before the app has written out any words.
    let word: WidgetWord?
}

struct WordTimeline: TimelineProvider {
    /// A word for the widget gallery before there is one of the user's.
    private static let sample = WidgetWord(id: UUID(), word: "serendipity", summary: "n. 机缘巧合", picture: nil)

    func placeholder(in context: Context) -> WordShown {
        WordShown(date: .now, word: Self.sample)
    }

    func getSnapshot(in context: Context, completion: @escaping (WordShown) -> Void) {
        completion(WordShown(date: .now, word: WidgetSnapshot.read()?.words.first ?? Self.sample))
    }

    /// The day's words, one at each hour from this one on; asked for again a day on, or whenever the app has written
    /// them out afresh.
    func getTimeline(in context: Context, completion: @escaping (Timeline<WordShown>) -> Void) {
        let words = WidgetSnapshot.read()?.words ?? []
        guard !words.isEmpty else {
            return completion(Timeline(entries: [WordShown(date: .now, word: nil)], policy: .never))
        }
        let hour = Calendar.current.dateInterval(of: .hour, for: .now)?.start ?? .now
        let entries = (0..<24).map { index in
            WordShown(date: index == 0 ? .now : hour.addingTimeInterval(Double(index) * 3600),
                      word: words[index % words.count])
        }
        completion(Timeline(entries: entries, policy: .atEnd))
    }
}

struct WordWidgetEntry: View {
    let entry: WordShown
    @Environment(\.widgetFamily) private var family

    var body: some View {
        Group {
            if let word = entry.word {
                WordWidgetView(word: word, picture: picture(of: word), family: family)
                    .widgetURL(URL(string: "cue://word/\(word.id.uuidString)"))
            } else {
                Text("The words you add show up here.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .containerBackground(for: .widget) { Color(.systemBackground) }
    }

    private func picture(of word: WidgetWord) -> UIImage? {
        word.picture.flatMap(WidgetSnapshot.picture(named:)).flatMap { UIImage(contentsOfFile: $0.path) }
    }
}

// MARK: - Today's review

/// Today's review, as review's ring has it: on the Home Screen, and on the Lock Screen.
struct ReviewWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "review", provider: ReviewTimeline()) { entry in
            ReviewWidgetEntry(entry: entry)
        }
        .configurationDisplayName("Today’s Review")
        .description("How today’s review is going, with a check once it’s done.")
        .supportedFamilies([.systemSmall, .accessoryCircular])
    }
}

struct ReviewShown: TimelineEntry {
    let date: Date
    let progress: Double
    /// How often the ring has closed today before the round it is on.
    var rounds = 0
}

struct ReviewTimeline: TimelineProvider {
    func placeholder(in context: Context) -> ReviewShown {
        ReviewShown(date: .now, progress: 0.6)
    }

    func getSnapshot(in context: Context, completion: @escaping (ReviewShown) -> Void) {
        let stage = WidgetSnapshot.read()?.stage(at: .now)
        completion(ReviewShown(date: .now, progress: stage?.progress ?? 0.6, rounds: stage?.rounds ?? 0))
    }

    /// Today's as it stands, then each next day's from its start; asked for again whenever the app has written it out
    /// afresh.
    func getTimeline(in context: Context, completion: @escaping (Timeline<ReviewShown>) -> Void) {
        let now = Date.now
        guard let snapshot = WidgetSnapshot.read() else {
            return completion(Timeline(entries: [ReviewShown(date: now, progress: 0)], policy: .never))
        }
        func shown(_ stage: WidgetSnapshot.Stage, at date: Date) -> ReviewShown {
            ReviewShown(date: date, progress: stage.progress, rounds: stage.rounds ?? 0)
        }
        let later = snapshot.review.filter { $0.from > now }.map { shown($0, at: $0.from) }
        completion(Timeline(entries: [shown(snapshot.stage(at: now), at: now)] + later, policy: .never))
    }
}

struct ReviewWidgetEntry: View {
    let entry: ReviewShown
    @Environment(\.widgetFamily) private var family

    var body: some View {
        Group {
            if family == .accessoryCircular {
                ReviewGauge(progress: entry.progress, rounds: entry.rounds)
                    .containerBackground(for: .widget) { Color.clear }
            } else {
                ReviewWidgetView(progress: entry.progress, rounds: entry.rounds)
                    .containerBackground(for: .widget) { Color(.systemBackground) }
            }
        }
        .widgetURL(URL(string: "cue://review"))
    }
}
