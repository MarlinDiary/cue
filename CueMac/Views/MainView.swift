import SwiftData
import SwiftUI

/// The window: the wall in the sidebar, and beside it the page of the word picked there, or Review, or Ask AI, as the
/// iPad has them (user, 2026-11-20: "双栏，像ipad"). Words, Review and Ask AI are a segmented control in the window's
/// own toolbar over the right side, and what that side does stands at the toolbar's end, all of it the system's own
/// controls (user, the same day: "Word Review、Ask AI 的这三个按钮的话，它好像没有用 Swift UI 的这种原生的组件").
struct MainView: View {
    @Environment(MacWindow.self) private var window
    @Environment(\.modelContext) private var context
    @Environment(\.openWindow) private var openWindow
    #if DEBUG
    @Environment(\.openSettings) private var openSettings
    #endif
    @Query(sort: \Word.createdAt, order: .reverse) private var words: [Word]
    @AppStorage(WallOrder.storageKey) private var order: WallOrder = .newest
    @State private var adding = WallAdding()
    /// The conversation asked about before it is deleted: Ask AI's, or the picked word's.
    @State private var deleting: String?

    /// The wall's cards in the order chosen in Settings.
    private var wallWords: [Word] {
        switch order {
        case .newest: words
        case .oldest: words.reversed()
        case .alphabetical: words.sorted { $0.text.localizedCaseInsensitiveCompare($1.text) == .orderedAscending }
        }
    }

    private var pickedWord: Word? {
        window.picked.flatMap { picked in words.first { $0.id == picked } }
    }

