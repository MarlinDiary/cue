import SwiftUI

/// A word added from the lookup, as AI writes it, under the field it was typed into: its headword, pronunciation and
/// meanings, each sense with its example, then its phrases; no picture (user, 2026-11-20: "lookup 不能被关闭…要显示生成
/// 出来的那个文字。它不需要有图片，但是它显示生成出来的文字，就是告诉我这个词是什么意思"). Return opens its whole page
/// in Cue.
struct LookupEntry: View {
    let word: Word
    private var lexicographer: Lexicographer { .shared }

    /// What has come of a new word's entry, while it is written.
    private var generation: Lexicographer.Generation? { lexicographer.generation(for: word) }
    /// The entry as far as it has streamed in, then as written: nothing of it while a new word's writing has yet to
    /// reach its first sense, as on its page.
    private var entry: WordEntry? {
        if let streaming = lexicographer.entryInProgress(for: word) { return streaming }
        if generation != nil, lexicographer.isWriting(word) { return nil }
        return word.entry
    }
    /// The headword once AI has it; until then what was typed.
    private var headword: String { generation.map { $0.headword ?? $0.placeholder } ?? word.text }
    private var summary: String? { generation?.summary ?? entry?.summary }

    /// Room for a short entry whole; a longer one scrolls in it.
    private static let height: CGFloat = 470

    var body: some View {
        let entry = entry
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text(headword)
                        .font(.system(size: 30, weight: .bold, design: .serif))
                        .textSelection(.enabled)
                    if let pronunciation = EntryStyle.pronunciation(ipa: generation?.phonetic ?? entry?.phoneticUS,
                                                                    headword: headword), !pronunciation.isEmpty {
                        Text(pronunciation)
                            .font(.system(size: 15))
                            .foregroundStyle(.secondary)
                            .padding(.top, 4)
                    }
                    if let summary, !summary.isEmpty {
                        Text(summary)
                            .font(.system(size: 17, weight: .medium))
                            .padding(.top, 12)
                    }
                    if let entry {
                        senses(entry)
                    } else if let failure = lexicographer.failure(for: word) {
                        Text(failure.explanation)
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                            .padding(.top, 14)
                    } else if summary == nil {
                        ThinkingText()
                            .font(.system(size: 15))
                            .padding(.top, 14)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 24)
                .padding(.vertical, 18)
                .animation(.smooth(duration: 0.3), value: entry)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: Self.height)
            .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 4) {
                Spacer()
                Text("Open in Cue")
                Image(systemName: "return")
            }
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 20)
            .padding(.bottom, 14)
        }
    }

    /// Each part of speech, its senses numbered as on the page, then a sentence's exchange and the phrases.
    @ViewBuilder
    private func senses(_ entry: WordEntry) -> some View {
        ForEach(Array(entry.parts.enumerated()), id: \.offset) { _, part in
            VStack(alignment: .leading, spacing: 0) {
                Text(part.label)
                    .font(.system(size: 14, design: .serif).italic())
                    .foregroundStyle(.secondary)
                ForEach(Array(part.senses.enumerated()), id: \.offset) { index, sense in
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        if part.senses.count > 1 {
                            Text("\(index + 1)")
                                .font(.system(size: 15, weight: .semibold).monospacedDigit())
                                .foregroundStyle(.tertiary)
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text(sense.chinese)
                                .font(.system(size: 16, weight: .semibold))
                            if let english = sense.english, !english.isEmpty {
                                Text(english)
                                    .font(.system(size: 14))
                                    .foregroundStyle(.secondary)
                            }
                            if let example = sense.example, !example.isEmpty {
                                Text(emphasizing(word.text, in: example))
                                    .font(.system(size: 15, design: .serif).italic())
                                    .padding(.top, 2)
                                if let translation = sense.exampleChinese, !translation.isEmpty {
                                    Text(translation)
                                        .font(.system(size: 13))
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    .padding(.top, 8)
                }
            }
            .padding(.top, 18)
        }
        if let exchange = entry.exchange, !exchange.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(Array(exchange.enumerated()), id: \.offset) { _, line in
                    VStack(alignment: .leading, spacing: 2) {
                        Text("— " + line.english)
                            .font(.system(size: 15, design: .serif))
                        if !line.chinese.isEmpty {
                            Text(line.chinese)
                                .font(.system(size: 13))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .padding(.top, 18)
        }
        if let phrases = entry.collocations, !phrases.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("Phrases")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)
                ForEach(Array(phrases.enumerated()), id: \.offset) { _, phrase in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(phrase.phrase)
                            .font(.system(size: 15, design: .serif))
                        Text(phrase.chinese)
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.top, 22)
        }
    }
}
