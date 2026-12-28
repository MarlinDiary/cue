import SwiftData
import SwiftUI

/// Turns what is typed into the wall's field into cards, on the phone and on the Mac alike.
///
/// Words that are a card's word for word (`Word.matches`: its English, what was first typed for it, or a meaning in
/// Chinese) add nothing: that card is shown where it is (user, 2026-10-07: "完全能匹配…那干嘛要新建这个卡片"). Anything
/// else goes up at once as a new card, the user's words waiting on it as on any new card. Whether it is a card the wall
/// has in other words ("雨伞" for "umbrella") is known only a quarter of a second to a second later, or, when the quick
/// question isn't sure, once AI's headword comes, two or three seconds in; and then the card becomes that one, rather than
/// the wall taking the new one away again ("这种先加入再消失的状况，很不优雅"; "变成已有的那一张是一个好的思路"). Nothing is
/// written or drawn for it until the quick answer is in. The same words typed again straight after are written after all:
/// the user meant something new.
///
/// Several things asked for at once are a card each (user, 2026-10-18: "用户…自然语言输了好几个东西…是不是可以加好几张卡片"):
/// the card that went up becomes the first of them, still showing what was typed while it waits, and the rest come in
/// after it one by one, in the order typed (`addRest`), as soon as it is known what they are ("发出去之后再判断也没有问题…
/// 判断好了之后把剩余的卡多出来"; `SplitClient`). Ten at most. Both questions go out as the typing pauses, so Return mostly
/// finds the answers in.
///
/// A card whose entry didn't come says so, and goes through the same questions again when it is taken up (`takeUp`): typed
/// with no connection, three words on one line are still a card each once there is one.
@Observable
final class WallAdding {
    /// What stands between the user and AI, once a word needs it: agreeing to it, points, or a key.
    var gate: AIGate?
    /// Whether what was typed waits in the field behind the gate, to go on once it opens. The rest of several things
    /// waits on the wall, whatever is being typed by then.
    @ObservationIgnored private(set) var waitsInField = false
    /// The card a word typed turned out to be, to be picked and shown; on the phone the wall is told instead (`Stage`).
    var shown: UUID?
    /// New cards that come in a while after the wall made room for them, by how long after: the rest of several things
    /// typed at once (`addRest`).
    private(set) var dealing: [UUID: Double] = [:]

    /// The phone's wall, where cards come and go in motion and a word's page may cover them (`HomeView`).
    struct Stage {
        /// Brings into sight the card that went up for what was typed.
        var reveal: (UUID) -> Void
        /// Shows the card the wall had for what was typed.
        var show: (UUID) -> Void
        /// Takes a card off the wall, as a deleted one goes.
        var remove: (Word) -> Void
        /// Whether a word's page is open over the wall.
        var isOpen: (UUID) -> Bool
    }

    @ObservationIgnored var stage: Stage?
    /// New cards that turned into ones the wall had, for Claude's connector to tell.
    @ObservationIgnored private(set) var turned: Set<UUID> = []
    /// Told as a card makes way for another that has its word, for whatever shows the one to go on to the other.
    static var follow: (_ old: UUID, _ new: UUID) -> Void = { _, _ in }

    @ObservationIgnored private let lookahead = DuplicateCheck.Lookahead()
    @ObservationIgnored private let severalAhead = SplitClient.Lookahead()
    /// What was last typed and turned into a card the wall had: typed again straight after, it was meant as new.
    @ObservationIgnored private var redirected: String?
    @ObservationIgnored private let lexicographer = Lexicographer.shared

    // MARK: The field

    /// Asks about what is being typed as soon as the typing pauses.
    func typed(_ text: String, words: @escaping () -> [Word]) {
        lookahead.typed(text) { Self.writtenCards(words()) }
        severalAhead.typed(text)
    }

    /// Adds what was typed, unless AI must be agreed to or paid for first: then it waits in the field. Whether it went.
    func submit(_ text: String, words: [Word], in context: ModelContext) -> Bool {
        let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty else { return false }
        // A card the wall already has needs nothing of AI.
        if !words.contains(where: { $0.matches(typed) }), let stop = AIGate.check(needing: Points.newWord) {
            stopped(at: stop, inField: true)
            return false
        }
        let asked = lookahead.take(text)
        let several = severalAhead.take(text)
        Task { await add(text, words: words, in: context, asked: asked, splitting: true, several: several) }
        return true
    }

    /// The cards written so far, as `DuplicateCheck` weighs them.
    static func writtenCards(_ words: [Word]) -> [DuplicateCheck.Card] {
        words.compactMap { word in
            word.entry.map { DuplicateCheck.Card(id: word.id, headword: word.text, meaning: $0.summary, typed: word.request) }
        }
    }