    var body: some View {
        @Bindable var adding = adding
        NavigationSplitView {
            WallColumn(words: wallWords, adding: adding)
                .navigationSplitViewColumnWidth(min: 320, ideal: 400, max: 720)
        } detail: {
            beside
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(nsColor: .textBackgroundColor))
                // Under the toolbar the page fades out softly, as the wall does under its field, instead of the hard
                // line the Mac draws there by default.
                .scrollEdgeEffectStyle(.soft, for: .top)
                .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
                // The same items in every side, each hidden where it does nothing: items coming and going with the
                // side made the window's toolbar over again, 15 to 30 ms of each switch (2026-11-20).
                .toolbar {
                    ToolbarItem(placement: .principal) { modes }
                    ToolbarItem(placement: .primaryAction) { wordChatButton }
                        .hidden(window.mode != .words || pickedWord == nil)
                    ToolbarItem(placement: .primaryAction) { moreMenu }
                        .hidden(window.mode != .words || pickedWord == nil)
                    ToolbarItem(placement: .primaryAction) { deleteConversationButton }
                        .hidden(window.mode != .ai)
                }
        }
        .toolbar(removing: .title)
        .frame(minWidth: 900, minHeight: 600)
        // Confetti over everything, as on the phone over its bars.
        .overlay {
            ForEach(window.celebrations, id: \.self) { start in
                Celebration(start: start) { window.celebrations.removeAll { $0 == start } }
            }
        }
        .sheet(item: $adding.gate, onDismiss: WallAdding.takeUpAll) { gate in
            AIGateSheet(gate: gate)
        }
        // Asked first, as on the phone: it goes from every one of the user's devices, and "New Conversation", as the
        // button was called, didn't say so (found 2026-12-22).
        .confirmationDialog("Delete Conversation?", isPresented: Binding { deleting != nil } set: { if !$0 { deleting = nil } },
                            presenting: deleting) { key in
            Button("Delete Conversation", role: .destructive) { Chats.shared.clear(key) }
        } message: { _ in
            Text("It will be deleted from all your devices.")
        }
        // A word typed shows its card's page: the new one being written, or the one the wall already had.
        .onChange(of: adding.shown) {
            guard let id = adding.shown else { return }
            window.picked = id
            window.wordChat = false
            if window.mode != .words { window.mode = .words }
            adding.shown = nil
        }
        // A card picked that has since gone (deleted here or on the phone): the first card instead.
        .onChange(of: window.picked != nil && pickedWord == nil) { _, gone in
            if gone { window.picked = wallWords.first?.id }
        }
        .onChange(of: window.picked) { window.wordChat = false }
        .onAppear {
            if window.picked == nil { window.picked = wallWords.first?.id }
            // Looking a word up from anywhere brings this window back, if it was closed.
            Lookup.shared.showWindow = { openWindow(id: "main") }
            #if DEBUG
            let defaults = UserDefaults.standard
            if let mode = defaults.string(forKey: "macMode").flatMap(MacWindow.Mode.init(rawValue:)) { window.mode = mode }
            if let name = defaults.string(forKey: "macWord"), let word = words.first(where: { $0.text == name }) {
                window.picked = word.id
            }
            if defaults.bool(forKey: "macWordChat") { window.wordChat = true }
            if defaults.bool(forKey: "snapshotSettings") { openSettings() }
            Snapshot.takeIfAsked()
            Bench.runIfAsked(window: window, words: wallWords)
            ClaimCheck.runIfAsked()
            ClaimCheck.newest(words)
            #endif
        }
    }

    /// The sides shown so far, kept from then on, the others hidden under the one shown: made afresh at each switch,
    /// Review took 90 ms to come up, Ask AI 60 and a word's page 90 (2026-11-20).
    @State private var visited: Set<MacWindow.Mode> = []

    private var beside: some View {
        ZStack {
            ForEach(MacWindow.Mode.allCases) { mode in
                if visited.contains(mode) || window.mode == mode {
                    let shown = window.mode == mode
                    // Hidden, a side takes no clicks, and lets go of the keys itself (`ReviewColumn`, `ChatColumn`):
                    // disabling it instead made each switch draw every view in it over again.
                    side(mode)
                        .opacity(shown ? 1 : 0)
                        .allowsHitTesting(shown)
                        .accessibilityHidden(!shown)
                }
            }
        }
        .onChange(of: window.mode, initial: true) { visited.insert(window.mode) }
    }

    @ViewBuilder
    private func side(_ mode: MacWindow.Mode) -> some View {
        switch mode {
        case .words: wordsSide
        case .review: ReviewColumn()
        case .ai: ChatColumn(topic: .wall)
        }
    }

    /// The picked word's page, or its conversation.
    @ViewBuilder
    private var wordsSide: some View {
        if let word = pickedWord {
            if window.wordChat {
                ChatColumn(topic: .word(word))
                    .id("chat-\(word.id)")
            } else {
                // One page, the word in it changing as cards are picked: a page made afresh for each (`.id`) took
                // twice as long to come up, 70 ms against 31, its scroll view built anew each time (2026-11-20).
                WordPage(word: word)
            }
        } else {
            ContentUnavailableView("No Word Picked", systemImage: "rectangle.on.rectangle",
                                   description: Text("Type a word into the field to add it, or pick a card."))
        }
    }

    /// Words, Review and Ask AI: the toolbar's segmented control.
    private var modes: some View {
        @Bindable var window = window
        return Picker("Show", selection: $window.mode) {
            ForEach(MacWindow.Mode.allCases) { Text($0.title).tag($0) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
    }

    /// The picked word's conversation, or back to its page.
    @ViewBuilder
    private var wordChatButton: some View {
        Button(window.wordChat ? "Back to Page" : "Ask AI About This Word",
               systemImage: window.wordChat ? "text.page" : "sparkle") {
            guard window.mode == .words else { return }
            window.wordChat.toggle()
        }
        .help(window.wordChat ? "Back to the word’s page" : "Ask AI about this word")
        .keyboardShortcut("i", modifiers: .command)
    }

    /// What else can be done with the picked word.
    @ViewBuilder
    private var moreMenu: some View {
        if let word = pickedWord {
            Menu("More", systemImage: "ellipsis") {
                Button("Read Aloud", systemImage: "speaker.wave.2") { Speech.shared.speak(word.text, from: UUID()) }
                Button(word.hiddenFromReview ? "Show in Review" : "Hide from Review",
                       systemImage: word.hiddenFromReview ? "eye" : "eye.slash") {
                    word.hiddenFromReview.toggle()
                    try? context.save()
                }
                if window.wordChat {
                    Button("Delete Conversation…", systemImage: "trash") { deleting = word.id.uuidString }
                        .disabled(Chats.shared.messages(in: word.id.uuidString).isEmpty)
                }
                Divider()
                Button("Delete Word", systemImage: "trash", role: .destructive) {
                    // Its key is heard whatever the window shows: only the page's own side deletes.
                    guard window.mode == .words else { return }
                    delete(word)
                }
                .keyboardShortcut(.delete, modifiers: .command)
            }
        }
    }

    /// Ask AI's conversation deleted, for the next question to start another.
    private var deleteConversationButton: some View {
        Button("Delete Conversation", systemImage: "trash") { deleting = Chats.wall }
            .help("Delete this conversation")
            .disabled(Chats.shared.messages(in: Chats.wall).isEmpty)
    }

    private func delete(_ word: Word) {
        #if DEBUG
        // `-bench shortcut`: told, never done.
        if UserDefaults.standard.string(forKey: "bench") == "shortcut" {
            return FileHandle.standardError.write(Data("bench: Delete Word ran (\(window.mode.rawValue))\n".utf8))
        }
        #endif
        let shown = wallWords
        let index = shown.firstIndex(where: { $0.id == word.id }) ?? 0
        let rest = shown.filter { $0.id != word.id }
        window.picked = rest.isEmpty ? nil : rest[min(index, rest.count - 1)].id
        WallAdding.delete(word, in: context)
    }
}
