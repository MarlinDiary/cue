import SwiftData
import SwiftUI

/// Turns what is typed into the wall's field into cards, as the phone's wall does (`HomeView.add`): it goes up at once
/// as a card at the top of the wall; whether it is a card the wall has in other words, and whether it is several
/// things asked at once, is asked as the typing pauses, so Return mostly finds the answers in; a card the wall has turns
/// into that card, several things become a card each, and anything else AI writes and draws.
@Observable
final class WallAdding {
    /// What stands between the user and AI, once a word needs it: agreeing to it, points, or a key.
    var gate: AIGate?
    /// The card a word typed turned out to be, to be picked and shown.
    var shown: UUID?

    @ObservationIgnored private let lookahead = DuplicateCheck.Lookahead()
    @ObservationIgnored private let severalAhead = SplitClient.Lookahead()
    /// What was last typed and turned into a card the wall had: typed again straight after, it was meant as new.
    @ObservationIgnored private var redirected: String?
    @ObservationIgnored private let lexicographer = Lexicographer.shared

    /// Asks about what is being typed as soon as the typing pauses.
    func typed(_ text: String, words: @escaping () -> [Word]) {
        lookahead.typed(text) { Self.writtenCards(words()) }
        severalAhead.typed(text)
    }

    /// Adds what was typed, unless AI must be agreed to or paid for first: then it waits in the field. Whether it went.
    func submit(_ text: String, words: [Word], in context: ModelContext) -> Bool {
        let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty else { return false }
        if !words.contains(where: { $0.matches(typed) }), let stop = AIGate.check(needing: Points.newWord) {
            gate = stop
            return false
        }
        let asked = lookahead.take(text)
        let several = severalAhead.take(text)
        Task { await add(text, words: words, in: context, asked: asked, several: several) }
        return true
    }

    /// The cards written so far, as `DuplicateCheck` weighs them.
    private static func writtenCards(_ words: [Word]) -> [DuplicateCheck.Card] {
        words.compactMap { word in
            word.entry.map { DuplicateCheck.Card(id: word.id, headword: word.text, meaning: $0.summary, typed: word.request) }
        }
    }

    /// A new card at the top of the wall for what was typed, or the card the wall has for it word for word.
    private func add(_ typed: String, words: [Word], in context: ModelContext, asked: Task<UUID?, Never>?,
                     several: Task<Bool, Never>?) async {
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        if let same = words.first(where: { $0.matches(text) }) {
            shown = same.id
            return
        }
        let cards = Self.writtenCards(words)
        let word = Word(text: text, createdAt: .now)
        word.request = text
        context.insert(word)
        try? context.save()
        shown = word.id
        lexicographer.expect(word)
        var checking: Task<UUID?, Never>? = text == redirected ? nil
            : asked ?? Task { try? await DuplicateCheck.card(for: text, among: cards) }
        var request = text
        if SplitClient.mayHoldSeveral(text) {
            let isSeveral = if let several { await several.value } else { (try? await SplitClient.isSeveral(text)) ?? false }
            if isSeveral {
                var seen = Set<String>()
                let items = ((try? await SplitClient.items(in: text)) ?? []).filter { seen.insert(EntryStyle.key($0)).inserted }
                if items.count > 1 {
                    // This card is the first of them, still showing what was typed while it waits.
                    request = items[0]
                    checking?.cancel()
                    checking = request == redirected ? nil
                        : Task { try? await DuplicateCheck.card(for: request, among: cards) }
                    lexicographer.keepShowing(text, for: word)
                    word.request = request
                    if let stop = AIGate.check(needing: Points.newWord * Double(items.count)) {
                        gate = stop
                    } else {
                        addRest(Array(items.dropFirst()), after: word, words: words, in: context)
                    }
                    if let same = words.first(where: { $0.id != word.id && $0.matches(request) }) {
                        checking?.cancel()
                        become(word, same, in: context)
                        return
                    }
                }
            }
        }
        await settle(word, as: request, words: words, in: context, checking: checking)
    }

    /// A new card's last step: it turns into the card the wall has for `request` in other words, if the question about
    /// it says so; otherwise AI writes it.
    private func settle(_ word: Word, as request: String, words: [Word], in context: ModelContext,
                        checking: Task<UUID?, Never>?) async {
        if let checking, let answer = await checking.value, let existing = words.first(where: { $0.id == answer }) {
            redirected = request
            become(word, existing, in: context)
            return
        }
        redirected = nil
        lexicographer.write(word)
    }

    /// The rest of several things typed at once, just after the first on the wall, in the order typed.
    private func addRest(_ items: [String], after first: Word, words: [Word], in context: ModelContext) {
        let cards = Self.writtenCards(words)
        var added: [(word: Word, request: String)] = []
        for item in items where !words.contains(where: { $0.matches(item) }) {
            // A thousandth of a second older than the one before it: the wall puts the newest first.
            let word = Word(text: item, createdAt: first.createdAt.addingTimeInterval(-0.001 * Double(added.count + 1)))
            word.request = item
            context.insert(word)
            lexicographer.expect(word)
            added.append((word, item))
        }
        try? context.save()
        for (word, request) in added {
            let checking: Task<UUID?, Never>? = request == redirected ? nil
                : Task { try? await DuplicateCheck.card(for: request, among: cards) }
            Task { await settle(word, as: request, words: words, in: context, checking: checking) }
        }
    }

    /// The card just added turns into `existing`, the card the wall has for that word already, there at the top where
    /// it went up; a card whose picture is still being drawn goes up to the top itself instead.
    private func become(_ word: Word, _ existing: Word, in context: ModelContext) {
        guard word.id != existing.id else { return }
        if Illustrator.shared.isDrawing(existing) {
            lexicographer.forgetGeneration(for: word.id)
            existing.createdAt = word.createdAt
            Chats.shared.forget(word.id.uuidString)
            context.delete(word)
            try? context.save()
            shown = existing.id
            return
        }
        let typed = lexicographer.generation(for: word)?.placeholder ?? word.request ?? word.text
        word.text = existing.text
        word.request = existing.request
        word.entryData = existing.entryData
        word.imageData = existing.imageData
        word.recallData = existing.recallData
        word.sentence = existing.sentence
        word.source = existing.source
        try? context.save()
        Chats.shared.move(existing.id.uuidString, to: word.id.uuidString)
        lexicographer.replay(word, typed: typed)
        Chats.shared.forget(existing.id.uuidString)
        context.delete(existing)
        try? context.save()
        lexicographer.forgetGeneration(for: existing.id)
    }

    /// A request whose headword turned out, as it was written, to be a card the wall has (`Lexicographer.merge`): it
    /// turns into that card, as one recognised before anything was written does. Whichever of the window and the
    /// lookup is up takes it, once.
    func takeMerge(words: [Word], in context: ModelContext) {
        guard let merge = lexicographer.merge else { return }
        lexicographer.merge = nil
        guard let word = words.first(where: { $0.id == merge.new }),
              let existing = words.first(where: { $0.id == merge.existing }) else { return }
        become(word, existing, in: context)
    }

    /// Deletes a card and everything kept for it.
    static func delete(_ word: Word, in context: ModelContext) {
        let id = word.id
        context.delete(word)
        try? context.save()
        Lexicographer.shared.forgetGeneration(for: id)
        Chats.shared.forget(id.uuidString)
    }
}
