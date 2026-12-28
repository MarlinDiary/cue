import SwiftData
import SwiftUI

/// Ask AI beside the wall: the wall's conversation, or a word's, the same ones as on the phone (`Chats`), kept in iCloud
/// with the words. Questions go up on the right, answers come in on the left as AI writes them (`StreamedText`), with
/// the words they offer to keep, the deck they hand over, and in a word's conversation what is worth keeping on its
/// page. Return asks; the field stays ready for the next question.
struct ChatColumn: View {
    enum Topic {
        case wall
        case word(Word)
    }

    let topic: Topic
    @Environment(MacWindow.self) private var window
    @Environment(\.modelContext) private var context
    @Query(sort: \Word.createdAt, order: .reverse) private var words: [Word]
    @State private var chats = Chats.shared
    @State private var input = ""
    @State private var gate: AIGate?
    @State private var adding = WallAdding()
    @FocusState private var focused: Bool

    /// Its field, as `Dictation` knows the one listening.
    private static let listener = "chat"

    private var key: String {
        switch topic {
        case .wall: Chats.wall
        case .word(let word): word.id.uuidString
        }
    }

    private var topicWord: Word? {
        if case .word(let word) = topic { word } else { nil }
    }

    private var chatContext: ChatContext {
        switch topic {
        case .wall: ChatPrompt.wall(words)
        case .word(let word): ChatPrompt.word(word)
        }
    }

    /// The wall's words and what was typed for them, as compared (`EntryStyle.key`).
    private var wallKeys: Set<String> {
        Set(words.flatMap { [$0.text, $0.request].compactMap { $0 }.map(EntryStyle.key) })
    }