    /// Asks the user to get past what stands before AI.
    private func stopped(at gate: AIGate, inField: Bool = false) {
        #if os(iOS)
        // The keyboard goes, or the sheet's button rode up on it into the text.
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        #endif
        waitsInField = inField
        self.gate = gate
    }

    // MARK: A new card

    /// Adds what was typed as a new card at the top of the wall and starts its entry, or shows the card the wall has for
    /// it word for word. Returns the new word, if it is one. `asked` and `several` are the questions about it that went
    /// out as it was typed, if they did; `splitting`: whether it may be several things, as what is typed into the field
    /// may, and a word an answer offered may not.
    @discardableResult
    func add(_ typed: String, words: [Word], in context: ModelContext, asked: Task<UUID?, Never>? = nil,
             splitting: Bool = false, several: Task<Bool?, Never>? = nil) async -> Word? {
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if let same = words.first(where: { $0.matches(text) }) {
            show(same.id)
            // Its entry never came: asked for again now.
            takeUp(same, in: context)
            return nil
        }
        let word = Word(text: text, createdAt: .now)
        word.request = text
        context.insert(word)
        try? context.save()
        if let stage { stage.reveal(word.id) } else { shown = word.id }
        lexicographer.expect(word)
        return await finish(word, among: Self.writtenCards(words), in: context, asked: asked, splitting: splitting,
                            several: several, asking: true) ? word : nil
    }

    /// What a card still waits for once it is up: whether it is several things, whether it is a card the wall has in
    /// other words, then its entry. Whether it is a new word, now being written. `asking`: the user is there, having just
    /// typed it, to be asked for points.
    ///
    /// When it can't be told whether it is several things for want of a connection, or what they are, the card says so
    /// and is taken up later, rather than the whole line being written as one word.
    private func finish(_ word: Word, among cards: [DuplicateCheck.Card], in context: ModelContext,
                        asked: Task<UUID?, Never>? = nil, splitting: Bool, several: Task<Bool?, Never>? = nil,
                        asking: Bool) async -> Bool {
        // The questions go on for a while if the user leaves the app.
        let keepAlive = KeepAlive("Adding a word")
        defer { keepAlive.end() }
        var request = word.request ?? word.text
        var checking = request == redirected ? nil : asked ?? check(request, among: cards)
        if splitting, SplitClient.mayHoldSeveral(request) {
            do {
                if try await isSeveral(request, asked: several) {
                    var seen = Set<String>()
                    let items = try await SplitClient.items(in: request).filter { seen.insert(EntryStyle.key($0)).inserted }
                    guard word.isKept else { return false }
                    if items.count > 1 {
                        // This card is the first of them, still showing what was typed while it waits.
                        lexicographer.keepShowing(request, for: word)
                        request = items[0]
                        word.request = request
                        word.text = request
                        checking?.cancel()
                        checking = check(request, among: cards)
                        // Points for only some of them: they go up all the same, and those left over are written once
                        // there are more.
                        if asking, let stop = AIGate.check(needing: Points.newWord * Double(items.count)) {
                            stopped(at: stop)
                        }
                        let words = wall(in: context)
                        addRest(Array(items.dropFirst()), after: word, words: words, in: context)
                        if let same = words.first(where: { $0.id != word.id && $0.matches(request) }) {
                            checking?.cancel()
                            await become(word, same, in: context, showing: asking)
                            return false
                        }
                    }
                }
            } catch {
                checking?.cancel()
                if word.isKept { lexicographer.fail(word, error) }
                return false
            }
        }
        return await settle(word, as: request, in: context, checking: checking, showing: asking)
    }

    /// Whether `text` is several things: the answer asked for as it was typed, or, when that one didn't come, asked for
    /// again with longer to come. Only a connection too poor for that stops the card; anything else wrong with the
    /// question, and it is one thing.
    private func isSeveral(_ text: String, asked: Task<Bool?, Never>?) async throws -> Bool {
        if let answer = await asked?.value { return answer }
        do {
            return try await SplitClient.isSeveral(text, timeout: 10)
        } catch where error.isPassing {
            throw error
        } catch {
            return false
        }
    }

    /// Asks whether `request` is a card the wall has in other words, unless it was just taken for one and typed again.
    private func check(_ request: String, among cards: [DuplicateCheck.Card]) -> Task<UUID?, Never>? {
        request == redirected ? nil : Task { try? await DuplicateCheck.card(for: request, among: cards) }
    }

