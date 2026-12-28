#if DEBUG && os(iOS)
import Foundation

/// The words to say aloud (`SayDeck`) as they are gone through, one at every touch, on or back: all of them in their order, or
/// those marked. On is the word right after the one read last, and back the one right before it, however that one was asked for
/// and whatever has been read already (user, 2026-12-27: "我选择某一个中间的单词播放，那它前一个单词不应该是播放的刚刚那个单词的
/// 前一个吗"). A word touched used to be read without one's going there, and going on passed over those read before.
nonisolated struct SayRun {
    var deck: SayDeck
    /// All the words, or the marked ones as they were when they were asked for: one whose mark is taken off stays among them.
    let words: [String]
    /// Whether they are the marked ones.
    let isMissed: Bool
    /// The place of the word one is at, the one read last. Nil before the first, and on a page that has just come.
    private(set) var current: Int?
    /// The place of the word after it, or of the one to begin with while one is at none. After the last, how many there are.
    private(set) var next = 0
    private let places: [String: Int]

    /// How many words are on a page.
    static let page = 10

    /// All the words, as they were left before this one (user, 2026-12-27: "下一次听的时候该从哪儿开始…我不能每次打开都是第一页
    /// 吧，这手还翻烂了呢"). Without it, from the first not read yet.
    init(_ deck: SayDeck, from left: String = "") {
        self.init(deck, words: deck.words, isMissed: false)
        next = places[left] ?? unread ?? words.count
        if places[left] != nil, next > 0 { current = next - 1 }
    }

    /// The marked ones, the latest first.
    init(missedIn deck: SayDeck) {
        self.init(deck, words: deck.missed, isMissed: true)
    }

    private init(_ deck: SayDeck, words: [String], isMissed: Bool) {
        self.deck = deck
        self.words = words
        self.isMissed = isMissed
        places = Dictionary(words.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
    }

    var pages: Int { (words.count + Self.page - 1) / Self.page }
    func words(on page: Int) -> ArraySlice<String> { words[page * Self.page ..< min((page + 1) * Self.page, words.count)] }
    func place(of word: String) -> Int? { places[word] }

    /// Whether a word is done with: read, or of the marked ones, its mark taken off.
    func isRead(_ word: String) -> Bool { isMissed ? !deck.isMissed(word) : deck.isRead(word) }

    /// The word one is at.
    var word: String? { current.map { words[$0] } }

    /// The place to go on to: the word after; after the last of all the words, the first that hasn't been read. Nil once there
    /// is none, or after the last of the marked ones.
    var following: Int? { next < words.count ? next : isMissed ? nil : unread }

    /// The place to go back to: the word before, or while one is at none, the one before the next. Nil at the first.
    var previous: Int? {
        let place = (current ?? next) - 1
        return place < 0 ? nil : place
    }

    private var unread: Int? { words.firstIndex { !isRead($0) } }

    /// Goes on to the word after. Which one it was, to be read now.
    mutating func goOn(at now: Date) -> String? { following.map { come(to: $0, at: now) } }

    /// Goes back to the word before. Which one it was, to be read now.
    mutating func goBack(at now: Date) -> String? { previous.map { come(to: $0, at: now) } }

    /// Comes to a word touched, to be read now.
    mutating func come(to word: String, at now: Date) {
        if let place = places[word] { _ = come(to: place, at: now) }
    }

    /// Marks a word, or takes its mark off (`SayDeck.mark`), and comes to it.
    mutating func mark(_ word: String, at now: Date) {
        deck.mark(word, at: now)
        come(to: word, at: now)
    }

    /// The marked ones are only gone through: when they were read is left as it was, and with it their order.
    private mutating func come(to place: Int, at now: Date) -> String {
        if !isMissed { deck.wasRead(words[place], at: now) }
        (current, next) = (place, place + 1)
        return words[place]
    }

    /// A page has come with the next word on it: until that is read, one is at none.
    mutating func leave() { current = nil }

    /// Before going on: scrolled by hand to where the word one is at isn't, they go on from what is there now, its first word
    /// not read yet, or if all have been, its first. What one says before it is heard is on the screen. Up to `reach` words
    /// away, the list was only moved a little to look at others.
    mutating func goOn(from screen: Range<Int>, reach: Int = 0) {
        let screen = screen.clamped(to: words.indices)
        guard !screen.isEmpty, let at = current ?? (next < words.count ? next : nil),
              at < screen.lowerBound - reach || at >= screen.upperBound + reach else { return }
        (current, next) = (nil, screen.first { !isRead(words[$0]) } ?? screen.lowerBound)
    }

    /// Before going back: scrolled back by hand to before the word one is at, they go back from the last word there.
    mutating func goBack(from screen: Range<Int>, reach: Int = 0) {
        let screen = screen.clamped(to: words.indices)
        guard !screen.isEmpty, (current ?? next) >= screen.upperBound + reach else { return }
        (current, next) = (nil, screen.upperBound)
    }

    /// Begins again from the first word, with all of them to be read again. The marks stay.
    mutating func startOver(at now: Date) {
        deck.begun = now
        (current, next) = (nil, 0)
    }
}
#endif
