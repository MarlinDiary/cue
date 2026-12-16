import SwiftData
import SwiftUI

/// Cue on the Mac: the wall beside the page of the word picked on it, with Review and Ask AI in the same place as the
/// page, and the same words, conversations and voices as the phone, through the user's iCloud (user, 2026-11-20: "我想
/// 做一个mac版本的"; asked for the layout: "双栏，像ipad，但ipad输入体验太差了（输入必须要快）").
@main
struct CueMacApp: App {
    /// The words and the conversations, kept on the Mac and in the user's iCloud with the phone's (`CloudSync`).
    private let container: ModelContainer = {
        let schema = Schema([Word.self, Conversation.self, Voice.self, ReviewDay.self])
        let configuration = ModelConfiguration(schema: schema, cloudKitDatabase: .private(CloudSync.container))
        do {
            return try ModelContainer(for: schema, configurations: configuration)
        } catch {
            fatalError("The store didn't open: \(error)")
        }
    }()

    private let window = MacWindow()
    @NSApplicationDelegateAdaptor(CueMacDelegate.self) private var delegate

    init() {
        #if DEBUG
        // `-connectorCheck YES -aiConsent NO`: Claude's connector tried in a store of its own; the app then quits.
        ConnectorCheck.runIfAsked()
        #endif
        Chats.shared.attach(container.mainContext)
        Speech.shared.attach(container.mainContext)
        CloudSync.shared.start()
        PointStore.shared.start()
        // Its shortcut (⌥⇧Space unless changed in Settings) looks a word up from any app.
        Lookup.shared.attach(container: container, window: window)
        // Claude's way in, once configured (`Connector`).
        Connector.shared.start(container: container)
    }

    var body: some Scene {
        Window("Cue", id: "main") {
            MainView()
                .environment(window)
        }
        .modelContainer(container)
        .defaultSize(width: 1180, height: 800)
        .commands { CueCommands(window: window) }

        Settings {
            SettingsView()
        }
        .modelContainer(container)
    }
}

/// Cue stays running when its window is closed, for its shortcut to look words up from any app (`Lookup`); its icon
/// in the Dock, or a word opened from the lookup, brings the window back.
final class CueMacDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

/// What the window shows: Words, Review or Ask AI beside the wall, the card picked on it, and the field asked for.
@Observable
final class MacWindow {
    enum Mode: String, CaseIterable, Identifiable {
        case words, review, ai
        var id: Self { self }

        var title: LocalizedStringKey {
            switch self {
            case .words: "Words"
            case .review: "Review"
            case .ai: "Ask AI"
            }
        }
    }

    var mode: Mode = .words
    /// The card whose page shows beside the wall.
    var picked: UUID?
    /// Whether the picked word's conversation shows beside the wall in place of its page.
    var wordChat = false
    /// Counted up for each Add a Word: the field takes the typing at each, wherever it was.
    var summons = 0
    /// The day's review done: confetti over the whole window since when (`Celebration`).
    var celebrating: Date?
    /// Some of the wall's cards Ask AI handed over, to review on their own; none for the whole wall.
    var deck: Chat.Deck?
    /// A word looked up (`Lookup`) to go up on the wall, as if typed into its field.
    var addRequest: String?
    #if DEBUG
    /// What `Bench` types into the wall's field, a key at a time.
    var benchTyping: String?
    #endif
}

/// The menu bar's way to everything, each with its key: typing a word is never more than ⌘N away.
struct CueCommands: Commands {
    let window: MacWindow

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Add a Word") {
                window.mode = window.mode == .ai ? .words : window.mode
                window.summons += 1
            }
            .keyboardShortcut("n")
        }
        CommandGroup(after: .newItem) {
            // The shortcut in Settings does it from any app; this is its key in Cue’s own menus.
            Button("Look Up a Word…") { Lookup.shared.open() }
                .keyboardShortcut("l")
        }
        CommandMenu("Go") {
            ForEach(Array(MacWindow.Mode.allCases.enumerated()), id: \.element) { index, mode in
                Button(mode.title) { window.mode = mode }
                    .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")))
            }
        }
    }
}