    /// A new card's last step: it turns into the card the wall has for `request` in other words, if the question about
    /// it (`checking`) says so; otherwise AI writes it. Whether it is a new word.
    private func settle(_ word: Word, as request: String, in context: ModelContext, checking: Task<UUID?, Never>?,
                        showing: Bool) async -> Bool {
        let answer = await checking?.value
        // Deleted while it waited.
        guard word.isKept else { return false }
        if let answer, let existing = wall(in: context).first(where: { $0.id == answer }) {
            if showing { redirected = request }
            await become(word, existing, in: context, showing: showing)
            return false
        }
        if showing { redirected = nil }
        // Whatever was typed, AI decides the headword: the card types it out when it comes. One that turns out to be a
        // card the wall has turns into that card, as one recognised before anything is written does.
        lexicographer.start(word) { [self] match in
            guard word.isKept, let existing = wall(in: context).first(where: { $0.id == match }) else { return }
            Task { await become(word, existing, in: context, showing: showing) }
        }
        return true
    }

    /// The rest of several things typed at once, after the card that went up for the first, in the order typed and just
    /// after it on the wall: the wall makes room for them all at once, and they come in one after another, a moment
    /// apart (user, 2026-10-18: "逐个的加进去"). Added one at a time, the wall moved along for each, its cards crossing
    /// over each other from one column to the other as many times. One the wall has already isn't added again.
    private func addRest(_ items: [String], after first: Word, words: [Word], in context: ModelContext) {
        let cards = Self.writtenCards(words)
        var added: [Word] = []
        for item in items where !words.contains(where: { $0.id != first.id && $0.matches(item) }) {
            // A thousandth of a second older than the one before it: the wall puts the newest first.
            let word = Word(text: item, createdAt: first.createdAt.addingTimeInterval(-0.001 * Double(added.count + 1)))
            word.request = item
            dealing[word.id] = Self.dealt * Double(added.count)
            context.insert(word)
            lexicographer.expect(word)
            added.append(word)
        }
        try? context.save()
        for word in added {
            Task { await finish(word, among: cards, in: context, splitting: false, asking: false) }
        }
        let ids = added.map(\.id)
        Task {
            try? await Task.sleep(for: .seconds(Self.dealt * Double(ids.count) + 1))
            for id in ids { dealing[id] = nil }
        }
    }

    /// How long after the one before it each of several cards typed at once comes in.
    private static let dealt = 0.15

    /// The card that went up for what was typed turns into `existing`, the card the wall has for that word already: it
    /// takes on everything that card keeps, there at the top where it went up, and its word, meaning and picture come in
    /// on it as on any new card, quickly (`Lexicographer.replay`); the old card leaves its place as a deleted card does.
    ///
    /// The old card stays, and the new one makes way for it, while something is still to come to it (its entry or its
    /// picture, or an entry that never came, taken up now), while its page is open over the wall, and when it went up
    /// after the new one did, which waited for a connection meanwhile. It goes up to where the new one was, if that is
    /// higher.
    private func become(_ word: Word, _ existing: Word, in context: ModelContext, showing: Bool) async {
        guard word.id != existing.id else { return }
        let unfinished = existing.entryData == nil || lexicographer.isWriting(existing)
            || Illustrator.shared.isDrawing(existing)
        guard unfinished || existing.createdAt > word.createdAt || stage?.isOpen(existing.id) == true else {
            let typed = lexicographer.generation(for: word)?.placeholder ?? word.request ?? word.text
            turned.insert(word.id)
            word.takeOver(existing)
            try? context.save()
            Chats.shared.move(existing.id.uuidString, to: word.id.uuidString)
            lexicographer.replay(word, typed: typed)
            Self.follow(existing.id, word.id)
            if let stage { stage.remove(existing) } else { Self.delete(existing, in: context) }
            return
        }
        let isOpen = stage?.isOpen(word.id) == true
        Self.follow(word.id, existing.id)
        if isOpen {
            // Its page goes back into it first.
            try? await Task.sleep(for: .milliseconds(300))
            guard word.isKept, existing.isKept else { return }
        }
        let id = word.id
        withAnimation(stage == nil ? nil : .smooth(duration: 0.45)) {
            existing.createdAt = max(existing.createdAt, word.createdAt)
            context.delete(word)
            lexicographer.forgetGeneration(for: id)
        }
        try? context.save()
        Chats.shared.forget(id.uuidString)
        if showing || isOpen { show(existing.id) }
        takeUp(existing, in: context)
    }

    /// Shows a card the wall already has.
    private func show(_ id: UUID) {
        if let stage { stage.show(id) } else { shown = id }
    }

    /// The wall's cards as they are now, the newest first.
    private func wall(in context: ModelContext) -> [Word] {
        (try? context.fetch(FetchDescriptor<Word>(sortBy: [SortDescriptor(\.createdAt, order: .reverse)]))) ?? []
    }

