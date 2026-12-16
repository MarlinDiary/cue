import ImageIO
import SwiftData
import SwiftUI

/// The lookup field and what it finds as the word is typed: the wall's cards it is, with the meaning on each, and,
/// when the wall hasn't it, what is typed, to add. ↑ and ↓ choose; Return opens the card in Cue, or adds the word to the
/// wall right from here, the field staying up to show its entry as AI writes it (`LookupEntry`; user, 2026-11-20: "我
/// 不需要字典来解释…这个单词不在的话，那我回车它就是加到墙上去…lookup 不能被关闭…要显示生成出来的那个文字。它不需要
/// 有图片"). Escape puts it all away.
struct LookupView: View {
    @Bindable var lookup: Lookup
    @Query(sort: \Word.createdAt, order: .reverse) private var words: [Word]
    @Environment(\.modelContext) private var context
    @FocusState private var focused: Bool
    @State private var chosen = 0
    /// Puts what is typed up on the wall as the wall's own field does: the same checks, the same writing and drawing.
    @State private var adding = WallAdding()
    private var lexicographer: Lexicographer { .shared }

    /// The wall's cards, made ready to search as the lookup opens: each one's English, what was typed for it, its
    /// meaning, and every form `Word.matches` compares. Read from the cards at each key, decoding every entry twice
    /// over, they held typing up 25 to 65 ms a key on a wall of 330 (2026-11-20).
    @State private var index: [Indexed] = []

    private struct Indexed {
        let word: Word
        /// The English, lower-cased.
        let text: String
        /// What was typed for it, lower-cased.
        let request: String
        /// The line of meanings the card shows.
        let summary: String
        /// `EntryStyle.key` of the English, of what was typed, and of each Chinese meaning.
        let keys: Set<String>
        /// What it was made from, to know it still holds.
        let made: (text: String, request: String?, entry: Data?)

        init(_ word: Word) {
            self.word = word
            text = word.text.lowercased()
            request = (word.request ?? "").lowercased()
            summary = word.entry?.summary ?? ""
            var keys: Set<String> = [EntryStyle.key(word.text)]
            if let request = word.request { keys.insert(EntryStyle.key(request)) }
            for meaning in word.chineseMeanings { keys.insert(EntryStyle.key(meaning)) }
            self.keys = keys
            made = (word.text, word.request, word.entryData)
        }

        /// The card as last indexed, if nothing it was made from has changed since: making it again takes most of the
        /// 25 ms the whole wall takes.
        @MainActor private static var kept: [UUID: Indexed] = [:]

        @MainActor static func of(_ word: Word) -> Indexed {
            if let card = kept[word.id], card.word === word, card.made.text == word.text,
               card.made.request == word.request, card.made.entry == word.entryData {
                return card
            }
            let card = Indexed(word)
            kept[word.id] = card
            return card
        }
    }

    private enum Row: Identifiable {
        case card(Indexed)
        /// What is typed, when the wall hasn't it: Return adds it.
        case typed(String)

        var id: String {
            switch self {
            case .card(let card): "card-\(card.word.id)"
            case .typed: "typed"
            }
        }
    }

