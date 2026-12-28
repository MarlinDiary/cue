import SwiftUI
import SwiftData

/// What the app is started with, known before its first view: a widget's link (`HomeView.place`, `HomeView.besideID`).
final class Launch: NSObject, UIApplicationDelegate {
    private(set) static var link: URL?

    func application(_ application: UIApplication, configurationForConnecting session: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        Self.link = options.urlContexts.first?.url
        return UISceneConfiguration(name: nil, sessionRole: session.role)
    }
}

extension URL {
    /// The word whose widget it is the link of (`cue://word/<id>`).
    var word: UUID? { host() == "word" ? UUID(uuidString: lastPathComponent) : nil }
}

@main
struct CueApp: App {
    @UIApplicationDelegateAdaptor(Launch.self) private var launch
    @Environment(\.scenePhase) private var scenePhase

    /// The words and the conversations, kept on the phone and in the user's iCloud (`CloudSync`), so they come back on
    /// their other devices, and after the app is deleted and installed again (user, 2026-10-08: "iCloud上删除软件也不会
    /// 丢的吧？…做 iCloud 同步吧"). A store that doesn't open stops the app rather than being thrown away to start over,
    /// as it used to be when the words changed shape during development: it holds what the user has kept.
    private let container: ModelContainer = {
        let schema = Schema([Word.self, Conversation.self, Voice.self, ReviewDay.self])
        let configuration = ModelConfiguration(schema: schema, cloudKitDatabase: .private(CloudSync.container))
        do {
            return try ModelContainer(for: schema, configurations: configuration)
        } catch {
            fatalError("The store didn't open: \(error)")
        }
    }()

    init() {
        // A key typed before keys were synced goes up to iCloud Keychain, for the user's other devices.
        if AIAccess.takesOwnKey { APIKeyStore.moveToICloudKeychain() }
        Chats.shared.attach(container.mainContext)
        // The words' voices kept with them in iCloud, so a new phone has them without fetching them again.
        Speech.shared.attach(container.mainContext)
        CloudSync.shared.start()
        DayEnd.shared.start()
        // Points bought elsewhere, or approved by a parent.
        PointStore.shared.start()
        // The keyboard watched from the start, so the first field to come up with it knows it has come.
        _ = KeyboardPresence.shared
    }

    var body: some Scene {
        WindowGroup {
            #if DEBUG
            if UserDefaults.standard.bool(forKey: "ringOverlap") {
                // `-ringOverlap YES`: review's ring put through changes on top of each other.
                RingOverlapScript()
            } else if ModelLab.mode != nil {
                // `-modelLab models|run` compares the AI models and the picture qualities (`ModelLab`), at real cost.
                ModelLabView()
            } else {
                HomeView()
                    .modifier(ReadsVerticalBar())
            }
            #else
            HomeView()
                .modifier(ReadsVerticalBar())
            #endif
        }
        .modelContainer(container)
        // The widgets are seen once the app has left the screen: what they show is written out then, and answers still
        // being written are stored as far as they have come.
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                ReviewHistory.notePastDays(in: container.mainContext)
            case .background:
                WidgetFeed.update(in: container.mainContext)
                Chats.shared.saveAnswering()
            default: break
            }
        }
        // Days reviewed on another device, as they come from iCloud (`ReviewHistory.notePastDays`).
        .onChange(of: CloudSync.shared.imports) { ReviewHistory.notePastDays(in: container.mainContext) }
    }
}