    /// Deletes a card and everything kept for it.
    static func delete(_ word: Word, in context: ModelContext) {
        delete([word], in: context)
    }

    static func delete(_ words: [Word], in context: ModelContext) {
        let ids = words.map(\.id)
        for word in words { context.delete(word) }
        try? context.save()
        for id in ids {
            Lexicographer.shared.forgetGeneration(for: id)
            Chats.shared.forget(id.uuidString)
        }
    }

    // MARK: Cards left without an entry

    /// The one that takes up cards whose entries never came: the wall's own on the phone, one of the app's on the Mac,
    /// which has no window open as often as not.
    private static var keeper: WallAdding?
    @ObservationIgnored private var kept: ModelContext?

    /// Makes this the one that takes up what is left (`takeUpLeft`): from now on as the app comes back to the front and as
    /// the connection does (`Reconnection`), which it does without being told.
    func keep(in context: ModelContext) {
        kept = context
        Self.keeper = self
        Reconnection.shared.start { [weak self] in
            // Packs bought and free points the server hasn't heard of yet.
            Task { await Points.shared.refresh() }
            self?.takeUpLeft()
        }
    }

    /// Takes up the cards whose entries never came, and the pictures that never did, once there is a connection; until
    /// then they say that they wait for one. `whatever` stopped them, as the app starts and once the user has seen to a
    /// key or to points; otherwise only what a poor connection stopped, so that nothing turned down is asked for over
    /// and over.
    ///
    /// Only words with no entry at all: an entry of an older kind is brought up to date as its page opens, never the
    /// whole wall's at once.
    func takeUpLeft(whatever: Bool = false) {
        guard let context = kept, AIAccess.isAvailable else { return }
        // Asked of the store, which knows without opening a single picture: asked of each card, every picture on the wall
        // was read from its file as the app started (36 ms of the main thread, and hundreds of megabytes read).
        func left() -> (words: [Word], pictures: [Word]) {
            let unwritten = (try? context.fetch(FetchDescriptor<Word>(predicate: #Predicate { $0.entryData == nil }))) ?? []
            let undrawn = (try? context.fetch(FetchDescriptor<Word>(predicate: #Predicate {
                $0.imageData == nil && $0.entryData != nil
            }))) ?? []
            return (unwritten.filter { !lexicographer.isWriting($0) && isOwed($0, whatever) },
                    undrawn.filter {
                        !Illustrator.shared.isDrawing($0) && (whatever || Illustrator.shared.cutOff.contains($0.id))
                    })
        }
        let (words, pictures) = left()
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "perfLaunch") {
            print("PERF words owed an entry: \(words.count), a picture: \(pictures.count)")
        }
        #endif
        guard !words.isEmpty || !pictures.isEmpty else { return }
        Task {
            if let obstacle = await Reconnection.obstacle() {
                for word in left().words where lexicographer.failure(for: word) == nil { lexicographer.fail(word, obstacle) }
                Reconnection.shared.failed()
                return
            }
            // The points that pay for them may still be on their way.
            await Points.shared.refresh()
            let (words, pictures) = left()
            for word in words { takeUp(word, in: context) }
            for word in pictures { Illustrator.shared.draw(word) }
        }
    }

    /// Whether a word without its entry is one to take up unasked: a poor connection stopped it, or `whatever` did; or
    /// nothing here has tried it yet, and it was typed here, or the device it was typed on, which may be too old to say
    /// so (`WordWork`), has had long enough.
    private func isOwed(_ word: Word, _ whatever: Bool) -> Bool {
        if let failure = lexicographer.failure(for: word) { return whatever || failure.isPassing }
        return word.workingDevice == ThisDevice.id || word.createdAt < .now.addingTimeInterval(-Word.workHolds)
    }

    /// Takes up a card whose entry never came, from the first question about it, unless it is under way, here or on
    /// another of the user's devices.
    private func takeUp(_ word: Word, in context: ModelContext) {
        guard word.entryData == nil, word.isKept, AIAccess.isAvailable, !lexicographer.isWriting(word) else { return }
        lexicographer.expect(word)
        Task {
            await finish(word, among: Self.writtenCards(wall(in: context)), in: context, splitting: true, asking: false)
        }
    }

    /// Takes up a card whose entry never came, as its page opens or its Try Again is tapped.
    static func takeUp(_ word: Word) {
        guard let keeper, let context = word.modelContext else { return }
        keeper.takeUp(word, in: context)
    }

    /// The user has seen to what may have stopped some cards: a key entered, or points bought.
    static func takeUpAll() { keeper?.takeUpLeft(whatever: true) }
}