    private var typed: String { lookup.query.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// The wall's cards for what is typed: its English exactly (or what `Word.matches` takes for it), as it begins or
    /// within it, what was typed for it, or its meaning in Chinese; five at most, with whether the first is it exactly.
    private func cards(for typed: String) -> (cards: [Indexed], exact: Bool) {
        let query = typed.lowercased(), key = EntryStyle.key(typed)
        guard !query.isEmpty else { return ([], false) }
        let ranked: [(rank: Int, card: Indexed)] = index.compactMap { card in
            let rank: Int? = if card.text == query || card.keys.contains(key) { 0 }
                else if card.text.hasPrefix(query) { 1 }
                else if card.text.contains(query) { 2 }
                else if card.request.contains(query) { 3 }
                else if card.summary.contains(typed) { 4 }
                else { nil }
            return rank.map { ($0, card) }
        }
        let best = ranked.sorted { $0.rank != $1.rank ? $0.rank < $1.rank : $0.card.text.count < $1.card.text.count }
        return (best.prefix(5).map(\.card), best.first?.rank == 0)
    }

    /// The cards, and first, when none of them is what is typed exactly, what is typed, for Return to add it; the
    /// cards it begins or is within come after, a ↓ away.
    private var rows: [Row] {
        guard !typed.isEmpty else { return [] }
        let (cards, exact) = cards(for: typed)
        let found = cards.map(Row.card)
        return exact ? found : [.typed(typed)] + found
    }

    /// The card added from here, while its entry shows.
    private var added: Word? {
        lookup.result.flatMap { id in words.first { $0.id == id } }
    }

    var body: some View {
        let rows = rows
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(.secondary)
                TextField("Look Up a Word", text: $lookup.query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 24))
                    .focused($focused)
                    .onSubmit {
                        // Return again, on a word added from here: its page, in Cue.
                        if let added { lookup.show(added.id) } else { activate(rows) }
                    }
                    .onKeyPress(.downArrow) { move(1, in: rows) }
                    .onKeyPress(.upArrow) { move(-1, in: rows) }
            }
            .padding(.horizontal, 20)
            .frame(height: 64)
            if let added {
                Divider()
                    .padding(.horizontal, 14)
                LookupEntry(word: added)
            } else if !rows.isEmpty {
                Divider()
                    .padding(.horizontal, 14)
                VStack(spacing: 2) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                        rowView(row, chosen: index == min(chosen, rows.count - 1))
                            .contentShape(.rect(cornerRadius: 14))
                            .onTapGesture { activate(row) }
                            .onHover { inside in if inside { chosen = index } }
                    }
                }
                .padding(8)
            }
        }
        .frame(width: LookupPanel.size.width - 40)
        .glassEffect(.regular, in: .rect(cornerRadius: 28))
        .padding(20)
        .frame(width: LookupPanel.size.width, height: LookupPanel.size.height, alignment: .top)
        .onChange(of: lookup.opened, initial: true) {
            chosen = 0
            focused = true
            // The wall as it is now, each time the field comes up: cards are written and added between times.
            index = words.map(Indexed.of)
        }
        .onChange(of: lookup.query) {
            chosen = 0
            // Something else typed: looking up again.
            lookup.result = nil
        }
        // The card a word added from here became: the new one, or the one the wall had for it in other words.
        .onChange(of: adding.shown) {
            guard let id = adding.shown else { return }
            adding.shown = nil
            lookup.result = id
        }
        .onChange(of: lexicographer.merge) { adding.takeMerge(words: words, in: context) }
    }

    @ViewBuilder
    private func rowView(_ row: Row, chosen: Bool) -> some View {
        HStack(spacing: 14) {
            switch row {
            case .card(let card):
                thumbnail(for: card.word)
                VStack(alignment: .leading, spacing: 3) {
                    Text(card.word.text)
                        .font(.system(size: 18, weight: .semibold))
                    if !card.summary.isEmpty {
                        Text(card.summary)
                            .font(.system(size: 15))
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 8)
                if chosen { key("Open") }
            case .typed(let text):
                symbol("plus")
                VStack(alignment: .leading, spacing: 3) {
                    Text("Add “\(text)” to the Wall")
                        .font(.system(size: 18, weight: .semibold))
                        .lineLimit(1)
                    Text("What it means comes up here as it is written; its card goes up on the wall.")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                if chosen { key("Add") }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, minHeight: 58, alignment: .leading)
        .background(chosen ? Color.primary.opacity(0.08) : .clear, in: .rect(cornerRadius: 14))
    }

    private func thumbnail(for word: Word) -> some View {
        LookupThumbnail(word: word)
            .frame(width: 42, height: 42)
    }

    private func symbol(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 20, weight: .medium))
            .foregroundStyle(.secondary)
            .frame(width: 42, height: 42)
    }

    /// What Return does with the row chosen.
    private func key(_ action: LocalizedStringKey) -> some View {
        HStack(spacing: 4) {
            Text(action)
            Image(systemName: "return")
        }
        .font(.system(size: 13, weight: .medium))
        .foregroundStyle(.secondary)
    }

    private func move(_ step: Int, in rows: [Row]) -> KeyPress.Result {
        guard !rows.isEmpty else { return .ignored }
        chosen = (min(chosen, rows.count - 1) + step + rows.count) % rows.count
        return .handled
    }

    private func activate(_ rows: [Row]) {
        guard !rows.isEmpty else { return }
        activate(rows[min(chosen, rows.count - 1)])
    }

    private func activate(_ row: Row) {
        switch row {
        case .card(let card):
            lookup.show(card.word.id)
            lookup.query = ""
        case .typed(let text):
            // Up on the wall from here, its entry showing under the field as it is written; when AI must be agreed
            // to or paid for first, from Cue's window, which asks.
            if !adding.submit(text, words: words, in: context) {
                adding.gate = nil
                lookup.add(text)
                lookup.query = ""
            }
        }
    }
}

/// A card's picture at the lookup's size, made off the main thread from the stored picture and kept: decoded whole
/// at each key for a 42-point square, each one held typing up several milliseconds.
private struct LookupThumbnail: View {
    let word: Word
    @State private var image: NSImage?

    @MainActor private static var kept: [UUID: (data: Data, image: NSImage)] = [:]

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
            } else if word.imageData == nil {
                Image(systemName: "rectangle.on.rectangle")
                    .foregroundStyle(.tertiary)
            } else {
                Color.clear
            }
        }
        .task(id: word.id) {
            guard let data = word.imageData else { return image = nil }
            if let kept = Self.kept[word.id], kept.data == data { return image = kept.image }
            let small = await Task.detached(priority: .userInitiated) { Self.thumbnail(of: data) }.value
            guard let small, !Task.isCancelled else { return }
            Self.kept[word.id] = (data, small)
            image = small
        }
    }

    /// The picture at twice 42 points, for a Retina screen, decoded now rather than when first drawn.
    private nonisolated static func thumbnail(of data: Data) -> NSImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceThumbnailMaxPixelSize: 84, kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceShouldCacheImmediately: true,
              ] as CFDictionary)
        else { return nil }
        return NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width / 2, height: cgImage.height / 2))
    }
}