    var body: some View {
        let messages = chats.messages(in: key)
        VStack(spacing: 0) {
            if messages.isEmpty {
                // Only once it is known to be empty.
                if chats.isOpen(key) { emptyConversation } else { Spacer() }
            } else {
                ScrollViewReader { scroller in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 24) {
                            ForEach(messages) { message in
                                row(message, isLast: message.id == messages.last?.id)
                                    .id(message.id)
                            }
                            // An answer that didn't come, or was cut off: why, if it is known, and its question to
                            // ask again.
                            if chats.unanswered(in: key) != nil {
                                VStack(alignment: .leading, spacing: 10) {
                                    if let failure = chats.failures[key] {
                                        Text(failure)
                                            .foregroundStyle(.secondary)
                                            .font(.callout)
                                    }
                                    Button("Try Again", systemImage: "arrow.clockwise", action: askAgain)
                                        .buttonStyle(.glass)
                                }
                            }
                        }
                        .padding(.horizontal, 32)
                        .padding(.top, 24)
                        .padding(.bottom, 16)
                        .frame(maxWidth: WallMetrics.readableWidth + 64)
                        .frame(maxWidth: .infinity)
                    }
                    .defaultScrollAnchor(.bottom)
                    .scrollEdgeEffectStyle(.soft, for: .top)
                    .onChange(of: messages.count) {
                        guard let last = messages.last else { return }
                        withAnimation(.smooth(duration: 0.3)) { scroller.scrollTo(last.id, anchor: .bottom) }
                    }
                }
            }
            field
                .padding(.horizontal, 24)
                .padding(.bottom, 18)
                .padding(.top, 6)
                .frame(maxWidth: WallMetrics.readableWidth + 64)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .textBackgroundColor))
        .sheet(item: $gate) { gate in
            AIGateSheet(gate: gate)
        }
        .sheet(item: $adding.gate, onDismiss: WallAdding.takeUpAll) { gate in
            AIGateSheet(gate: gate)
        }
        .onAppear {
            chats.open(key)
            input = chats.drafts[key] ?? ""
            focused = true
        }
        // Kept while the window shows the other sides (`MainView`): out of sight, it stops listening, which went on for
        // as long as a recording may run and then asked what had been said (found 2026-12-22). Back, the wall's
        // conversation is opened and takes the typing again.
        .onChange(of: window.mode) {
            let shown = window.mode == (topicWord == nil ? .ai : .words)
            if !shown, Dictation.shared.owner == Self.listener { Dictation.shared.cancel() }
            guard case .wall = topic else { return }
            if window.mode == .ai {
                chats.open(key)
                focused = true
            } else {
                focused = false
            }
        }
        .onChange(of: input) { chats.drafts[key] = input }
        .onChange(of: adding.shown) {
            guard let id = adding.shown else { return }
            adding.shown = nil
            window.picked = id
        }
    }

    // MARK: Messages

    @ViewBuilder
    private func row(_ message: Chat.Message, isLast: Bool) -> some View {
        switch message.role {
        case .user:
            HStack {
                Spacer(minLength: 80)
                Text(message.text)
                    .textSelection(.enabled)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
        case .assistant:
            let writing = isLast && chats.answering.contains(key)
            VStack(alignment: .leading, spacing: 14) {
                if message.text.isEmpty, writing {
                    ThinkingText()
                } else {
                    StreamedText(text: message.text, writing: writing)
                }
                if let deck = message.deck {
                    Button {
                        window.deck = deck
                        window.mode = .review
                    } label: {
                        Label(deck.title, systemImage: "rectangle.stack")
                    }
                    .buttonStyle(.glass)
                }
                if let offers = message.offers, !offers.isEmpty {
                    HStack(spacing: 8) {
                        ForEach(offers) { offer in offerButton(offer) }
                    }
                }
                if let note = message.note, let word = topicWord {
                    noteButton(note, for: word)
                }
            }
        }
    }

    /// A word an answer turned on, to keep on the wall: a ✓ once it is there.
    private func offerButton(_ offer: Chat.Offer) -> some View {
        let kept = wallKeys.contains(EntryStyle.key(offer.word))
        return Button {
            guard !kept else { return }
            _ = adding.submit(offer.word, words: words, in: context)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: kept ? "checkmark" : "plus")
                Text(offer.word).fontWeight(.semibold)
                Text(offer.meaning).foregroundStyle(.secondary)
            }
        }
        .buttonStyle(.glass)
        .disabled(kept)
    }

    /// What a word's conversation can keep on the word's page from this exchange.
    private func noteButton(_ note: WordNote, for word: Word) -> some View {
        let kept = word.notes.contains { $0.id == note.id }
        return Button {
            guard !kept else { return }
            word.notes.append(note)
            try? context.save()
        } label: {
            Label(kept ? "Added to Card" : "Add to Card", systemImage: kept ? "checkmark" : "plus")
        }
        .buttonStyle(.glass)
        .disabled(kept)
    }

    private var emptyConversation: some View {
        VStack(spacing: 10) {
            Image(systemName: "sparkle")
                .font(.system(size: 36))
                .foregroundStyle(.tertiary)
            Text(topicWord.map { "Ask about \($0.text)" } ?? String(localized: "Ask AI"))
                .font(.title2.bold())
            Text(topicWord == nil
                 ? "Ask about English, or for words from your wall to go over."
                 : "Ask how it’s used, how it differs from a word like it, or for more examples.")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Asking

    private var field: some View {
        HStack(alignment: .bottom, spacing: 6) {
            TextField("Ask anything", text: $input, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 15))
                .lineLimit(1...8)
                .focused($focused)
                .onSubmit(ask)
                .padding(.vertical, 11)
                .padding(.leading, 16)
            if chats.answering.contains(key) {
                Button("Stop", systemImage: "stop.fill") { chats.stop(key) }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .frame(width: 38, height: 38)
            } else {
                DictationButton(owner: Self.listener, text: $input, onDictated: ask)
            }
        }
        .padding(.trailing, 4)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private func ask() {
        let question = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, !chats.answering.contains(key) else { return }
        if let stop = AIGate.check(needing: chats.points(in: key)) {
            gate = stop
            return
        }
        input = ""
        chats.send(question, in: key, context: chatContext, saved: words.map { (text: $0.text, id: $0.id) },
                   about: topicWord?.text)
        focused = true
    }

    /// Asks the last question again.
    private func askAgain() {
        if let stop = AIGate.check(needing: chats.points(in: key)) {
            gate = stop
            return
        }
        chats.retry(in: key, context: chatContext, saved: words.map { (text: $0.text, id: $0.id) },
                    about: topicWord?.text)
    }
}
