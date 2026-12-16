import SwiftData
import SwiftUI

/// The wall down the window's left: the field at its top, always there and taking the typing as the window opens, and
/// the cards under it, the newest first, right under the field, so what was typed goes up where the eye already is.
/// Return adds and leaves the field ready for the next word (user, 2026-11-20: "ipad输入体验太差了（输入必须要快）").
/// The field is a bar over the cards, which pass under it into the system's soft edge rather than being cut off
/// below it (user, the same day: "它不是那种渐变过渡，它是一个硬的过渡…这就是很不好的").
struct WallColumn: View {
    let words: [Word]
    let adding: WallAdding
    @Environment(MacWindow.self) private var window
    @Environment(\.modelContext) private var context
    @State private var input = ""
    @FocusState private var fieldFocused: Bool

    /// Two columns of cards at the wall's usual width, as many more as a wider wall fits; the Siri cards' gaps.
    private let columns = [GridItem(.adaptive(minimum: 168, maximum: 240), spacing: WallMetrics.gap)]

    var body: some View {
        ScrollViewReader { scroller in
            ScrollView {
                LazyVGrid(columns: columns, spacing: WallMetrics.gap) {
                    ForEach(words) { word in
                        card(word)
                            .id(word.id)
                    }
                }
                .padding(.horizontal, WallMetrics.margin)
                .padding(.top, 4)
                .padding(.bottom, 20)
                // Cards going up or coming off move the others along. (By count: every card's id read at each pick
                // took milliseconds of each switch.)
                .animation(.smooth(duration: 0.35), value: words.count)
            }
            .scrollEdgeEffectStyle(.soft, for: .top)
            .safeAreaBar(edge: .top) {
                AddWordField(text: $input, focused: $fieldFocused, onSubmit: submit)
                    .padding(.horizontal, WallMetrics.margin)
                    .padding(.top, 6)
                    .padding(.bottom, 10)
            }
            .background { PickedInView(scroller: scroller) }
        }
        .background(Self.background)
        .onChange(of: input) { adding.typed(input) { words } }
        .onChange(of: window.summons) { fieldFocused = true }
        #if DEBUG
        .onChange(of: window.benchTyping) { if let typing = window.benchTyping { input = typing } }
        #endif
        // A word looked up from anywhere and added from there goes up as if typed here.
        .onChange(of: window.addRequest) {
            guard let text = window.addRequest else { return }
            window.addRequest = nil
            input = text
            submit()
        }
        .onAppear {
            fieldFocused = true
            // Added from the lookup while this window was closed.
            if let text = window.addRequest {
                window.addRequest = nil
                input = text
                submit()
            }
        }
    }

    private func card(_ word: Word) -> some View {
        WordCard(word: word, picked: window.mode == .words && word.id == window.picked)
            .contentShape(CardShape())
            .onTapGesture {
                window.picked = word.id
                window.mode = .words
            }
            .contextMenu {
                Button("Read Aloud", systemImage: "speaker.wave.2") {
                    Speech.shared.speak(word.text, from: UUID())
                }
                Button(word.hiddenFromReview ? "Show in Review" : "Don’t Show in Review",
                       systemImage: word.hiddenFromReview ? "eye" : "eye.slash") {
                    word.hiddenFromReview.toggle()
                    try? context.save()
                }
                Divider()
                Button("Delete", systemImage: "trash", role: .destructive) { delete(word) }
            }
    }

    private func submit() {
        if adding.submit(input, words: words, in: context) { input = "" }
        // The field keeps the typing for the next word.
        fieldFocused = true
    }

    private func delete(_ word: Word) {
        if window.picked == word.id {
            let index = words.firstIndex(where: { $0.id == word.id }) ?? 0
            let rest = words.filter { $0.id != word.id }
            window.picked = rest.isEmpty ? nil : rest[min(index, rest.count - 1)].id
        }
        withAnimation(.smooth(duration: 0.3)) { WallAdding.delete(word, in: context) }
    }

    /// The phone's wall behind its glass cards: iOS's grouped background, as on the iPad's wall.
    static let background = Color(nsColor: .systemGroupedBackground)
}

/// The wall's field: one line, as large as the phone's, a microphone at its end. Return adds what was typed; Escape
/// clears it.
struct AddWordField: View {
    @Binding var text: String
    var focused: FocusState<Bool>.Binding
    var onSubmit: () -> Void
    @State private var dictation = Dictation.shared

    private static let owner = "wall"

    private var placeholder: String {
        switch dictation.owner == Self.owner ? dictation.phase : .idle {
        case .idle: String(localized: "Add a word")
        case .recording: String(localized: "Listening…")
        case .transcribing: String(localized: "Writing it down…")
        }
    }

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "plus")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.leading, 14)
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 17))
                .focused(focused)
                .onSubmit(onSubmit)
                .onKeyPress(.escape) {
                    guard !text.isEmpty else { return .ignored }
                    text = ""
                    return .handled
                }
                .padding(.vertical, 11)
                .padding(.leading, 4)
            DictationButton(owner: Self.owner, text: $text, asWords: true) {
                focused.wrappedValue = true
            }
            .padding(.trailing, -2)
        }
        .glassEffect(.regular, in: .capsule)
        .contentShape(.capsule)
        .onTapGesture { focused.wrappedValue = true }
    }
}

/// Brings the card picked into view, from the lookup or elsewhere; on its own, so that picking a card doesn't make the
/// whole wall over again for it.
private struct PickedInView: View {
    let scroller: ScrollViewProxy
    @Environment(MacWindow.self) private var window

    var body: some View {
        Color.clear
            .onChange(of: window.picked) {
                guard let picked = window.picked else { return }
                withAnimation(.smooth(duration: 0.3)) { scroller.scrollTo(picked) }
            }
    }
}
