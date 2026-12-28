#if DEBUG && os(iOS)
import Foundation

/// The common words most easily said wrong, to say aloud one after another, in spare moments, and so find out which of
/// them one does say wrong (user, 2026-12-27). Its words, pictures and voices are no part of the app, but copied by cable
/// into a folder of its own, and only a DEBUG build with that folder there has it (`ReviewView`'s menu). It has nothing to
/// do with the wall, nor with review: no ring, no streak, nothing in iCloud.
///
/// The words keep one order, the likeliest slips first. Those said wrong are marked, and only the user takes a mark off
/// ("点击一下就可以把…我们不会的标注给去掉"). Marked, a word used to come back by itself among those that followed, and
/// whichever were left so began every opening ("我不能每次打开都是第一页吧"): they are gone through on their own now (`SayRun`).
nonisolated struct SayDeck {
    struct Card: Decodable {
        var word, ipa, chinese, trap, example, exampleChinese: String
        /// The others that hide the same trap, nearest first: who says "private" as it is written likely says "climate" so
        /// too.
        var family: [String]

        struct Sense: Hashable { var part, chinese: String }

        /// What it means, by its parts of speech: "n. 展品  v. 展示" has two.
        var senses: [Sense] {
            chinese.components(separatedBy: "  ").map { sense in
                let halves = sense.split(separator: " ", maxSplits: 1).map(String.init)
                return halves.count == 2 ? Sense(part: halves[0], chinese: halves[1]) : Sense(part: "", chinese: sense)
            }
        }

        /// What it means without its parts of speech, once if it is the same as each ("n. 怀疑  v. 怀疑").
        var meaning: String {
            senses.map(\.chinese).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }.joined(separator: "；")
        }
    }

    /// What has become of a word: how often it was marked, whether it still is, and when it was last read or marked.
    struct Heard: Codable, Equatable {
        enum Standing: String, Codable {
            /// `once`: said right after it had been said wrong, as it was kept until 2026-12-27. Not marked any more.
            case missed, once, right
        }
        var misses = 0
        var standing = Standing.right
        var last = Date.distantPast
    }

    static let folder = URL.applicationSupportDirectory.appending(path: "Say", directoryHint: .isDirectory)
    static let isHere = FileManager.default.fileExists(atPath: folder.appending(path: "cards.json").path)
    static func picture(of word: String) -> URL { folder.appending(path: "pictures/\(word.lowercased()).webp") }
    static func voice(of word: String) -> URL { folder.appending(path: "voices/\(word.lowercased()).mp3") }

    let cards: [String: Card]
    /// The words, as they were given.
    let words: [String]
    private(set) var heard: [String: Heard]
    /// When the words were begun from the first: what was read before then is to be read again.
    var begun: Date

    init(cards: [Card], heard: [String: Heard] = [:], begun: Date = .distantPast) {
        self.cards = Dictionary(cards.map { ($0.word, $0) }, uniquingKeysWith: { first, _ in first })
        words = cards.map(\.word)
        self.heard = heard
        self.begun = begun
    }

    /// The deck as it was left.
    init(begun: Date) {
        let cards = (try? JSONDecoder().decode([Card].self, from: Data(contentsOf: Self.folder.appending(path: "cards.json")))) ?? []
        let heard = (try? JSONDecoder().decode([String: Heard].self, from: Data(contentsOf: Self.record))) ?? [:]
        self.init(cards: cards, heard: heard, begun: begun)
    }

    /// The card of one of the words.
    func card(of word: String) -> Card { cards[word]! }

    func isRead(_ word: String) -> Bool { heard[word].map { $0.last >= begun } ?? false }
    func isMissed(_ word: String) -> Bool { heard[word]?.standing == .missed }

    /// The marked words, the latest first.
    var missed: [String] {
        words.filter(isMissed).sorted { heard[$0]!.last > heard[$1]!.last }
    }

    mutating func wasRead(_ word: String, at now: Date) { heard[word, default: Heard()].last = now }

    /// Marks a word as said wrong, or takes its mark off. A touch on it is as good as its reading: it isn't read after that.
    mutating func mark(_ word: String, at now: Date) {
        var one = heard[word] ?? Heard()
        if one.standing == .missed {
            one.standing = .right
        } else {
            one.standing = .missed
            one.misses += 1
        }
        one.last = now
        heard[word] = one
    }

    /// None has ever been read, and none is marked.
    mutating func reset() { (heard, begun) = ([:], .distantPast) }

    private static let record = folder.appending(path: "heard.json")
    private static let writing = DispatchQueue(label: "SayDeck", qos: .utility)

    /// Keeps how the words stand, away from the main thread, where a page is turning.
    func save() {
        Self.writing.async { [heard] in
            try? JSONEncoder().encode(heard).write(to: Self.record, options: .atomic)
        }
    }
}
#endif
