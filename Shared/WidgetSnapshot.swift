import Foundation

/// What the widgets show, written out by the app into the container it shares with them, and read by them: they never
/// open the word store itself, which stays the app's, with its syncing. The words to show in turn, one an hour, with
/// their pictures as small files beside it, and today's review as it stands and as it will stand from each next day's
/// start, so the ring turns over as the day ends without the app.
nonisolated struct WidgetSnapshot: Codable {
    /// The words in the order to show them, as review deals them.
    var words: [WidgetWord]
    /// Today's review from each moment on: as it stands now, then from each of the next days' starts, as it will stand if
    /// nothing more is reviewed.
    var review: [Stage]

    struct Stage: Codable {
        var from: Date
        var progress: Double
        /// How often the ring has closed before the round it is on. Nil in what a Cue from before 2026-12-24 wrote.
        var rounds: Int?
    }

    /// The container the app and its widgets share.
    static let group = "group.com.chenye.cue"

    private static var folder: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)?
            .appending(path: "Widgets", directoryHint: .isDirectory)
    }

    private static var file: URL? { folder?.appending(path: "snapshot.json") }

    /// Where a picture kept for the widgets is, by its file's name (`WidgetWord.picture`).
    static func picture(named name: String) -> URL? {
        folder?.appending(path: name)
    }

    static func read() -> WidgetSnapshot? {
        guard let file, let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(WidgetSnapshot.self, from: data)
    }

    func write() throws {
        guard let folder = Self.folder, let file = Self.file else { return }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(self).write(to: file, options: .atomic)
    }

    /// Today's review at `date`: the last stage begun by then.
    func stage(at date: Date) -> Stage {
        // Not `<=`, which the widgets, unlike the app, would call where it is missing (`DateOrder`).
        review.last { !(date < $0.from) } ?? review.first ?? Stage(from: date, progress: 0)
    }

    /// The names of the pictures kept for the widgets.
    static func keptPictures() -> Set<String> {
        guard let folder, let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return [] }
        return Set(names.filter { $0.hasSuffix(".png") })
    }
}
