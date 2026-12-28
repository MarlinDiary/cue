import SwiftUI
import SwiftData
import UIKit.UIGestureRecognizerSubclass

/// Add a Word, over the tabs where the app has them (iPhone Duo): a button of its own, apart from them, as it does
/// something rather than going somewhere (user, 2026-10-31: "加号应该是独立在整个tab之外的一个东西才对…放在这个tab的
/// 上方，然后但是不跟tab连在一起"; at the end of the tabs, it read as a fourth of them).
struct AddWordButton: View {
    @Environment(HoldToSpeak.self) private var hold: HoldToSpeak?
    let action: () -> Void

    var body: some View {
        Button("Add a Word", systemImage: "plus") {
            if hold?.wasHeld != true { action() }
        }
    }
}

/// A tab's name and symbol, the symbol in line, and solid for the one showing. The system draws them all solid and gives
/// the one showing the accent colour; black being this app's, the three were as black as each other, a pale grey capsule
/// alone telling them apart (user, 2026-12-25: "这三个 tab 怎么都是黑色的？在选中和没选中状态下都是黑色的"; of five ways
/// tried: "我其实喜欢第五种方案"). Ask AI's star comes solid only, so its pair is our own (`ask`, tools/ask_symbol.py: "那个
/// AI 的话，它还是实心的").
private struct TabLabel: View {
    let name: LocalizedStringKey
    let icon: Image
    let showing: Bool

    var body: some View {
        Label { Text(name) } icon: { icon }
            .environment(\.symbolVariants, showing ? .fill : .none)
    }
}

/// What the wall's More offers: the wall as a list or as cards first, as Notes and Files offer theirs; picking cards; and
/// Settings.
struct WallMenu: View {
    var asList: Bool
    var empty: Bool
    var turn: () -> Void
    var select: () -> Void
    var settings: () -> Void
    /// Over what can be done with a word (`HomeView.more`): a row of three symbols, as Notes sets such in its own, for
    /// the menu to stay a short one.
    var asRow = false

    var body: some View {
        if asRow {
            ControlGroup {
                Button(asList ? "Cards" : "List", systemImage: symbol, action: turn)
                picking
                settingsButton
            }
        } else {
            Section { Button(asList ? "View as Cards" : "View as List", systemImage: symbol, action: turn) }
            picking
            settingsButton
        }
    }

    private var symbol: String { asList ? "square.grid.2x2" : "list.bullet" }

    private var picking: some View {
        Button("Select", systemImage: "checkmark.circle", action: select).disabled(empty)
    }

    private var settingsButton: some View {
        Button("Settings", systemImage: "gearshape", action: settings)
    }
}

/// Sets `columnEdge` from the system's own word on where its bars are (`toolbarVerticalEdge`, iOS 27.1): down the side of
/// iPhone Duo's cover screen, and of its inner one held on its side. The system's own on both, tabs and all: with them
/// turned across the inner screen, after Siri's, and tabs of the app's own drawn down its side, review's three buttons lay
/// in a row over the card and the conversation's trash was elsewhere (user, 2026-12-25: "原来那竖着放挺好的", "本来也是放在
/// 右边放的好好的", "你换成了自己的实现方式，都不是官方的了，太可怕了").
struct ReadsVerticalBar: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 27.1, *) {
            content.modifier(VerticalBarReader())
        } else {
            content
        }
    }
}

@available(iOS 27.1, *)
private struct VerticalBarReader: ViewModifier {
    @Environment(\.toolbarVerticalEdge) private var edge
    /// Whether Add a Word waits for a keyboard on the screen to set off down before it comes into the column, the column
    /// itself having come while that was up: a button put there under a keyboard isn't drawn, and still isn't once the
    /// keyboard has gone. iPhone Duo closed with the field out, or in a word's conversation, the wall was left without
    /// one (found 2026-12-25).
    @State private var addWaits = true

    private var column: HorizontalEdge? {
        #if DEBUG
        if Self.asPhone { return nil }
        #endif
        return edge
    }
    private var keyboard: KeyboardPresence { .shared }
    #if DEBUG
    /// `-asPhone YES`: iPhone Duo's cover without its column, the app as on any other iPhone.
    private static var asPhone: Bool { UserDefaults.standard.bool(forKey: "asPhone") }
    #endif

    func body(content: Content) -> some View {
        content
            #if DEBUG
            .toolbarVerticalBehavior(Self.asPhone ? .disabled : .automatic)
            #endif
            .environment(\.columnEdge, column)
            .environment(\.addInColumn, column != nil && !(addWaits && keyboard.isUp))
            .onChange(of: column) { _, column in
                if column == nil { addWaits = true }
            }
            // A moment later: as the phone is closed, the system takes the keyboard down and brings it up again.
            .task(id: column != nil && !keyboard.isUp) {
                guard column != nil, !keyboard.isUp, (try? await Task.sleep(for: .seconds(0.5))) != nil else { return }
                addWaits = false
            }
    }
}

/// The wall of word cards, with one long input bar at the bottom that turns anything typed into a card.
struct HomeView: View {
    typealias Order = WallOrder

    @Environment(\.modelContext) private var context
    @Query(sort: \Word.createdAt, order: .reverse) private var words: [Word]

    @State private var path: [Word] = []
    /// The card a finger is on, outside picking: the only one taking a touch meanwhile.
    @State private var cardPress = CardPress()
    @State private var input = ""
    /// Turns what is typed into cards, and takes up those whose entries didn't come.
    @State private var wallAdding = WallAdding()
    /// Set in Settings, and kept.
    @AppStorage(Order.storageKey) private var order: Order = .newest
    /// Whether the wall is a list rather than cards, from its menu, and kept (user, 2026-10-18: "首页都是卡片嘛，我们最好
    /// 是不是要再做一个list view").
    @AppStorage("viewAsList") private var asList = false
    /// Whether this is the app's first launch here, read before anything marks it otherwise; and the syncing with
    /// iCloud, which the sample words wait for.
    @State private var firstLaunch = SampleWords.isFirstLaunch
    /// How far the keyboard reaches above the home indicator, while the wall makes room for it (`BarRoom`); whether a
    /// finger or a glide is moving the wall, and whether a finger is on it; and whether the keyboard is going.
    @State private var keyboard = KeyboardRoom()
    @State private var wallMoving = false
    @State private var wallTouched = false
    @State private var keyboardGoing = false
    /// The wall's UIKit scroll view, and where it is to stand: at a word's card from the first, with the app started by
    /// that word's widget.
    @State private var wallScroll = WallScroll(at: Launch.link?.word)
    /// Where the navigation bar ends, for the empty wall to sit centred under it.
    @State private var wallTop: CGFloat = 0
    private let cloudSync = CloudSync.shared
    @State private var showingSettings = false
    @State private var showingReview = false
    @State private var showingAI = false
    /// The card to scroll into view next.
    @State private var revealTarget: UUID?
    /// Cards on their way out, fading where they stand before the wall closes the gap.
    @State private var leaving: Set<UUID> = []
    /// Cards taken off the wall whose words are not yet deleted: the others are closing the gaps, or the menu one was
    /// deleted from dissolves its copy of the card, which still shows the word.
    @State private var removed: Set<UUID> = []
    /// A card the wall has just shown for what was typed, given one gentle press so the eye finds it.
    @State private var nudged: UUID?
    /// Whether the bar is asking to delete the picked cards: its trash opened into the question.
    @State private var confirmingDelete = false
    /// While the wall is picking cards to delete together, the cards picked so far; nil otherwise.
    @State private var selection: Set<UUID>?
    /// A slide across the cards in progress: the card it started on, whether it picks or puts back, and what was
    /// picked before it.
    @State private var sliding: Slide?

    private struct Slide {
        var anchor: Int
        var picks: Bool
        var before: Set<UUID>
    }
    @Namespace private var zoom
    /// With room to spare (iPhone Duo opened, its inner screen), the word whose page stands beside the wall, one more
    /// level shown at once, as Mail shows a message beside its list: Apple's own advice for the inner screen, rather
    /// than the wall stretched to it, two cards filling it (user, 2026-10-31: "按照你推荐的来吧"). Nil for the wall's
    /// first word, until another is picked; or the word whose widget the app is started by, before which the first one's
    /// page was seen (found 2026-12-25).
    @State private var besideID: UUID? = Launch.link?.word
    /// The word showing on a page opened over the wall, kept for the phone being opened (`besideID` then), and kept
    /// where setting it redraws nothing: kept in `besideID` as the page appeared, it redrew the wall just as the card
    /// began to zoom open, and on the phone the zoom stopped where it started, the page's buttons along the foot of the
    /// wall and the tabs gone (user, 2026-10-31: "进入卡片页面再回来的时候tab会暂时消失，而且底部有奇怪的按钮").
    @State private var reading = Reading()
    /// A word's page covering the screen, tabs and all, where the app has tabs and no room beside the wall (`wordsPage`).
    @State private var covering: Word?
    /// The card that page zooms out of and closes back into: the word it shows, as it is turned (`ZoomsFromWall`).
    @State private var zooming = Zooming()
    /// Whether the word's conversation covers its page, for the page over the wall; and the word whose conversation was
    /// opened from the page beside it. Kept here for it to go on as the phone is opened or closed (`movePage`).
    @State private var chatOver = false
    @State private var asking: Word?
    /// The deck Ask AI handed over that is reviewed over the tabs. Kept here, as a word's page is (`covering`), for it to
    /// go on as the phone is opened or closed: whatever covers the screen hangs outside the tabs.
    @State private var dealt: Chat.Deck?
    /// What a widget leads to, once what covers the tabs has gone (`showTabs`).
    @State private var leadsTo: URL?

    final class Reading {
        var id: UUID?
    }

    /// Watched by the cover and the cards' stand-ins alone (`ZoomsFromWall`, `ZoomStandIns`), so turning the page redraws
    /// nothing but the zoom's source.
    @Observable final class Zooming {
        var id: UUID?
        /// The word and those on either side of it, which the page may be turned to: each has a stand-in.
        var near: [UUID] = []
    }
    /// The width of the window.
    @State private var width: CGFloat = 0
    @Environment(\.horizontalSizeClass) private var widthClass
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.verticalBar) private var verticalBar
    @Environment(\.columnEdge) private var columnEdge
    @Environment(\.addInColumn) private var addInColumn
    @Environment(\.scenePhase) private var scenePhase
    /// The layout the app last had on the screen, or first had if it hasn't been there yet (`layout`).
    @State private var shownLayout: Layout?
    /// The tab showing, with room for tabs (`tabbed`): review from the first, with the app started by the widget of its
    /// ring. Gone to as the app came up, review grew out of the corner of the screen, in the system's own animation, the
    /// wall there for a moment before it (found 2026-12-25).
    @State private var place: Place = Launch.link?.host() == "review" ? .review : .words
    /// With the bars down the side, whether the field is out, called up by Add a Word there: it is the field alone,
    /// over the keyboard, as Settings' search comes out of its button there, and goes back into it once put away empty.
    @State private var adding = false
    /// Each Add a Word: the field takes the keyboard at each (`InputBar.summons`).
    @State private var summons = 0
    /// `summons` as the keyboard last set off down, and when that was: Add a Word tapped again as it went brings it back
    /// up, and the field stays.
    @State private var keyboardWent = (summons: 0, at: Date.distantPast)
    /// Where Add a Word stands on the screen when it is beside the tabs along its foot.
    @State private var footCircle: CGRect?
    /// Add a Word held down, to speak (`AddWordHold`).
    @State private var hold = HoldToSpeak()
    /// The word looked up in the system's dictionary, and what stands before AI, from the wall's More (`more`).
    @State private var lookingUp: Word?
    @State private var moreGate: AIGate?
    @State private var reports = Reports()

    private var visibleWords: [Word] {
        // No pinning (dropped 2026-10-06): a new card always enters at the top, and the wall moves the same way each time.
        // Newest first is the query's own order. Sorted again, and filtered for nothing, on every redraw of the wall,
        // the words took ~10 ms of the phone's main thread each time (2026-10-09), more than a frame's budget.
        let shown = removed.isEmpty ? words : words.filter { !removed.contains($0.id) }
        #if DEBUG
        // `-emptyWall YES`: the wall as it is with no cards, the words left alone. `-wallLimit <n>`: its first n cards.
        if UserDefaults.standard.bool(forKey: "emptyWall") { return [] }
        let limit = UserDefaults.standard.integer(forKey: "wallLimit")
        if limit > 0 { return Array(shown.prefix(limit)) }
        #endif
        switch order {
        case .newest: return shown
        case .oldest: return shown.reversed()
        case .alphabetical:
            return shown.sorted { $0.text.localizedCaseInsensitiveCompare($1.text) == .orderedAscending }
        }
    }

    var body: some View {
        let shown = visibleWords
        Group {
            if tabbed {
                TabView(selection: Binding(get: { place }, set: go(to:))) {
                    Tab(value: Place.words) {
                        wordsPage(shown)
                    } label: {
                        TabLabel(name: "Words", icon: Image(systemName: "square.grid.2x2"), showing: place == .words)
                    }
                    Tab(value: Place.review) {
                        ReviewView()
                            .environment(\.asTab, true)
                            .environment(\.addWord, addWord)
                    } label: {
                        TabLabel(name: "Review", icon: Image(systemName: "rectangle.stack"), showing: place == .review)
                    }
                    Tab(value: Place.ai) {
                        ChatView(topic: .wall)
                            .environment(\.asTab, true)
                            .environment(\.addWord, addWord)
                            .environment(\.openDeck, { dealt = $0 })
                    } label: {
                        TabLabel(name: "Ask AI", icon: Image(.ask), showing: place == .ai)
                    }
                }
                // With the tabs along the foot of the screen (iPhone Duo's inner screen held upright), Add a Word is a
                // round glass button of its own beside them, apart from the tabs as it is over them down the side (user,
                // 2026-10-31: "加号应该是独立在整个tab之外…不跟tab连在一起"): the ＋ each tab puts in its bottom bar
                // stood hidden behind the tab bar there, and the app had no Add a Word at all (2026-12-16). As a
                // search-role tab, the system set it inside the tabs' capsule at this width.
                // Across the whole screen, measured from its edges: set on the button alone, ignoring the safe area
                // kept it inside it, 33 pt above the tabs' middle.
                .overlay {
                    if !verticalBar, !fieldForTabs, covering == nil, selection == nil {
                        ZStack(alignment: .bottomTrailing) {
                            Color.clear
                            AddWordButton(action: addWord)
                                .buttonStyle(FootCircle(hold: hold))
                                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { footCircle = $0 }
                                .onDisappear { footCircle = nil }
                                .padding(.trailing, WallMetrics.footCircleSide)
                                .padding(.bottom, WallMetrics.footCircleBottom)
                        }
                        .ignoresSafeArea()
                        .transition(.opacity)
                    }
                }
            } else {
                wordsPage(shown)
            }
        }
        // The window's width, measured round all of it. Measured in the words page, it stayed the cover's while Ask AI
        // was showing as iPhone Duo was opened, and Ask AI had the inner screen to itself, the tabs along its foot, as on
        // one held upright (found 2026-12-25).
        .onGeometryChange(for: CGFloat.self) {
            $0.size.width + $0.safeAreaInsets.leading + $0.safeAreaInsets.trailing
        } action: {
            // The first the app hears of another room, the wall still where it stood. Asked where that was once its own
            // width had changed, iPhone Duo turned upright, the system had laid it out in between: from its end it came to
            // stand a row short of it, the last word out of sight (found 2026-12-25).
            wallScroll.keepPlace()
            width = $0
        }
        .overlay { ZoomStandIns(zooming: zooming, zoom: zoom) }
        .modifier(AddWordHold(hold: hold, circle: footCircle, covered: overTabs, add: add(said:)))
        // What the app has on the screen, kept for the background (`layout`); launched in the background, the first.
        .onChange(of: screenLayout, initial: true) { _, layout in
            if scenePhase != .background && !losingTabs || shownLayout == nil { shownLayout = layout }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .background, !losingTabs { shownLayout = screenLayout }
            if phase != .active { deleteRemoved() }
        }
        .task(id: losingTabs && scenePhase != .background) {
            guard losingTabs, scenePhase != .background, (try? await Task.sleep(for: .seconds(0.5))) != nil else { return }
            shownLayout = screenLayout
        }
        // Anything that covers the wall puts the keyboard away: a card's page, review, settings. The field keeps the
        // keyboard through Return, so it no longer goes when the field goes out of sight (user, 2026-10-07: "我怎么从
        // 这个二级页面返回到这个一级页面呢？…那个键盘还竖在那儿呢").
        .onChange(of: covered) { _, covered in
            if covered { UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil) }
        }
        // A key entered, or points bought: the cards that waited for them are taken up.
        .sheet(isPresented: $showingSettings, onDismiss: WallAdding.takeUpAll) {
            SettingsView()
        }
        // What stands between a new word and AI: agreeing to it, points, or a key. What was typed stays in the field.
        .sheet(item: $wallAdding.gate, onDismiss: WallAdding.takeUpAll) { gate in
            AIGateSheet(gate: gate) { if wallAdding.waitsInField { submit() } }
        }
        .sheet(item: $moreGate, onDismiss: WallAdding.takeUpAll) { AIGateSheet(gate: $0) }
        .sheet(item: $lookingUp) { SystemDictionaryView(term: $0.text).ignoresSafeArea() }
        .modifier(AsksToReport(reports: reports))
        .fullScreenCover(isPresented: $showingReview) {
            ReviewView()
                .modifier(ReadsVerticalBar())
        }
        // The whole screen, as a page of its own ("应该是直接做成全屏的").
        .fullScreenCover(isPresented: $showingAI) {
            ChatView(topic: .wall)
                .modifier(ReadsVerticalBar())
        }
        // Opened or closed (iPhone Duo): a page open over the wall stands beside it once there is room, and a page
        // picked beside the wall goes over it once there isn't, so the reading goes on where it was.
        // At once, with no push or pop to watch: the screen is turning anyway. Popped with its zoom as the phone opened,
        // the page opened on the cover stayed over the wall, the stack keeping it, as well as standing beside it (user,
        // 2026-10-31: "左右都是这张卡片"). The page beside is the word that was showing (`onCurrent`), not only the one
        // opened.
        //
        // Not under a conversation: it stays as it is, what was typed in it with it, and the page under it moves once it
        // closes.
        //
        // This and what covers the screen hang here, outside the tabs. On the wall inside them, a page open as the phone
        // was opened was brought up a second time in the middle of the turn, and it and everything after it lay on its
        // side (2026-12-22, `losingTabs`).
        .onChange(of: beside) { _, beside in
            guard !chatOver, asking == nil else { return }
            if beside {
                // In an update of its own: in this one, with all else the turning changes, "without animation" was lost,
                // and the page was seen going back into its card, over the wall with that same page beside it (found
                // 2026-12-25).
                Task { if hasRoomBeside { movePage(beside: true) } }
            } else if !tabbed || place == .words && !adding {
                // Closed on another tab, that tab stays: the page beside the wall doesn't come over review. Nor over the
                // field while it is out: turned upright or closed halfway through a word, the phone had the page of the
                // one before it over the field, and the keyboard gone (found 2026-12-25).
                movePage(beside: false)
            }
        }
        .onChange(of: besideID) { _, id in reading.id = id }
        // A word deleted on another device takes its page with it: at once, there being no card left for it to close into
        // (`stand`).
        .onChange(of: words.count) {
            let gone = { (id: UUID?) in id != nil && !words.contains { $0.id == id } }
            withoutAnimation {
                if gone(asking?.id) { asking = nil }
                guard covering != nil || !path.isEmpty, gone(reading.id) else { return }
                chatOver = false
                covering = nil
                path = []
            }
        }
        .fullScreenCover(item: Binding(get: { asking }, set: { word in
            // Closed up since, its page comes over the wall next: at once, rather than after the wall has been seen.
            if word == nil, !hasRoomBeside { withoutAnimation { asking = nil } } else { asking = word }
        }), onDismiss: {
            if leadsTo != nil { return showTabs() }
            // Not over review, which a widget may have closed it for (`open`).
            if !hasRoomBeside, place == .words, !showingReview { movePage(beside: false) }
        }) { word in
            ChatView(topic: .word(word))
                .modifier(ReadsVerticalBar())
        }
        // With tabs (iPhone Duo's cover), a word's page opened over the whole screen, tabs and all, as a page a level
        // down covers the one it was opened from, out of its card and back into it, as review opens its own (user,
        // 2026-11-01: "二级页面会把上一级页面给覆盖"). Pushed onto the wall instead, the tabs had to be hidden for it and
        // shown again after, and on the phone they came back late, or not at all, or with the page's buttons left on
        // the wall.
        .fullScreenCover(item: $covering, onDismiss: {
            chatOver = false
            showTabs()
        }) { word in
            pageOverWall(word)
        }
        .modifier(DeckReview(deck: $dealt, onDismiss: showTabs))
        // The sample words, for a new wall, once what the user's iCloud holds has been looked at.
        .onChange(of: cloudSync.looked, initial: true) {
            guard cloudSync.looked, firstLaunch else { return }
            firstLaunch = false
            SampleWords.insertIntoEmptyWall(context)
        }
        .task {
            KeyboardWarmup.run()
            UprightWindow.keep()
            SampleWords.refreshEntriesOnce(in: context)
            SampleWords.refreshImagesOnce(in: context)
            ImageMaintenance.trimStoredImagesOnce(in: context)
            ImageMaintenance.removeUnnamedPhotosOnce(in: context)
            // Every written card's headword gets its voice ahead of any tap (cards still waiting for AI show the
            // user's own words, which are not read).
            // (By whether a card has an entry at all: decoding every card's entry to ask took 11 ms of the launch.)
            Speech.shared.prepare(all: words.filter { $0.entryData != nil }.map(\.text))
            wallAdding.stage = WallAdding.Stage(reveal: bring(_:), show: show(_:),
                                                remove: { remove([$0], after: .zero) }, isOpen: isOpen(_:))
            WallAdding.follow = follow(from:to:)
            wallAdding.keep(in: context)
            WallAdding.takeUpAll()
            await Points.shared.refresh()
            await debugLaunch()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            keyboardWent = (summons, .now)
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidHideNotification)) { _ in
            putAwayField()
        }
        // Given up with no keyboard on the screen to go with.
        .onChange(of: KeyboardPresence.shared.isEnding) { _, ending in
            guard ending else { return }
            keyboardWent = (summons, .now)
            putAwayField()
        }
        // The conversations opened from the wall and from its cards' pages put the words their answers offer on it, as
        // if typed into its field.
        .environment(\.keepOnWall, { text in Task { await wallAdding.add(text, words: words, in: context) } })
        // A widget tapped: its word's page, or review.
        .onOpenURL(perform: open)
    }

    /// The wall, and beside it when there is room the page of the word picked on it, the two on one ground with nothing
    /// drawn between them, as Siri has its own wall beside a conversation there (user, 2026-12-25: "你看看人家 Siri"). Ask
    /// AI stood there too for a day, in the page's place: it has the screen to itself ("问 AI 的那个页面的话，你也不应该和…
    /// 左边的单词页放在一块儿吧").
    private func wordsPage(_ shown: [Word]) -> some View {
        let besideWord = beside ? shown.first { $0.id == besideID } ?? shown.first : nil
        // One stack for the wall and the page beside it, with one set of buttons for both, which stay where they are as
        // iPhone Duo is opened and closed. With a stack each, the buttons went from the one's bar to the other's: put there
        // under a keyboard, the phone closed with the field out, More wasn't drawn and never came back, and Add a Word left
        // an empty circle of glass at the foot of the wall (found 2026-12-25).
        return NavigationStack(path: $path) {
            HStack(spacing: 0) {
                wall(shown, besideWord: besideWord)
                    .frame(width: besideWord != nil ? WallMetrics.besidePage : nil)
                if let besideWord {
                    WordPager(word: besideWord, beside: true)
                        .modifier(StandsAtOnce())
                }
            }
            // Off the screen in the system's picture of the cover, as wide as ever.
            .padding(.leading, besideWord != nil ? WallMetrics.wall(beside: room) - WallMetrics.besidePage : 0)
            .frame(maxWidth: .infinity)
            // The More button sits in the navigation bar, where the word page has its own, so the two line up. The bar is
            // never hidden: hiding it on the wall and showing it on the word page made the page's content jump at the end
            // of the zoom, and lose its buttons after a back swipe let go halfway.
            .toolbar { wallButtons(on: besideWord, empty: shown.isEmpty) }
            .navigationDestination(for: Word.self) { word in
                // Deleted from its page: back to the wall first, onto the card (about 0.15 s), which then leaves after a
                // beat, so the eye has found it. Turned to another word, the wall behind keeps that word's card in view,
                // for the page to close into.
                // Out of its card, zoomed; out of a list's line, pushed, as lists open theirs: zoomed with no card to come
                // out of, it grew from the middle of the screen.
                // The word showing is the one to stand beside the wall if the phone is opened.
                WordPager(word: word, zoom: asList ? nil : zoom, neighbors: neighbors,
                          onShow: { revealTarget = $0.id },
                          onDelete: { deleted in
                              path.removeAll()
                              remove([deleted], after: .milliseconds(300))
                          },
                          onCurrent: shows, chat: chatOverPage)
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { _ in wallScroll.keepPlace() }
        // Called up beside a page, the field stands in the middle over the keyboard, across the wall and the page both;
        // with no keyboard on the screen, along the foot of the wall.
        .overlay {
            if beside, adding, selection == nil {
                KeyboardRidingBar(restingGap: WallMetrics.barInset - WallMetrics.homeIndicator,
                                  raisedGap: WallMetrics.barInsetOverKeyboard,
                                  // Over the keyboard, which takes no notice of the column down the side.
                                  reaches: fieldAtFoot ? nil : columnEdge,
                                  widest: fieldAtFoot ? WallMetrics.besidePage : WallMetrics.widestField,
                                  leads: fieldAtFoot,
                                  onTouch: { wallScroll.carrier?.carry() }) {
                    InputBar(text: $input, onSubmit: submit, onReview: openReview, onAI: openAI,
                             onBeginEditing: { wallScroll.carrier?.carry() }, alone: true,
                             restingInset: WallMetrics.besideMargin, summons: summons)
                }
                .ignoresSafeArea()
                // Gone at once once put away: it faded as the keyboard went down (`InputBar.alone`), and lingering for a
                // fade of its own, the field took the keyboard again on its way out.
                .transition(.identity)
            }
        }
        .animation(.smooth(duration: 0.3), value: adding)
    }

    /// A word's page over the wall (`covering`). The zoom is set on the cover itself, as review sets its own: set on the
    /// page inside it, the page came up from the foot of the screen and only closed into its card.
    private func pageOverWall(_ word: Word) -> some View {
        NavigationStack {
            WordPager(word: word, neighbors: neighbors,
                      onShow: { revealTarget = $0.id },
                      onDelete: { deleted in
                          covering = nil
                          remove([deleted], after: .milliseconds(300))
                      },
                      onCurrent: shows, onBack: { covering = nil }, chat: chatOverPage)
                .modifier(StandsAtOnce())
        }
        .modifier(ZoomsFromWall(zooming: zooming, zoom: asList ? nil : zoom))
        .modifier(ReadsVerticalBar())
    }

    /// The conversation over the page that is over the wall. Closed with room beside the wall, the phone opened since, it
    /// takes that page with it, sliding away off the wall and the page beside.
    private var chatOverPage: Binding<Bool> {
        Binding(get: { chatOver }, set: { open in
            guard !open, hasRoomBeside else { return chatOver = open }
            if covering == nil { chatOver = false }
            movePage(beside: true, animated: true)
        })
    }

    /// The page open over the wall goes beside it, or the one picked beside it goes over it.
    private func movePage(beside: Bool, animated: Bool = false) {
        var transaction = Transaction()
        transaction.disablesAnimations = !animated
        withTransaction(transaction) {
            if beside {
                if let id = reading.id {
                    besideID = id
                    // Its card in sight beside it. As far down as it had been, the wall was cut across that card, or past
                    // it: held upright it has more on the screen (found 2026-12-25). With no page open it stays where
                    // it was.
                    if covering != nil || !path.isEmpty { stand(at: id) }
                }
                path = []
                covering = nil
            } else if let word = words.first(where: { $0.id == besideID }) {
                openOverWall(word)
                // Wherever the wall had been scrolled to beside it.
                stand(at: word.id)
            }
        }
    }

    private func withoutAnimation(_ change: () -> Void) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction, change)
    }

    /// A word's page over the wall: covering the screen where the app has tabs, pushed onto the wall where it hasn't.
    private func openOverWall(_ word: Word) {
        chatOver = false
        zooming.id = word.id
        zooming.near = [word.id]
        if tabbed { covering = word } else { path = [word] }
    }

    /// The page over the wall shows a word, opened or turned to: the one to stand beside the wall if the phone is opened,
    /// and whose card the page closes into.
    private func shows(_ word: Word) {
        reading.id = word.id
        zooming.id = word.id
        let (previous, next) = neighbors(of: word)
        zooming.near = [previous, word, next].compactMap { $0?.id }
    }

    /// The wall goes to the card of the word whose page is over it, at once, for the page to close back into: one opened
    /// from anywhere but its card, by a widget or as iPhone Duo is closed; or to that of the page that comes to stand
    /// beside it; and stays there while the room for the wall changes. With the card off the screen the system closes the
    /// page by shrinking the wall behind it, and iPhone Duo's column of bars, no longer at the edge of the screen for that
    /// moment, lay down along the wall's top and foot and stayed there, without Add a Word (found 2026-12-25).
    private func stand(at id: UUID) {
        // Not on to the card of a word the page had been turned to before, which the wall, out of the window under a page
        // pushed onto it, had still to go to.
        revealTarget = nil
        wallScroll.keepPlace(.card(id))
        standWhereKept()
    }

    /// The app's tabs where there is room for them (`tabbed`): the wall, review and Ask AI, and Add a Word at the end of
    /// them, which brings the field out over the wall rather than being a page.
    enum Place: Hashable {
        case words, review, ai
    }

    /// With room for a tab bar, as on iPhone Duo (its bars down the side, or along the foot of its inner screen held
    /// upright): the wall, review and Ask AI are tabs, switched between, and Add a Word stands at the end of them,
    /// rather than the bar along the foot of a phone's screen, with review and Ask AI covering the wall (user,
    /// 2026-10-31: "毕竟现在不需要在底下放一个那么大的一个bar了…弄一个这个tab view…在这个卡片页啊、背单词啊、AI之间三个
    /// 页面之间切换…最下面的话，弄一个加号…之前不这么做，是因为在正常的…机上…我们希望在底下是…一个很横过来的bar").
    private var tabbed: Bool { layout.tabbed }

    /// Goes to a tab, putting the field away if it was out over the wall.
    private func go(to new: Place) {
        #if DEBUG
        FrameMeter.running?.mark("tab \(new)")
        #endif
        if new != .words {
            KeyboardPresence.shared.isFieldOut = false
            adding = false
            deleteRemoved()
        }
        place = new
    }

    /// Add a Word, where the app has tabs: the wall's tab, with the field out over it, coming up with the keyboard as
    /// the tabs go, in one movement. Each in its own time (the tabs gone in a frame, an empty glass circle for half a
    /// second before its ✕, then the keyboard, and the field last of all), it read as four things happening one after
    /// another (user, 2026-10-31: "这个动画做得一点也不好").
    private func addWord() {
        KeyboardPresence.shared.isFieldOut = true
        withAnimation(.smooth(duration: 0.35)) {
            place = .words
            adding = true
        }
        summons += 1
    }

    private func openReview() {
        deleteRemoved()
        if tabbed { go(to: .review) } else { showingReview = true }
    }

    /// What covers the tabs gone, a page, a conversation or a deck, what a widget leads to comes. Switched while still
    /// covered, the tabs came back along the foot of iPhone Duo's cover, and the bars' buttons along its top, and stayed
    /// there (2026-12-22).
    private func showTabs() {
        guard let url = leadsTo, covering == nil, asking == nil, dealt == nil else { return }
        leadsTo = nil
        open(url)
    }

    private func openAI() {
        if tabbed { go(to: .ai) } else { showingAI = true }
    }

    /// How many bars stand at the foot of the wall, one over another, for the cards to end above (`BarRoom`): the tabs,
    /// or the field, or the field over the tabs; and none with the buttons down the side of the screen, when the cards go
    /// on down to the home indicator, but for the field with no keyboard on the screen to ride (over one, it has its room
    /// with the keyboard's). (The tabs along the foot of the inner screen held upright weren't counted, and lay over the
    /// last cards: 2026-12-25.)
    private var barsAtFoot: Int {
        if verticalBar { fieldAtFoot ? 1 : 0 } else { fieldAtFoot ? 2 : 1 }
    }

    /// Whether the field called up by Add a Word is out with no keyboard on the screen (`KeyboardPresence.isElsewhere`).
    private var fieldAtFoot: Bool { adding && KeyboardPresence.shared.isElsewhere }

    /// Whether it is there in the place of Add a Word, where that stands beside the tabs along the foot of the screen and
    /// comes back as it fades. A keyboard on the screen comes up over it instead, and shows it again as it goes.
    private var fieldForTabs: Bool { fieldAtFoot && !KeyboardPresence.shared.isEnding }

    /// The keyboard down, the field called up by Add a Word goes with it: after the keyboard, so the field rides down
    /// with it, fading (`InputBar.alone`), rather than vanishing as it sets off; and not before it has faded, a keyboard
    /// dragged down being gone as the finger lets go of it. What was typed stays for the next time.
    ///
    /// Not while it says something about its microphone, for which the keyboard goes by itself: the message went with the
    /// field, unseen, so that what couldn't be written down was gone without a word (found 2026-12-22).
    private func putAwayField() {
        Task {
            try? await Task.sleep(for: .seconds(max(keyboardWent.at.timeIntervalSinceNow + 0.2, 0)))
            let keyboard = KeyboardPresence.shared
            if !SummonedField.isTypedInto, summons == keyboardWent.summons, Dictation.shared.telling == nil {
                keyboard.isFieldOut = false
                adding = false
            }
            if keyboard.isEnding { keyboard.end() }
        }
    }

    /// Whether a word's page stands beside the wall rather than over it: at a regular width, iPhone Duo's inner screen.
    /// The cover screen and other iPhones open it over the wall, out of its card.
    private var beside: Bool { layout.beside }

    /// The same, read when it is asked: `beside` stays as it was when a closure that reads it was made.
    private var hasRoomBeside: Bool { shownLayout?.beside == true }

    /// Whether the app has tabs (`tabbed`) and a page beside the wall (`beside`).
    private struct Layout: Equatable {
        var tabbed: Bool
        var beside: Bool
    }

    /// The layout the screen gives the app.
    private var screenLayout: Layout {
        // Beside the wall only with room for both: iPhone Duo's inner screen on its side (951 pt). Held upright it is
        // 669 pt across, a regular width all the same, and a page beside the wall there had 329 pt, narrower than any
        // iPhone's, the wall's cards smaller than a phone's: there the wall takes the screen, three cards a row, and a
        // page covers it as on the cover screen, the way a split view keeps to one column on an iPad held upright.
        Layout(tabbed: verticalBar || widthClass == .regular,
               beside: widthClass == .regular && room >= WallMetrics.besideWidth)
    }

    /// The window's width; before it has been measured, the scene's, so the first frame is laid out as the rest will be.
    private var room: CGFloat {
        guard width == 0 else { return width }
        return UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.effectiveGeometry.coordinateSpace.bounds.width }.max() ?? 0
    }

    /// The screen's layout, and in the background the one the app last had on the screen. Gone there from iPhone Duo's
    /// inner screen, the app is laid out again at the cover's size for the system's picture of it there, then back at its
    /// own. Taken as the phone being closed and opened again, that moved the page onto the wall and back, and turned the
    /// wall's bar down the side and across again, which the window keeps for all its bars: the app came back with its
    /// tabs along the foot of the screen, until touched (user, 2026-10-31: "回到主屏幕再返回这个App的时候…Tab…变到了整个页面
    /// 的正下方去了"). Closed or opened while away, the app takes the new layout as it comes back, before it is seen: kept
    /// until the app was active, the inner screen's layout stood squeezed onto the cover for half a second (found
    /// 2026-12-25).
    private var layout: Layout {
        scenePhase != .background && !losingTabs ? screenLayout : shownLayout ?? screenLayout
    }

    /// Whether the screen has just stopped having room for tabs: they stay for half a second, to see if it goes on. As
    /// iPhone Duo is opened, its bars leave the side about 0.15 s before the window widens, and the app, taken for a
    /// phone's in between, lost its tabs and all in them and made them again: the wall's place, review's cards, and a
    /// page or a conversation over them, brought up a second time as the window turned, after which it lay on its side
    /// and no card opened any more (2026-12-22).
    private var losingTabs: Bool { shownLayout?.tabbed == true && !screenLayout.tabbed }

    /// The wall: its cards or its list, the word whose page stands beside it, if one does, ringed.
    private func wall(_ shown: [Word], besideWord: Word?) -> some View {
        // With no words there is no page to stand there: the wall has the screen, and its bar, to itself.
        let paired = besideWord != nil
        // Where Siri's two columns of cards begin one lower than the other on iPhone Duo. Level on other iPhones, under a
        // bar of their own (the user's choice, 2026-10-05).
        let staggers = paired || verticalBar
        return ScrollViewReader { proxy in
            ScrollView {
                Group {
                    if asList {
                        VStack(alignment: .leading, spacing: 0) {
                            if verticalBar { ListName(title: Self.listTitle, beside: paired) }
                            wordList(shown, besideWord: besideWord)
                        }
                        .id(Self.allWords)
                        .padding(.bottom, 16)
                        .transition(.opacity)
                    } else {
                        CardGrid(items: shown, spacing: WallMetrics.gap, stagger: staggers ? WallMetrics.stagger : 0,
                                 leaving: leaving, dealing: wallAdding.dealing, nudged: nudged,
                                 selection: selection, onSlide: slide(_:)) { word, cardWidth, selected in
                            // A tap opens the card, or while the wall is picking cards, picks it or puts it back. One card
                            // opens at a time: a second finger's card, let go of after, opened a page over the first.
                            Button {
                                if selected != nil { toggle(word) } else { open(word, paired: paired) }
                            } label: {
                                WordCard(word: word, picked: word.id == besideWord?.id && selected == nil)
                                    .matchedTransitionSource(id: word.id, in: zoom) { source in
                                        // Tell the zoom where it lands: the card's own shape and colour,
                                        // so it doesn't shrink into a square and snap at the end.
                                        source
                                            .background(Color(.secondarySystemGroupedBackground))
                                            .clipShape(RoundedRectangle(cornerRadius: cardWidth * CardMetrics.radiusRatio, style: .continuous))
                                            .shadow(color: CardRim.shadow(in: colorScheme), radius: 8, y: 3)
                                    }
                                    .overlay(alignment: .bottomTrailing) {
                                        if let selected {
                                            SelectionCheck(selected: selected, scale: cardWidth / CardMetrics.baseWidth)
                                                .transition(.blurReplace)
                                        }
                                    }
                            }
                            .buttonStyle(CardPressStyle { pressed in
                                if selected == nil { cardPress.press(word.id, pressed) }
                            })
                            .modifier(CardPressLock(press: cardPress, id: word.id, picking: selected != nil))
                            .accessibilityAddTraits(selected == true ? .isSelected : [])
                            // The long-press preview keeps the card's own corners instead of the system's default
                            // smaller ones.
                            .contentShape(.contextMenuPreview, CardShape())
                            // Lifted as a card of its own rather than the card itself, so when Delete takes the card
                            // off the wall, the lifted one still shows the word as it dissolves: lifting the card
                            // itself, the lifted copy went blank the moment the card left.
                            .contextMenu {
                                // Nothing while picking cards: a long press does nothing then.
                                if selected == nil { menu(for: word) }
                            } preview: {
                                WordCard(word: word)
                                    .frame(width: cardWidth, height: cardWidth / CardMetrics.aspect)
                            }
                        }
                        .id(Self.allWords)
                        .padding(.leading, paired ? WallMetrics.besideMargin
                                 : columnEdge == .leading ? WallMetrics.towardColumn : WallMetrics.margin)
                        .padding(.trailing, paired ? WallMetrics.besideMargin
                                 : columnEdge == .trailing ? WallMetrics.towardColumn : WallMetrics.margin)
                        .padding(.top, paired ? WallMetrics.besideMargin : 3)
                        .padding(.bottom, 16)
                        .transition(.opacity)
                    }
                }
                .background { ScrollViewProbe { wallScroll.found($0) } }
            }
            // A scroll view of its own for each, made as the wall turns from the one to the other: the list's name
            // stands large over the list only in one made under it (`turnWall`). Turned in the one there was, the name
            // stood over the list's first words, as the list didn't move down under it.
            .id(asList)
            .transition(.opacity)
            // Beside a page, from the very top of the screen, its margin the same there as at the side: the stack keeps 24 pt
            // free over whatever is in it, its buttons being down the side of the screen.
            .ignoresSafeArea(.container, edges: paired ? .top : [])
            // Laid out for another room, it stands where it stood (`WallScroll.kept`): at once, as the app, started by a
            // word's widget, is drawn before anything else is done, the wall at its top for a moment; and again once
            // the frame is done, as of three rooms in one frame SwiftUI tells of the first two, and turned back from
            // upright, iPhone Duo had its wall a quarter of its words too far down. Never moved there by SwiftUI's
            // `scrollTo`: that comes in a later turn of its own, and took a list from the line of the word being read
            // back to where the list had stood (all found 2026-12-25).
            .onScrollGeometryChange(for: CGSize.self) {
                CGSize(width: $0.contentSize.width, height: $0.contentSize.height - $0.containerSize.height)
            } action: { _, _ in
                standWhereKept()
                DispatchQueue.main.async { standWhereKept() }
            }
            .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.top } action: { wallTop = $0 }
            .onChange(of: revealTarget) {
                guard let id = revealTarget else { return }
                revealTarget = nil
                reveal(id, with: proxy)
            }
        }
        // A light tick as each card is picked or put back, and as a card already on the wall is shown.
        .sensoryFeedback(.selection, trigger: selection) { old, new in old != nil && new != nil }
        .sensoryFeedback(.impact(weight: .light), trigger: nudged) { _, new in new != nil }
        .scrollEdgeEffectStyle(.soft, for: .top)
        // The wall makes its own room under its last cards: the home indicator's and the bar's (`BarRoom`), and the
        // keyboard's while it is up (`KeyboardRoom`), set when the keyboard says it is coming or has gone, never as
        // it moves. Left to SwiftUI, the wall was laid out again on every frame of a keyboard dragged by a finger,
        // and shook by up to 11 pt, then jumped as the keyboard let go (measured on the phone, 2026-10-09: "这是其他
        // 情况"); and even the home indicator's room, left to SwiftUI, changed as a dragged keyboard neared the
        // bottom, which threw a wall pulled past its top straight back up under the finger (measured in the
        // simulator: −378 to −116 in one frame).
        .safeAreaInset(edge: .bottom) {
            BarRoom(keyboard: keyboard, bars: barsAtFoot, field: verticalBar, under: staggers ? WallMetrics.staggerRoom : 0)
        }
        .padding(.bottom, staggers ? -WallMetrics.staggerRoom : 0)
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { note in
            // Not for another page's keyboard over the wall (Ask AI's, a word's question), which the wall would
            // otherwise be laid out again for, out of sight, just as that keyboard takes the main thread.
            guard !covered else { return }
            // At once: the room comes in under the keyboard, before it has moved.
            keyboardGoing = false
            keyboard.room = keyboardRoom(for: note)
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { note in
            keyboardGoing = true
            giveUpKeyboardRoom(alongKeyboard: note)
        }
        .scrollTargetBehavior(GlideTargetReader { wallScroll.carrier })
        .onScrollPhaseChange { old, phase in
            WallLog.note("phase \(old) -> \(phase)")
            wallMoving = phase != .idle
            wallTouched = phase == .interacting
            if wallTouched {
                wallScroll.carrier?.drop()
                wallScroll.kept = nil
            }
            // Let go of as the keyboard goes down: on through the hold its putting away makes (`carryRelease`),
            // before the keyboard's room goes, to rest short of where the wall will end without it.
            if old == .interacting && !wallTouched, let scrollView = wallScroll.view {
                wallScroll.carrier?.carryRelease(end: endWithoutKeyboardRoom(scrollView))
            }
            if keyboardGoing { giveUpKeyboardRoom() }
        }
        // Dragged down into the keyboard, the wall takes the keyboard down with the finger, at its top too (user,
        // 2026-10-09: "卡片在顶部的时候，下滑的时候不跟手", when the keyboard waited there for the finger to let go).
        .scrollDismissesKeyboard(.interactively)
        // The gray runs on behind the keyboard. A plain colour background stops at the keyboard's top, and the
        // window's white then shows in the keyboard's rounded corners and through its glass. Beside a page, the page's
        // own white, as Siri's wall is there: grey, it was a panel of its own next to a sheet of paper. White with no
        // words yet too, for the first one's page to come in on.
        .background { Color(asList || beside ? .systemBackground : .systemGroupedBackground).ignoresSafeArea() }
        // A list has its name over it, as lists do, large until it is scrolled; the cards have none, as Siri's wall
        // (user, 2026-10-18: "顶部的话是不是要跟正常的toolbar一样要有这个名字啊，否则是头上空空的感觉").
        // With the bars down the side of the screen it is the list's own first line instead (`listName`).
        .navigationTitle(asList && !verticalBar ? Self.listTitle : "")
        .navigationBarTitleDisplayMode(asList && !verticalBar ? .large : .inline)
        // No room at the bottom but the wall's own (`BarRoom`), kept while picking cards, when the bar is gone, so the
        // wall doesn't move as picking starts and ends.
        .ignoresSafeArea(.all, edges: .bottom)
        // Our own bar rather than the system's bottom search field: this field adds, it never searches, and the
        // search field insisted on a magnifying glass, a clear button beside our ✕ and a Search return key.
        // While picking cards, nothing in its place: its buttons are at the top (`toolbar`). The bar rides the keyboard
        // itself (`KeyboardRidingBar`), not the safe area, which moves on a curve of its own and left the bar ahead
        // of the keys on the way up and behind them on the way down.
        // With no cards, the empty wall, centred between the navigation bar and the input bar, and carried with them
        // as the keyboard moves, in the keyboard's own animation (`fillsAbove`). Centred in the wall's own room, it
        // jumped by half the keyboard in one frame as the keyboard set off, the room coming in at once (user,
        // 2026-10-09: "在没有卡片时呼出addaword，空白placeholder会有诡异的弹跳"). It comes up as the last card goes
        // and gives way as the first one comes in.
        .overlay {
            if shown.isEmpty {
                KeyboardRidingBar(restingGap: WallMetrics.barInset - WallMetrics.homeIndicator + WallMetrics.barHeight
                                      + Self.emptyMargin,
                                  raisedGap: WallMetrics.barInsetOverKeyboard + WallMetrics.barHeight + Self.emptyMargin,
                                  fillsAbove: true, top: wallTop + Self.emptyMargin) {
                    EmptyWall(field: !tabbed)
                }
                .ignoresSafeArea()
                // Faded, not blurred in: around the container, `.blurReplace` or `.allowsHitTesting(false)` (it lets
                // every touch through anyway) left its keyboard guide 52 pt off the keyboard, and a further 34 until
                // the keyboard had come once (measured in the simulator), so the empty wall rested higher.
                .transition(.opacity)
            }
        }
        .animation(.smooth(duration: 0.5), value: shown.isEmpty)
        .overlay {
            if selection == nil, !tabbed || adding && !beside {
                // A gliding wall glides on through the keyboard's coming (`GlideCarrier`): taken over as the finger
                // comes down on the bar, so the glide is on the render server before the keyboard holds the main
                // thread (asked for only as the field took the keyboard, it got there after the hold), or then, if
                // the finger came down before the wall was let go of.
                // Over the tabs where they run along the foot, as Ask AI's field is; its Close in the column over the
                // keyboard only, the tabs being there otherwise.
                KeyboardRidingBar(restingGap: tabbed && !verticalBar ? ChatView.overTabBar
                                      : WallMetrics.barInset - WallMetrics.homeIndicator,
                                  raisedGap: WallMetrics.barInsetOverKeyboard,
                                  reaches: fieldAtFoot ? nil : columnEdge,
                                  widest: fieldAtFoot ? .infinity : WallMetrics.widestField,
                                  onTouch: { wallScroll.carrier?.carry() }) {
                    InputBar(text: $input, onSubmit: submit, onReview: openReview, onAI: openAI,
                             onBeginEditing: { wallScroll.carrier?.carry() }, alone: tabbed,
                             column: fieldAtFoot ? nil : columnEdge, summons: summons)
                }
                .ignoresSafeArea()
                // Alone, gone at once once put away, as beside a page (it has faded with the keyboard).
                .transition(tabbed ? .identity : .opacity)
            }
        }
        .animation(.smooth(duration: 0.3), value: adding)
        // What is being typed is asked about as soon as the typing pauses, so Return finds the answer in.
        .onChange(of: input) { wallAdding.typed(input) { words } }
    }

    /// Opens what a widget leads to (`cue://word/<id>`, `cue://review`), over whatever was open. All at once, the app only
    /// coming up: slid away in its own time, what was open was still going as the page came.
    private func open(_ url: URL) {
        guard url.scheme == "cue" else { return }
        withoutAnimation {
            showingAI = false
            showingSettings = false
            wallAdding.gate = nil
            selection = nil
        }
        // What covers the tabs goes first, and then this again (`showTabs`). A page closed into its card and the new one
        // opened after took a second and a half; and one turned to another word since stayed at that, the wall's page
        // being this one still.
        guard dealt == nil, asking == nil, covering == nil else {
            leadsTo = url
            return withoutAnimation {
                dealt = nil
                asking = nil
                covering = nil
            }
        }
        switch url.host() {
        case "review":
            withoutAnimation {
                path = []
                openReview()
            }
        case "word":
            guard let id = url.word, let word = words.first(where: { $0.id == id }) else { return }
            withoutAnimation {
                showingReview = false
                path = []
                if tabbed { place = .words }
                // The one to stand beside the wall, now or once the phone is seen to have been opened since.
                reading.id = id
                if beside { besideID = id }
            }
            // The wall first, and then the page out of its card, as from a tap on it: with both at once there was no
            // card yet to come out of. The page grew from the middle of the screen, the buttons down the side lying
            // along its foot meanwhile, and on other iPhones closed into the middle too, or onto the wall's top if
            // the app hadn't been running (found 2026-12-25). And not before the app has come up: laid out as it
            // did, the page grew from nothing in the system's own animation, a word cut off after its third letter.
            stand(at: id)
            Task {
                if UIWindow.shown?.windowScene?.activationState != .foregroundActive {
                    let comings = NotificationCenter.default.notifications(named: UIScene.didActivateNotification)
                    _ = await comings.first { _ in true }
                }
                try? await Task.sleep(for: .seconds(0.1))
                if !hasRoomBeside { openOverWall(word) }
            }
        default:
            break
        }
    }

    /// The keyboard's room under the wall's last cards (`BarRoom`): as far as the keyboard reaches above the home
    /// indicator.
    private func keyboardRoom(for note: Notification) -> CGFloat {
        max((UIWindow.shown?.keyboardHeight(note) ?? 0) - WallMetrics.homeIndicator, 0)
    }

    /// The keyboard is going: its room goes as soon as no finger is on the wall and the wall isn't pulled past its top,
    /// where a change of room threw it back up in one frame (measured in the simulator). Kept until the wall stood
    /// still, the room stayed in through a glide set off as the keyboard went, and a wall flung on to its end showed it
    /// there as an empty space under the last cards (user, 2026-10-09: "先把它抬起来，然后收回去，迅速滚到最底下的时候，
    /// 下面的话会有一大块白色的"). The last cards come down into the room if they stood over it: with the keyboard, in its
    /// own animation, from a still wall (the ✕, say; moved by SwiftUI, they stood still while the keyboard's going held
    /// the main thread); otherwise on a curve of their own.
    private func giveUpKeyboardRoom(alongKeyboard note: Notification? = nil) {
        guard keyboard.room != 0, !wallTouched, let scrollView = wallScroll.view,
              scrollView.contentOffset.y >= -scrollView.adjustedContentInset.top - 1 else { return }
        // Whether the wall stands so far down that its last cards come down into the room: read off the scroll view as
        // it is (kept as the wall scrolled, the answer was once left over from the room coming in, and the room went
        // in an animation, laying the wall out on every frame for 0.7 s).
        let end = endWithoutKeyboardRoom(scrollView)
        WallLog.note("give up room: near \(scrollView.contentOffset.y > end) moving \(wallMoving) note \(note != nil) "
                     + String(format: "offset %.1f end %.1f", scrollView.contentOffset.y, end))
        if scrollView.contentOffset.y <= end {
            // Without the animation the end of a glide hands the phase change in with, which redrew the wall's inset
            // on every frame for 0.7 s, out of sight.
            withTransaction(\.disablesAnimations, true) { keyboard.room = 0 }
        } else if let note, !wallMoving {
            scrollView.scroll(to: end, alongKeyboard: note)
            keyboard.room = 0
        } else {
            withAnimation(.smooth(duration: 0.35)) { keyboard.room = 0 }
        }
    }

    /// Where the wall's end will be once the keyboard's room has gone: its top, for a wall shorter than the screen.
    /// Taken as it came out, past the top, a wall of a card or two jumped up as the ✕ put the keyboard away and then
    /// came down 220 pt below where it had stood, and stayed there (user's screen recording, 2026-10-10).
    private func endWithoutKeyboardRoom(_ scrollView: UIScrollView) -> CGFloat {
        max(scrollView.end - BarRoom.room(keyboard: keyboard.room, field: verticalBar), -scrollView.adjustedContentInset.top)
    }

    /// Space between the empty wall's room and the bars above and below it.
    private static let emptyMargin: CGFloat = 16

    /// Whether another page covers the wall: a card's, review, settings, Ask AI.
    private var covered: Bool { !path.isEmpty || overTabs || tabbed && place != .words }

    /// Whether another page covers the whole screen, tabs and all.
    private var overTabs: Bool {
        covering != nil || asking != nil || dealt != nil || showingSettings || showingReview || showingAI
    }

    /// Whether the wall is on the screen.
    private var wallShows: Bool { !tabbed || place == .words }

    /// Delete, for the picked cards; it waits for one to be picked. Deleting several asks first (user, 2026-10-07:
    /// "multi-select…点击删除之后，它应该问我们确定要删除吗"), the trash itself opening into the question ("删除的按钮
    /// 变成这个，你确定要删除吗的这种问题"): what will happen and one button to answer it, no title, no rules, as Photos
    /// asks ("它只是 description 加一个按钮"). A single card, from its menu or its page, goes without asking.
    ///
    /// A system bar's button and its question: only a bar's own button opens into the question that takes its place.
    /// A panel of our own grew out of a trash in our own bar in 0.4 s, against Photos' 0.15 s with a touch of spring,
    /// and shrank back as slowly (user, 2026-10-08: "都和苹果自带的那种动画不符，而且很慢"); the system's question from our
    /// own bar was a bubble with an arrow ("肯定不是这个样子").
    private func deleteButton(_ count: Int) -> some View {
        Button("Delete", systemImage: "trash") { confirmingDelete = true }
            .disabled(count == 0)
            .confirmationDialog(count == 1 ? "Delete Word" : "Delete \(count) Words", isPresented: $confirmingDelete,
                                titleVisibility: .hidden) {
                Button(count == 1 ? "Delete Word" : "Delete \(count) Words", role: .destructive, action: deleteSelected)
            } message: {
                // What will happen, and nothing more: asking is warning enough (user, 2026-10-07, of a "This can’t be
                // undone." after it: "是不是不需要").
                Text(count == 1 ? "This word will be deleted." : "These \(count) words will be deleted.")
            }
    }

    /// The list's name.
    private static let listTitle = String(localized: "Words")

    /// The wall as a list: a line for each word, opened, picked and deleted as its card is, and lifted by a long press
    /// into its card, with its menu.
    private func wordList(_ shown: [Word], besideWord: Word?) -> some View {
        let paired = besideWord != nil
        return WordList(items: shown, sidebar: paired, leaving: leaving, dealing: wallAdding.dealing, nudged: nudged) { word in
            let selected = selection.map { $0.contains(word.id) }
            Button {
                if selected != nil { toggle(word) } else { open(word, paired: paired) }
            } label: {
                HStack(spacing: 12) {
                    if let selected {
                        SelectionCheck(selected: selected, scale: 1).padding(-14)
                    }
                    WordRow(word: word)
                }
                .padding(.horizontal, WordList<Word, EmptyView>.inset(sidebar: paired))
                .contentShape(.rect)
                // The line whose page stands beside the list, in the grey Settings' sidebar picks its line in.
                .background {
                    if word.id == besideWord?.id, selected == nil {
                        RowLight(sidebar: true, color: Color(.secondarySystemFill))
                    }
                }
            }
            .buttonStyle(RowPressStyle(sidebar: paired))
            .accessibilityAddTraits(selected == true ? .isSelected : [])
            // The card a long press lifts keeps a card's corners, as on the wall: in the system's smaller ones, each corner
            // showed two edges, the lift's and the card's own (found 2026-12-25).
            .contentShape(.contextMenuPreview,
                          RoundedRectangle(cornerRadius: Self.liftedCard * CardMetrics.radiusRatio, style: .continuous))
            .contextMenu {
                if selected == nil { menu(for: word) }
            } preview: {
                WordCard(word: word)
                    .frame(width: Self.liftedCard, height: Self.liftedCard / CardMetrics.aspect)
            }
        }
    }

    /// How wide a card a long press lifts out of the list.
    private static let liftedCard: CGFloat = 240

    /// Picking cards: the way out at the top left, where every ✕ in the app is (user, 2026-10-09: "左右叉叉都统一在左上角
    /// 吧"; it stood where More is), and Delete at the top right, where the conversation keeps its own ("删除按钮放到右上
    /// 角？"; it was in a bottom bar, as in Photos). Nothing else is needed (2026-10-07: "大道至简"; a Select All, a count
    /// and a confirmation had made it fussy).
    @ToolbarContentBuilder
    private func pickingButtons(_ count: Int) -> some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button(role: .close, action: endSelecting)
        }
        ToolbarItem(placement: .topBarTrailing) { deleteButton(count) }
    }

    /// The wall's buttons, and with a word's page beside it that page's too: More, with Add a Word over the tabs down the
    /// side of the screen; while cards are picked, ✕ and Delete in place of both.
    ///
    /// Add a Word is left there while the field is out: the keyboard comes up over them both and goes down off them,
    /// nothing in the column changing (taken away as the field came, the tabs went in a single frame, and Close in Add's
    /// place came as an empty circle first).
    @ToolbarContentBuilder
    private func wallButtons(on word: Word?, empty: Bool) -> some ToolbarContent {
        if let selection {
            pickingButtons(selection.count)
        } else {
            ToolbarItem(placement: .topBarTrailing) {
                Menu("More", systemImage: "ellipsis") { more(on: word, empty: empty) }
            }
            if tabbed, addInColumn {
                ToolbarItem(placement: .bottomBar) { AddWordButton(action: addWord) }
            }
        }
    }

    /// A word tapped on the wall: its page beside the wall, or over it.
    private func open(_ word: Word, paired: Bool) {
        #if DEBUG
        FrameMeter.running?.mark("page \(word.text)")
        #endif
        if paired {
            besideID = word.id
        } else if path.isEmpty, covering == nil {
            openOverWall(word)
        }
    }

    /// The wall's More. Beside a word's page it is the page's too, what can be done with the word coming under its name,
    /// as the Finder's does for what is picked: with one over the page as well, the screen had the same button twice
    /// (user, 2026-12-25: "为什么在同一个页面上有两个、三个点儿的那个 ellipse 的按钮").
    @ViewBuilder
    private func more(on word: Word?, empty: Bool) -> some View {
        if let word {
            Section { wallMenu(empty: false, asRow: true) }
            Section(word.text) {
                WordActions(word: word, ask: {
                    besideID = word.id
                    asking = word
                }, lookUp: { lookingUp = word }, stop: { moreGate = $0 }, report: { reports.asking = .card(word) },
                            delete: { remove([word], after: .zero) })
            }
        } else {
            wallMenu(empty: empty)
        }
    }

    /// Turns the wall from cards into a list, or back. The list's name stands large over it only with the list at its
    /// very top, and the list's new scroll view, made under a bar that had no name yet, began below that: its name came
    /// in small, as if the list had been scrolled (seen 2026-12-25, on iOS 27.2). With the bars down the side of the screen
    /// it is a line of the list's own (`listName`).
    private func turnWall() {
        withAnimation(.smooth(duration: 0.3)) { asList.toggle() }
        // The new scroll view is there in the next turn of the run loop, not to be seen yet as it fades in.
        if asList, !verticalBar { DispatchQueue.main.async { wallScroll.view?.toLargeTitle() } }
    }

    private func wallMenu(empty: Bool, asRow: Bool = false) -> WallMenu {
        WallMenu(asList: asList, empty: empty,
                 turn: turnWall,
                 select: startSelecting, settings: { showingSettings = true }, asRow: asRow)
    }

    /// A single card goes at once, with nothing to confirm: only deleting several asks first (user, 2026-10-07: "单个
    /// 删除的时候，长按删除的时候，那不要再次确认。就是只有 multi-select").
    @ViewBuilder
    private func menu(for word: Word) -> some View {
        Button("Delete", systemImage: "trash", role: .destructive) {
            // Off the wall at once: with the card gone, the menu dissolves its lifted copy where it stands while the
            // others close the gap, as the system's own apps do. Taken off any later, or with a removal transition,
            // the card had the menu put its copy back in its place and leave it there, still, for a second, over
            // the others moving under it (2026-10-07).
            let id = word.id
            turnPage(from: [id])
            withAnimation(.smooth(duration: 0.5)) { _ = removed.insert(id) }
            Task {
                // The word itself goes once the menu has let go of its copy, which shows the word until then: deleted
                // at once, the copy went blank as it dissolved.
                try? await Task.sleep(for: .seconds(1))
                deleteRemoved([id])
            }
        }
    }

    /// Deletes the words of cards taken off the wall: a while later, or all of them as the wall is left, for review not
    /// to deal one that is about to go (2026-12-22).
    private func deleteRemoved(_ ids: Set<UUID>? = nil) {
        let going = ids.map(removed.intersection) ?? removed
        guard !going.isEmpty else { return }
        WallAdding.delete(words.filter { going.contains($0.id) }, in: context)
        removed.subtract(going)
    }

    /// The words before and after one on the wall, as it is ordered now.
    private func neighbors(of word: Word) -> (previous: Word?, next: Word?) {
        let shown = visibleWords
        guard let index = shown.firstIndex(where: { $0.id == word.id }) else { return (nil, nil) }
        return (index > 0 ? shown[index - 1] : nil, index + 1 < shown.count ? shown[index + 1] : nil)
    }

    /// Anything typed becomes a card at the top of the wall, a new word's or the card the wall has for it, unless it is
    /// a card's word for word: that card is shown where it is (`WallAdding`). A new one waits in the field while the user
    /// agrees to AI, tops up their points or enters a key.
    private func submit() {
        if wallAdding.submit(input, words: words, in: context) { input = "" }
    }

    /// What was said with Add a Word held down goes up as if typed. Whether it is seen going up, on the wall, or as AI must
    /// be agreed to or paid for first, waiting in the field meanwhile.
    private func add(said: String) -> Bool {
        guard wallAdding.submit(said, words: words, in: context) else {
            input += (input.isEmpty ? "" : " ") + said
            return true
        }
        return wallShows
    }

    /// Whether a word's page is open over the wall.
    private func isOpen(_ id: UUID) -> Bool {
        (covering != nil || !path.isEmpty) && reading.id == id
    }

    /// A card makes way for the one that has its word now: the page beside the wall goes on to that one; a page open
    /// over the wall closes back into the card, before it goes.
    private func follow(from old: UUID, to new: UUID) {
        if besideID == old { besideID = new }
        if asking?.id == old { asking = nil }
        if isOpen(old) {
            covering = nil
            path = []
            chatOver = false
        }
    }

    #if DEBUG
    private static func firstTextField(in view: UIView?) -> UITextField? {
        guard let view else { return nil }
        if let field = view as? UITextField { return field }
        for sub in view.subviews { if let field = firstTextField(in: sub) { return field } }
        return nil
    }

    /// Launch arguments for checking how the app looks: `-openWord <word>` opens the word's page, as a widget does, and
    /// `-openLink cue://review` review, `-openWordAfter <seconds>` that long after the launch; `-rehearseDrawing <word>
    /// [-rehearseDelay s] [-rehearseWait s]` plays a drawing of a stored word for free; `-addWord <text>
    /// [-openAfterAdd YES]` adds a word as if typed (it costs what a real word costs), opening its page at once.
    private func debugLaunch() async {
        let defaults = UserDefaults.standard
        // `-grantPoints <n>` gives the account n points, from a local server (`-serverURL`) that allows it.
        let granted = defaults.double(forKey: "grantPoints")
        if granted != 0, let request = try? CueServer.request("v1/dev/grant", json: ["points": granted], timeout: 10),
           let (_, response) = try? await URLSession.shared.data(for: request) {
            try? CueServer.check(response)
        }
        // `-noteAccount YES` writes which points account this is to Documents/account.txt, for giving it points by hand;
        // the next launch takes the note away.
        let note = URL.documentsDirectory.appending(path: "account.txt")
        if defaults.bool(forKey: "noteAccount") {
            try? CueAccount.asKept.write(to: note, atomically: true, encoding: .utf8)
        } else {
            try? FileManager.default.removeItem(at: note)
        }
        // `-openReview YES` opens review; `-openAI YES`, the wall's conversation.
        if defaults.bool(forKey: "openReview") { openReview() }
        if defaults.bool(forKey: "openAI") { openAI() }
        let name = defaults.string(forKey: "openWord")
        let word = name.flatMap { name in words.first { $0.text == name } }
        if let link = word.map({ "cue://word/\($0.id.uuidString)" }) ?? defaults.string(forKey: "openLink"),
           let url = URL(string: link) {
            let wait = defaults.double(forKey: "openWordAfter")
            if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
            open(url)
        }
        // `-keyboardLoop <n>` brings the keyboard up and puts it away n times, for profiling it on the phone.
        let loops = defaults.integer(forKey: "keyboardLoop")
        if loops > 0 {
            try? await Task.sleep(for: .seconds(3))
            for _ in 0..<loops {
                WallLog.note("loop: focus")
                Self.firstTextField(in: UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first)?
                    .becomeFirstResponder()
                try? await Task.sleep(for: .seconds(1.5))
                WallLog.note("loop: resign")
                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                try? await Task.sleep(for: .seconds(1.5))
            }
        }
        if let name = defaults.string(forKey: "rehearseDrawing"), let word = words.first(where: { $0.text == name }) {
            // Launch arguments arrive as strings; `double(forKey:)` reads them, and 0 means absent.
            let delay = defaults.double(forKey: "rehearseDelay"), wait = defaults.double(forKey: "rehearseWait")
            try? await Task.sleep(for: .seconds(delay > 0 ? delay : 3))
            Illustrator.shared.rehearse(word, taking: .seconds(wait > 0 ? wait : 12))
        }
        // `-rehearseEntry <word>` plays a new word's writing for a stored word, for free: its headword, meaning and
        // description arrive one after another, then its picture. `-rehearseAs <text>` plays it as if that was typed.
        if let name = defaults.string(forKey: "rehearseEntry"), let word = words.first(where: { $0.text == name }) {
            let delay = defaults.double(forKey: "rehearseDelay")
            try? await Task.sleep(for: .seconds(delay > 0 ? delay : 2))
            Lexicographer.shared.rehearse(word, as: defaults.string(forKey: "rehearseAs"))
        }
        // `-perfWatch <seconds>` measures frame pacing that long with nothing scripted (with `-rehearseEntry`, while
        // a word is written); `-perfScroll <seconds>` flings through the wall and back that long (`PerfProbe`).
        // `-perfTabs <n>` goes round the tabs n times meanwhile, and then to the pages of the next three cards.
        let rounds = defaults.integer(forKey: "perfTabs")
        if rounds > 0 {
            Task {
                try? await Task.sleep(for: .seconds(2))
                for tab in Array(repeating: [Place.review, .ai, .words], count: rounds).joined() {
                    go(to: tab)
                    try? await Task.sleep(for: .seconds(1.2))
                }
                for word in visibleWords.dropFirst().prefix(3) {
                    open(word, paired: hasRoomBeside)
                    try? await Task.sleep(for: .seconds(1.2))
                }
            }
        }
        let watchSeconds = defaults.double(forKey: "perfWatch")
        if watchSeconds > 0 { await PerfScript.watch(seconds: watchSeconds, label: "watch") }
        let scrollSeconds = defaults.double(forKey: "perfScroll")
        if scrollSeconds > 0 {
            try? await Task.sleep(for: .seconds(3))
            if let scrollView = wallScroll.view {
                await PerfScript.scroll(scrollView, seconds: scrollSeconds, label: "wall scroll")
            }
        }
        // `-perfOpen <n>` opens the first n cards' pages one after another and closes them, measuring frame pacing.
        let opens = defaults.integer(forKey: "perfOpen")
        if opens > 0 {
            try? await Task.sleep(for: .seconds(3))
            for word in visibleWords.prefix(opens) {
                let opening = FrameMeter()
                opening.start()
                if beside { besideID = word.id } else { openOverWall(word) }
                try? await Task.sleep(for: .seconds(0.7))
                _ = opening.stop("open \(word.text)")
                try? await Task.sleep(for: .seconds(0.9))
                if !beside {
                    let closing = FrameMeter()
                    closing.start()
                    if tabbed { covering = nil } else { path = [] }
                    try? await Task.sleep(for: .seconds(0.7))
                    _ = closing.stop("close \(word.text)")
                }
                try? await Task.sleep(for: .seconds(0.5))
            }
        }
        // `-insertWord <text>` puts a finished card on the wall under that name (a copy of the first finished word's
        // entry and picture), without asking AI anything now or on the next launch, to watch the wall make room.
        if let text = defaults.string(forKey: "insertWord"),
           let model = words.first(where: { $0.entry?.isFinal == true && $0.imageData != nil }) {
            try? await Task.sleep(for: .seconds(3))
            let word = Word(text: text, entry: model.entry)
            word.imageData = model.imageData
            context.insert(word)
            try? context.save()
            revealTarget = word.id
        }
        // `-insertEntry <file> -insertAs <headword> [-insertRequest <typed>]` puts a card with the entry in that JSON file
        // (in Documents) and no picture on the wall, as one still waiting for its picture, and draws it: to check
        // drawing from a brief the safety system turned down (it costs what the pictures cost). A file, since a launch
        // argument that starts with "{" is read as a property list.
        if let file = defaults.string(forKey: "insertEntry"), let text = defaults.string(forKey: "insertAs"),
           let json = try? Data(contentsOf: URL.documentsDirectory.appending(path: file)),
           let entry = try? JSONDecoder().decode(WordEntry.self, from: json) {
            try? await Task.sleep(for: .seconds(3))
            let word = Word(text: text, entry: entry)
            word.request = defaults.string(forKey: "insertRequest")
            context.insert(word)
            try? context.save()
            revealTarget = word.id
            Illustrator.shared.draw(word)
        }
        // `-rewriteBrief <brief> -rewriteFor <headword> [-rewriteTimes n]` asks for a brief to pass the safety system n
        // times, as after a picture turned down for what came out, and writes the answers to Documents/briefs.txt, for
        // tuning that question (a fraction of a cent each).
        if let brief = defaults.string(forKey: "rewriteBrief"), let headword = defaults.string(forKey: "rewriteFor") {
            let refusal = #"{"error":{"message":"Your request was rejected by the safety system.","type":"image_generation_user_error","code":"moderation_blocked","moderation_details":{"moderation_stage":"output","categories":["other"]}}}"#
            var lines: [String] = []
            for _ in 0..<max(defaults.integer(forKey: "rewriteTimes"), 1) {
                do {
                    lines.append(try await EntryGenerator.saferPictureIdea(brief, for: headword, meaning: nil, refusal: refusal))
                } catch {
                    lines.append("error: \(error.localizedDescription)")
                }
            }
            try? lines.joined(separator: "\n")
                .write(to: URL.documentsDirectory.appending(path: "briefs.txt"), atomically: true, encoding: .utf8)
        }
        // `-removeWord <text>` fades a card out and removes it, as deleting it from its page does, to watch it leave.
        if let text = defaults.string(forKey: "removeWord"), let word = words.first(where: { $0.text == text }) {
            try? await Task.sleep(for: .seconds(3))
            remove([word], after: .zero)
        }
        // `-checkDuplicates "雨伞|dog"` asks `DuplicateCheck` about each input, one after another, and writes its
        // answers to Documents/duplicates.txt, for tuning its question (a fraction of a cent).
        if let list = defaults.string(forKey: "checkDuplicates") {
            var lines: [String] = []
            for input in list.split(separator: "|").map(String.init) {
                let start = Date.now
                do {
                    if let answer = try await DuplicateCheck.ask(input, among: WallAdding.writtenCards(words)) {
                        let top = answer.probabilities.prefix(3)
                            .map { "\($0.value) \(String(format: "%.2f", $0.probability))" }.joined(separator: ", ")
                        let ms = Int(Date.now.timeIntervalSince(start) * 1000)
                        lines.append("\(input) → \(answer.choice) · confidence \(String(format: "%.2f", answer.confidence)) · [\(top)] · \(ms) ms")
                    }
                } catch {
                    lines.append("\(input) → error: \(error.localizedDescription)")
                }
            }
            try? lines.joined(separator: "\n")
                .write(to: URL.documentsDirectory.appending(path: "duplicates.txt"), atomically: true, encoding: .utf8)
        }
        // `-writeEntries "酸菜鱼|sleep on it"` writes each entry as a new word's is written, without adding a card or
        // drawing anything, into Documents/entries.txt, for checking the prompt (it costs what an entry costs).
        if let list = defaults.string(forKey: "writeEntries") {
            var lines: [String] = []
            for input in list.split(separator: "|").map(String.init) {
                do {
                    let (headword, entry) = try await EntryGenerator.entry(for: input)
                    lines.append("■ \(input) → \(headword)  |  \(entry.summary)  |  ipa: \(entry.phoneticUS ?? "—")")
                    for part in entry.parts {
                        let senses = part.senses.map { "\($0.chinese): \($0.english ?? "")" }.joined(separator: " / ")
                        lines.append("  [\(part.pos)] \(senses)")
                    }
                    for line in entry.exchange ?? [] {
                        lines.append("  — \(line.english)  \(line.chinese)")
                    }
                    let phrases = (entry.collocations ?? []).map { "\($0.phrase) (\($0.chinese))" }
                    lines.append("  phrases: \(phrases.isEmpty ? "—" : phrases.joined(separator: "; "))")
                    lines.append("  usage: \(entry.note ?? "—")")
                    lines.append("  origin: \(entry.etymology ?? "—")")
                    lines.append("  asked: \(entry.question ?? "—")")
                } catch {
                    lines.append("■ \(input) → error: \(error.localizedDescription)")
                }
            }
            try? lines.joined(separator: "\n")
                .write(to: URL.documentsDirectory.appending(path: "entries.txt"), atomically: true, encoding: .utf8)
        }
        // `-addWord <text>` adds a word as if typed, for a real run without the simulator's slow taps (it costs
        // what a real word costs).
        if let text = defaults.string(forKey: "addWord") {
            try? await Task.sleep(for: .seconds(3))
            // `-openAfterAdd YES` opens the new word's page at once, to watch its entry stream in.
            let word = await wallAdding.add(text, words: words, in: context, splitting: true)
            if let word, defaults.bool(forKey: "openAfterAdd") { openOverWall(word) }
        }
        // `-splitLab "a|b|c"`: what each of those, typed into the field, would be split into (`SplitClient`), noted in
        // the log, nothing added (it costs what the small model costs).
        if let lab = defaults.string(forKey: "splitLab") {
            for text in lab.split(separator: "|").map(String.init) {
                var began = Date.now
                let several = try? await SplitClient.isSeveral(text)
                let asked = Date.now.timeIntervalSince(began)
                began = .now
                let items = (try? await SplitClient.items(in: text)) ?? ["(failed)"]
                WallLog.note(String(format: "split %@ %.2f s, %.1f s ", several.map { $0 ? "several" : "one" } ?? "failed",
                                    asked, Date.now.timeIntervalSince(began))
                             + "\(text) -> " + items.joined(separator: " | "))
            }
            WallLog.note("split done")
        }
    }
    #else
    private func debugLaunch() async {}
    #endif

    /// Brings the card for what was just typed into sight, and with room beside the wall its page there, whatever word
    /// was picked before: that one's page stayed, next to the word just asked for (seen 2026-12-25).
    private func bring(_ id: UUID) {
        revealTarget = id
        if hasRoomBeside { besideID = id }
    }

    /// Shows a card already on the wall for what was typed: brought into sight, then pressed once, lightly, as a tap
    /// presses it.
    private func show(_ id: UUID) {
        bring(id)
        Task {
            try? await Task.sleep(for: .milliseconds(350))
            withAnimation(.spring(duration: 0.2)) { nudged = id }
            try? await Task.sleep(for: .milliseconds(180))
            withAnimation(.spring(duration: 0.35)) { nudged = nil }
        }
    }

    /// Cards leave in two beats: they fade away where they stand, a touch smaller and blurred, all together, and the
    /// wall then closes the gaps at once on its own spring. `delay` lets whatever led here (a page zooming back into
    /// its card) finish first. A card's menu's Delete doesn't come here: the menu dissolves the card itself.
    private func remove(_ doomed: [Word], after delay: Duration) {
        let ids = Set(doomed.map(\.id))
        turnPage(from: ids)
        Task {
            try? await Task.sleep(for: delay)
            withAnimation(.smooth(duration: 0.3)) { leaving.formUnion(ids) }
            try? await Task.sleep(for: .milliseconds(240))
            // Off the wall first, its scroll view growing shorter as the gaps close: the words deleted outright, a wall
            // that stood at its end was a row further down from one frame to the next (found 2026-12-25).
            withAnimation(.smooth(duration: 0.5)) { removed.formUnion(ids) }
            leaving.subtract(ids)
            // A card still being written kept its last look while it faded; what was coming in for it goes with it now.
            try? await Task.sleep(for: .milliseconds(600))
            deleteRemoved(ids)
        }
    }

    /// The page beside the wall goes with its word: the next one's comes in its place, or the last before it. With several
    /// picked and deleted, or one from its own menu, it went to the wall's first word, wherever the wall stood (2026-12-25).
    private func turnPage(from doomed: Set<UUID>) {
        let shown = visibleWords
        guard let index = shown.firstIndex(where: { $0.id == besideID && doomed.contains($0.id) }) else { return }
        let stays = { (word: Word) in !doomed.contains(word.id) }
        besideID = (shown[index...].first(where: stays) ?? shown[..<index].last(where: stays))?.id
    }

    // MARK: Picking cards

    /// The wall picks cards to delete together: a round check on every card, a tap picks one or puts it back, and the
    /// bar below says how many and offers Delete (user, 2026-10-07: "批量删除").
    private func startSelecting() {
        withAnimation(.smooth(duration: 0.35)) { selection = [] }
    }

    private func endSelecting() {
        withAnimation(.smooth(duration: 0.35)) {
            selection = nil
            confirmingDelete = false
        }
    }

    private func toggle(_ word: Word) {
        guard var picked = selection else { return }
        if picked.remove(word.id) == nil { picked.insert(word.id) }
        withAnimation(.smooth(duration: 0.25)) { selection = picked }
    }

    /// A slide across the cards, as in Photos: from the card it starts on to the card under the finger, in reading
    /// order, every card is picked, or put back if the first card was already picked; cards the slide leaves again go
    /// back to how they were.
    private func slide(_ phase: SlidePhase) {
        let words = visibleWords
        switch phase {
        case .began(let index):
            guard let picked = selection, words.indices.contains(index) else { return }
            sliding = Slide(anchor: index, picks: !picked.contains(words[index].id), before: picked)
            slide(.moved(index))
        case .moved(let index):
            guard let sliding, !words.isEmpty else { return }
            let reach = min(max(index, 0), words.count - 1)
            var picked = sliding.before
            for word in words[min(sliding.anchor, reach)...max(sliding.anchor, reach)] {
                if sliding.picks { picked.insert(word.id) } else { picked.remove(word.id) }
            }
            if picked != selection { withAnimation(.smooth(duration: 0.2)) { selection = picked } }
        case .ended:
            sliding = nil
        }
    }

    /// The picked cards leave together, as a card deleted from its page does, once the bar's Delete is confirmed.
    private func deleteSelected() {
        guard let picked = selection else { return }
        let doomed = visibleWords.filter { picked.contains($0.id) }
        endSelecting()
        remove(doomed, after: .zero)
    }

    /// Scrolls the card into view: for a card on the wall's first row the wall to its top, for one on its last row to its
    /// end, and for those between as far down as their row is down the wall, which are always places the wall can scroll
    /// to, with the card whole, as far down the screen as down the wall. The card itself comes in with the wall's own
    /// animation, and the others slide to make room, which is all the eye needs: a bounce on top of that was dropped on
    /// 2026-10-06.
    ///
    /// Centred, a card on the first row asked for the wall to be pulled further down than its top (with the keyboard
    /// up, by about 60 pt), and once the wall stayed there, a strip of empty wall over the cards (user, 2026-10-08:
    /// "上面…多出来了一块，很奇怪吧"). Scrolled by as little as shows the card, the wall also moved 15 pt sideways, where
    /// it stayed, as it can't be scrolled sideways back. The wall itself is what is scrolled, not the card to its place:
    /// where the right column begins lower than the left, its first card at the top left the other half under the bar.
    private func reveal(_ id: UUID, with proxy: ScrollViewProxy) {
        guard let place = place(of: id) else { return }
        wallScroll.kept = nil
        withAnimation(.smooth) { proxy.scrollTo(Self.allWords, anchor: UnitPoint(x: 0.5, y: place)) }
    }

    /// The wall stands where it is to while the room for it changes.
    private func standWhereKept() {
        if let place = placeKept() { wallScroll.view?.place = place }
    }

    /// Where the wall is to stand while the room for it changes (`WallScroll.kept`): 0 its top, 1 its end; none if it may
    /// stand where it comes to.
    private func placeKept() -> CGFloat? {
        switch wallScroll.kept {
        // At its top it stays by itself, its name large over a list.
        case .place(let place): place > 0 ? place : nil
        case .card(let id): place(of: id)
        case nil: nil
        }
    }

    /// How far down the wall the row of a word's card is: 0 the first, 1 the last.
    private func place(of id: UUID) -> CGFloat? {
        guard let index = visibleWords.firstIndex(where: { $0.id == id }) else { return nil }
        // A list's rows are one word each; the cards' two, or three across iPhone Duo's inner screen held upright. By the
        // width the cards are laid out in, not the screen's: as the phone closes, the one is ahead of the other, and a
        // card was looked for four to a row on a wall with two.
        let room = wallScroll.view?.contentSize.width ?? width
        let perRow = asList ? 1
            : CardGrid<Word, EmptyView>.columns(for: room - 2 * WallMetrics.margin, spacing: WallMetrics.gap)
        let rows = (visibleWords.count + perRow - 1) / perRow
        return rows > 1 ? CGFloat(index / perRow) / CGFloat(rows - 1) : 0
    }

    /// The wall's words, all of them, as what is scrolled (`reveal`).
    private static let allWords = "all words"
}

/// Whether the keyboard is up: from when it sets off up to when it sets off down, the change animated as the field
/// called up alone fades with it (`InputBar.alone`); or whether that field is typed into with none along the foot of the
/// screen (`isElsewhere`). Watched from the app's launch: watched by the field itself, the field made by the first Add a
/// Word on the phone was ready only after the keyboard had set off, never heard of it, and stayed unseen over the
/// keyboard (user, 2026-10-31: "第一次点击的时候还有问题").
@Observable
final class KeyboardPresence {
    static let shared = KeyboardPresence()
    private(set) var isUp = false
    /// Whether the field is typed into with no keyboard along the foot of the screen: from one of the device's own, an
    /// iPad's or one joined by Bluetooth, or one floating on an iPad. Add a Word's then stands at the foot of the screen
    /// itself. The system tells of the keyboard's going just as such a field has taken it, and the field, put away with
    /// the keyboard, was gone before it was seen: with a keyboard joined, Add a Word did nothing (found 2026-12-25).
    private(set) var isElsewhere = false
    /// Whether that is ending: given up, the field fades where it stands, and is put away once it has.
    private(set) var isEnding = false
    /// Whether Add a Word has its field out: not from just before it is put away.
    @ObservationIgnored var isFieldOut = false
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    /// The field has taken the keyboard, or given it up.
    func isTypedInto(_ typed: Bool) {
        if typed { isEnding = false } else if isElsewhere { withAnimation(.easeIn(duration: 0.2)) { isEnding = true } }
    }

    func end() {
        isElsewhere = false
        isEnding = false
    }

    private init() {
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: UIResponder.keyboardWillShowNotification, object: nil, queue: .main) { [weak self] note in
                MainActor.assumeIsolated {
                    // Told of as coming, it can still stay under the foot of the screen, there being another.
                    let shows = (UIWindow.shown?.keyboardHeight(note) ?? 0) > 0
                    withAnimation(.easeOut(duration: 0.2)) {
                        self?.isUp = shows
                        self?.isElsewhere = !shows && SummonedField.isTypedInto
                    }
                }
            },
            center.addObserver(forName: UIResponder.keyboardWillHideNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { withAnimation(.easeIn(duration: 0.2)) { self?.isUp = false } }
            },
            center.addObserver(forName: UIResponder.keyboardDidHideNotification, object: nil, queue: .main) { [weak self] _ in
                // Looked at a moment later: dragged down by a finger, it is gone before the field has given it up.
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(0.05))
                    guard let self, !self.isUp, !self.isElsewhere, SummonedField.isTypedInto else { return }
                    withAnimation(.easeOut(duration: 0.2)) { self.isElsewhere = true }
                }
            },
        ]
    }
}

/// A word's page covering the screen zooms out of the card of the word it shows and closes back into it, the card
/// following the page as it is turned (`HomeView.covering`); without a zoom (the wall as a list), the cover's own rise.
struct ZoomsFromWall: ViewModifier {
    let zooming: HomeView.Zooming
    let zoom: Namespace.ID?

    func body(content: Content) -> some View {
        if let zoom, let id = zooming.id {
            content.navigationTransition(.zoom(sourceID: id, in: zoom))
        } else {
            content
        }
    }
}

/// Unseen in the middle of the screen: a stand-in for each card the page over the wall may close into, found where the
/// card itself isn't. The system looks for the card whenever it sets the zoom up, and then too while iPhone Duo is being
/// opened or closed, its cards off the wall for a moment as they go into other columns. Finding none, it closed the page
/// into the middle of the screen from then on, whatever was there by then, and left the column's buttons lying along the
/// foot, Add a Word gone (found 2026-12-25). Over the wall, so that a card there is found first.
private struct ZoomStandIns: View {
    let zooming: HomeView.Zooming
    let zoom: Namespace.ID

    var body: some View {
        ZStack {
            ForEach(zooming.near, id: \.self) { id in
                // Clear, it would be left out of the window altogether.
                Color.black.opacity(0.0001).matchedTransitionSource(id: id, in: zoom)
            }
        }
        .frame(width: CardMetrics.baseWidth, height: CardMetrics.baseWidth / CardMetrics.aspect)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The wall as a list (`HomeView`, View as List): a line for each word, with a hairline between, in a stack of its own
/// in the wall's scroll view, which keeps the wall's keyboard and scrolling as they are. New words come in, and
/// deleted ones go, as cards do on the wall.
struct WordList<Item: Identifiable, Content: View>: View {
    var items: [Item]
    /// Beside a word's page, lines as a sidebar's, as Settings' beside its pages on iPhone Duo's inner screen: no
    /// hairlines, and a line lit up in a capsule (`RowLight`).
    var sidebar = false
    var leaving: Set<Item.ID> = []
    /// New words that come in a while after the list made room for them, by how long after (`CardGrid.dealing`).
    var dealing: [Item.ID: Double] = [:]
    /// A word being shown for what was typed: its line lights up for a moment, as a tapped one does.
    var nudged: Item.ID? = nil
    @ViewBuilder var content: (Item) -> Content

    /// How far in from the screen's sides a line's words and its hairline start; in a sidebar, as far inside its capsule.
    static func inset(sidebar: Bool) -> CGFloat {
        sidebar ? RowLight.capsuleInset + 16 : 20
    }

    var body: some View {
        LazyVStack(spacing: 0) {
            ForEach(items) { item in
                let gone = leaving.contains(item.id)
                content(item)
                    .background {
                        if nudged == item.id { RowLight(sidebar: sidebar, color: Color(.systemFill)) }
                    }
                    .overlay(alignment: .bottom) {
                        if !sidebar {
                            Rectangle().fill(.separator).frame(height: 1 / 3).padding(.leading, Self.inset(sidebar: false))
                        }
                    }
                    .modifier(LeavingEffect(gone: gone))
                    .allowsHitTesting(!gone)
                    .transition(AnyTransition.asymmetric(
                        insertion: dealing[item.id].map { AnyTransition(.blurReplace).animation(.smooth(duration: 0.5).delay($0)) }
                            ?? AnyTransition(.blurReplace),
                        removal: .identity))
            }
        }
        .animation(.smooth(duration: 0.5), value: items.map(\.id))
    }
}

/// A list's name as its first line, with the bars down the side of the screen: on iPhone Duo's cover, as large and in
/// the place the system puts it there; beside a page, on the line of the page's headword. The system's own stayed over
/// the words, large, when the phone was closed on a list scrolled down, until it was next scrolled by a finger: the bar
/// keeps its height, the small one of the inner screen, which on the cover, with no bar but the name, is all of the
/// large one (found 2026-12-25).
struct ListName: View {
    let title: String
    let beside: Bool

    var body: some View {
        Text(title)
            .font(beside ? .largeTitle.bold() : .title.bold())
            .accessibilityAddTraits(.isHeader)
            .padding(.horizontal, WordList<Word, EmptyView>.inset(sidebar: beside))
            .padding(.top, beside ? 45 : 22 / 3)
            .padding(.bottom, beside ? 6 : 0)
            .frame(minHeight: beside ? nil : 58, alignment: .top)
    }
}

/// A word as the wall lists it: its English and, across from it, the Chinese on its card, as a glossary sets them (user,
/// 2026-10-18, of three ways tried: "我觉得像词汇表挺好的"). A word still being written shows what was typed, in grey,
/// until its headword comes.
struct WordRow: View {
    let word: Word

    var body: some View {
        let generation = Lexicographer.shared.generation(for: word)
        let headword = generation.map { $0.headword } ?? word.text
        // A new word that couldn't be written says why where its meaning would be, as its card does.
        let failure = generation == nil ? Lexicographer.shared.failure(for: word)?.line : nil
        GlossaryLine(reason: failure != nil) {
            Text(headword ?? generation?.placeholder ?? word.text)
                .font(.body.weight(.semibold))
                .foregroundStyle(headword == nil ? .secondary : .primary)
                .lineLimit(1)
                .minimumScaleFactor(GlossaryLine.scale)
            if let summary = generation?.summary ?? word.entry?.summary ?? failure {
                Text(summary)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 11)
    }
}

/// A word and, across from it, its meaning (`WordRow`): each whole if there is room for both, the word set a little
/// smaller for it. If there isn't, the word is, and its meaning has what the word leaves, or isn't there where that would
/// be too little to read. Shared between them, the room left both cut short, one line in fifteen beside a page
/// (2026-12-25).
private struct GlossaryLine: Layout {
    /// How small a word is set to have its meaning whole beside it. Its text may go a little smaller: letters stand
    /// further apart the smaller they are, so that a line set to 0.8 takes more than 0.8 of the room.
    private static let smallest = 0.85
    static let scale = 0.8
    /// No more between the two than keeps them apart: with 36 pt, "miscellaneous" was cut with room to spare.
    private static let gap: CGFloat = 10
    /// The least of a meaning worth showing, as wide against its height: its part of speech and two characters.
    private static let least: CGFloat = 4.1
    /// Whether what stands across from the word is why it isn't written yet: that is whole, and the word cut for it down
    /// to a third of the line.
    var reason = false

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let whole = subviews.map { $0.sizeThatFits(.unspecified) }
        // As high whatever size its word is set in, so that every line is as high as the next (`HomeView.place(of:)`).
        return CGSize(width: proposal.width ?? whole.map(\.width).reduce(Self.gap, +), height: whole.map(\.height).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let word = subviews.first?.dimensions(in: .unspecified) else { return }
        let meaning = subviews.count > 1 ? subviews[1].sizeThatFits(.unspecified) : .zero
        let left = bounds.width - Self.gap - meaning.width
        let shrinks = word.width > left && word.width * Self.smallest <= left
        let room = shrinks ? left : min(word.width, reason ? max(left, bounds.width / 3) : bounds.width)
        let rest = min(meaning.width, bounds.width - Self.gap - room)
        let shown = rest < min(meaning.width, Self.least * meaning.height) ? 0 : rest
        for (index, width) in [room, shown].prefix(subviews.count).enumerated() {
            let across = ProposedViewSize(width: width, height: nil)
            let text = subviews[index].dimensions(in: across)
            let x = index == 0 ? bounds.minX : bounds.maxX - text.width
            let y = bounds.minY + word[.firstTextBaseline] - text[.firstTextBaseline]
            subviews[index].place(at: CGPoint(x: x, y: y), proposal: across)
        }
    }
}

/// A line of a list as it is pressed: lit up grey, as the system's lists light up theirs.
struct RowPressStyle: ButtonStyle {
    var sidebar = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background {
                if configuration.isPressed { RowLight(sidebar: sidebar, color: Color(.systemFill)) }
            }
    }
}

/// A line lit up: across the list, or in a sidebar a capsule in from its sides, as Settings has it on iPhone Duo's
/// inner screen (20 pt in from each side of its 320).
struct RowLight: View {
    var sidebar: Bool
    var color: Color

    static var capsuleInset: CGFloat { 20 }

    var body: some View {
        if sidebar {
            Capsule().fill(color).padding(.horizontal, Self.capsuleInset)
        } else {
            Rectangle().fill(color)
        }
    }
}

/// The empty wall: the system's own empty state, with two cards for its symbol, the shape of the wall's own (user,
/// 2026-10-07: "用系统的，配卡片图标"). Tried first and turned down: a picture drawn for it, then type alone with its words
/// coming in one after another.
struct EmptyWall: View {
    /// Whether the field stands below it: on iPhone Duo Add a Word calls it up, or listens while it is held.
    var field: Bool

    var body: some View {
        ContentUnavailableView {
            Label("No Words Yet", systemImage: "rectangle.portrait.on.rectangle.portrait.angled")
        } description: {
            // Broken where it reads well: left to wrap, it left "say, below." alone on a second line.
            field ? Text("Type a word, or anything\nyou want to say, below.")
                : Text("Tap \(Image(systemName: "plus")) to type a word,\nor hold it to say one.")
        }
        .allowsHitTesting(false)
    }
}

/// The round check a card wears while the wall is picking cards: empty until the card is picked, then filled in the
/// text's own colour, black (white in dark mode), with the check cut out of it, never the system's blue (user,
/// 2026-10-07). In the card's bottom-trailing corner as in Photos (a title can run the card's full width at the top).
struct SelectionCheck: View {
    var selected: Bool
    /// The card's size against Siri's 179 pt card.
    var scale: CGFloat

    var body: some View {
        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
            .symbolRenderingMode(.palette)
            .foregroundStyle(selected ? AnyShapeStyle(.background) : AnyShapeStyle(.secondary), AnyShapeStyle(.primary))
            .font(.system(size: 22 * scale))
            // Picked and put back at once. The symbol's replace effect took the check away first and the black after
            // it, in a blink (user, 2026-10-08: "对勾先消失，然后这个黑色立刻消失…选中和不选中的时候都不要有对勾出现和
            // 消失的动画").
            .animation(nil, value: selected)
            .padding(14 * scale)
    }
}

/// A card leaving the wall: a touch smaller, blurred and fading, where it stands.
struct LeavingEffect: ViewModifier {
    var gone: Bool

    func body(content: Content) -> some View {
        content
            .scaleEffect(gone ? 0.86 : 1)
            .blur(radius: gone ? 12 : 0)
            .opacity(gone ? 0 : 1)
    }
}

/// Two columns of equal-size cards, or more where they fit, filled left to right. The second of two starts lower on
/// iPhone Duo, as in Siri there (`stagger`), its buttons down the side of the screen; on other iPhones, under a navigation
/// bar, the rows are level. The cards grow with the screen; the gaps do not.
struct CardGrid<Item: Identifiable, Content: View>: View {
    var items: [Item]
    var spacing: CGFloat
    /// How much lower the second of two columns begins than the first, against a card's width.
    var stagger: CGFloat = 0
    /// Cards on their way out, which fade where they stand before the wall closes the gap. Given as data, not read
    /// inside `content`: a change read only there never redrew the grid, and the card never faded.
    var leaving: Set<Item.ID> = []
    /// New cards that come in a while after the wall made room for them, by how long after: the rest of several things
    /// typed at once, one after another (`WallAdding.addRest`). Given as data for the same reason.
    var dealing: [Item.ID: Double] = [:]
    /// A card being shown for what was typed, pressed once lightly; given as data for the same reason.
    var nudged: Item.ID? = nil
    /// While the wall is picking cards, the ones picked so far (nil otherwise), so each card can show whether it is:
    /// given as data for the same reason as `leaving`.
    var selection: Set<Item.ID>? = nil
    /// A slide across the cards while picking, by the index of the card under the finger.
    var onSlide: (SlidePhase) -> Void = { _ in }
    @ViewBuilder var content: (Item, _ cardWidth: CGFloat, _ selected: Bool?) -> Content

    @State private var width: CGFloat = 0

    /// Cards a row: two on a phone, more where two would be larger than the largest iPhone's (iPhone Duo's inner screen
    /// held upright, the wall alone across its 669 pt: two cards there were 312 pt each, nearly twice a phone's).
    private var columns: Int { Self.columns(for: width, spacing: spacing) }

    static func columns(for width: CGFloat, spacing: CGFloat) -> Int {
        max(2, Int(((width + spacing) / (WallMetrics.widestCard + spacing)).rounded(.up)))
    }

    private var cardWidth: CGFloat {
        max((width - spacing * CGFloat(columns - 1)) / CGFloat(columns), 0)
    }

    /// How much lower the second column begins, in points.
    private var drop: CGFloat { columns == 2 ? cardWidth * stagger : 0 }

    var body: some View {
        // The second column is where the grid has it, and the first drawn as much higher: the grid keeps a card only while
        // its place is on the wall's scroll view, which goes on under the foot of the screen for it (`staggerRoom`).
        // With the second drawn lower instead, its cards were gone from the top of the screen with their last 60 pt still
        // on it. The space between rows is the cards' own, for their shadows to leave with them.
        let drop = drop
        let raised = drop == 0 ? [] : Set(items.indices.lazy.filter { $0 % 2 == 0 }.map { items[$0].id })
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: spacing), count: columns), spacing: 0) {
            ForEach(items) { item in
                let gone = leaving.contains(item.id)
                content(item, cardWidth, selection.map { $0.contains(item.id) })
                    .scaleEffect(nudged == item.id ? 0.96 : 1)
                    .modifier(LeavingEffect(gone: gone))
                    .allowsHitTesting(!gone)
                    // A new card blurs in, when its turn comes if it waits for one. A card that goes is gone at once:
                    // by then it has faded away itself, or its menu is dissolving it (a removal transition kept it on
                    // the wall, and the menu's copy of it with it).
                    .transition(AnyTransition.asymmetric(
                        insertion: dealing[item.id].map { AnyTransition(.blurReplace).animation(.smooth(duration: 0.5).delay($0)) }
                            ?? AnyTransition(.blurReplace),
                        removal: .identity))
                    .padding(.top, raised.contains(item.id) ? -drop : 0)
                    .padding(.bottom, spacing + (raised.contains(item.id) ? drop : 0))
            }
        }
        .padding(.top, drop)
        // With one card over, in the first column, the wall ends with it, not where the second column's would have ended.
        .padding(.bottom, -spacing - (items.count.isMultiple(of: 2) ? 0 : drop))
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .gesture(SlideToSelect(isEnabled: selection != nil, index: index(at:), onSlide: onSlide))
        // A new card comes in the way the system brings things in, and the others slide to make room.
        .animation(.smooth(duration: 0.5), value: items.map(\.id))
    }

    /// The card under a point of the grid, or the nearest one: columns of equal cards in rows `spacing` apart, the second
    /// column `drop` lower.
    private func index(at point: CGPoint) -> Int? {
        guard cardWidth > 0, !items.isEmpty else { return nil }
        let column = min(max(Int(((point.x + spacing / 2) / (cardWidth + spacing)).rounded(.down)), 0), columns - 1)
        let y = point.y - (column == 1 ? drop : 0)
        let row = Int(((y + spacing / 2) / (cardWidth / CardMetrics.aspect + spacing)).rounded(.down))
        return min(max(row * columns + column, 0), items.count - 1)
    }
}

enum SlidePhase {
    case began(Int)
    case moved(Int)
    case ended
}

/// A finger sliding across the cards while the wall is picking them. A slide that starts sideways picks; one that
/// starts up or down scrolls as ever, the wall's scrolling waiting that long to know which it is. Held near the top or
/// bottom of the screen, a picking slide scrolls the wall on, faster the nearer the edge, picking as it goes.
struct SlideToSelect: UIGestureRecognizerRepresentable {
    var isEnabled: Bool
    /// The card under a point of the grid.
    var index: (CGPoint) -> Int?
    var onSlide: (SlidePhase) -> Void

    final class Coordinator: NSObject {
        weak var recognizer: SidewaysPan?
        weak var scrollView: UIScrollView?
        /// Where the grid starts in the scroll view's content.
        var origin: CGPoint = .zero
        var index: (CGPoint) -> Int? = { _ in nil }
        var onSlide: (SlidePhase) -> Void = { _ in }
        private var link: CADisplayLink?

        func follow() {
            link?.invalidate()
            link = CADisplayLink(target: self, selector: #selector(step))
            link?.add(to: .main, forMode: .common)
        }

        func stop() {
            link?.invalidate()
            link = nil
        }

        /// Scrolls on while the finger is held in the top or bottom band of the screen, and picks what comes under it.
        @objc private func step(_ link: CADisplayLink) {
            guard let recognizer, let scrollView else { return }
            let band: CGFloat = 80, fastest: CGFloat = 900
            let inset = scrollView.adjustedContentInset
            let y = recognizer.location(in: scrollView).y - scrollView.contentOffset.y
            let top = inset.top + band, bottom = scrollView.bounds.height - inset.bottom - band
            let pull = y < top ? -min((top - y) / band, 1) : y > bottom ? min((y - bottom) / band, 1) : 0
            guard pull != 0 else { return }
            let lowest = -inset.top
            let highest = max(scrollView.contentSize.height + inset.bottom - scrollView.bounds.height, lowest)
            let offset = min(max(scrollView.contentOffset.y + pull * fastest * (link.targetTimestamp - link.timestamp),
                                 lowest), highest)
            guard offset != scrollView.contentOffset.y else { return }
            scrollView.contentOffset.y = offset
            let point = recognizer.location(in: scrollView)
            if let index = index(CGPoint(x: point.x - origin.x, y: point.y - origin.y)) { onSlide(.moved(index)) }
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> SidewaysPan {
        let pan = SidewaysPan()
        pan.maximumNumberOfTouches = 1
        context.coordinator.recognizer = pan
        return pan
    }

    func updateUIGestureRecognizer(_ recognizer: SidewaysPan, context: Context) {
        recognizer.isEnabled = isEnabled
        context.coordinator.index = index
        context.coordinator.onSlide = onSlide
    }

    func handleUIGestureRecognizerAction(_ recognizer: SidewaysPan, context: Context) {
        let coordinator = context.coordinator
        let point = context.converter.localLocation
        switch recognizer.state {
        case .began:
            coordinator.scrollView = recognizer.enclosingScrollView
            if let scrollView = coordinator.scrollView {
                let inContent = recognizer.location(in: scrollView)
                coordinator.origin = CGPoint(x: inContent.x - point.x, y: inContent.y - point.y)
                coordinator.follow()
            }
            if let index = index(point) { onSlide(.began(index)) }
        case .changed:
            if let index = index(point) { onSlide(.moved(index)) }
        case .ended, .cancelled, .failed:
            coordinator.stop()
            onSlide(.ended)
        default:
            break
        }
    }
}

/// A one-finger pan that only begins sideways: up or down, it gives way at once, and the scroll view it sits in
/// waits for it to.
final class SidewaysPan: UIPanGestureRecognizer {
    private var start: CGPoint?

    /// The scroll view the touch is in.
    var enclosingScrollView: UIScrollView? {
        var view = self.view
        while let current = view {
            if let scrollView = current as? UIScrollView { return scrollView }
            view = current.superview
        }
        guard let window = self.view?.window else { return nil }
        var hit = window.hitTest(location(in: window), with: nil)
        while let current = hit {
            if let scrollView = current as? UIScrollView { return scrollView }
            hit = current.superview
        }
        return nil
    }

    override func shouldBeRequiredToFail(by other: UIGestureRecognizer) -> Bool {
        if other is UIPanGestureRecognizer, other.view is UIScrollView { return true }
        return super.shouldBeRequiredToFail(by: other)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        start = touches.first.map { $0.location(in: nil) }
        super.touchesBegan(touches, with: event)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        if state == .possible, let start, let point = touches.first?.location(in: nil) {
            let dx = abs(point.x - start.x), dy = abs(point.y - start.y)
            if max(dx, dy) > 8, dy > dx {
                state = .failed
                return
            }
        }
        super.touchesMoved(touches, with: event)
    }

    override func reset() {
        start = nil
        super.reset()
    }
}

/// The bottom bar of the wall, sized and placed like the system's bottom search field and Siri's corner buttons.
/// At rest: Review, the long glass field and AI. While typing, the field widens over Review's place and a Close circle
/// takes AI's, as Messages swaps in its close button when search starts. Return adds what was typed, and the keyboard
/// stays up for the next word.
struct InputBar: View {
    @Binding var text: String
    var onSubmit: () -> Void
    var onReview: () -> Void
    var onAI: () -> Void
    /// Told just before the field takes the keyboard, whose coming then holds the main thread.
    var onBeginEditing: () -> Void = {}
    /// With the bars down the side of the screen: the field alone, Review and Ask AI being in the column, called up by
    /// Add a Word there and taking the keyboard as it comes.
    var alone = false
    /// The side of the screen the column runs down (iPhone Duo), if the bar reaches into it (`KeyboardRidingBar`): its
    /// end there keeps to the column's middle, Close on the trailing side, and the field on the leading one, in the left
    /// half of Split View, Close staying at the bar's other end, as Settings' does beside its search field in both.
    var column: HorizontalEdge?
    /// How far in from the sides it stands with no keyboard under it.
    var restingInset = WallMetrics.barInset
    /// Alone, how many times Add a Word has called the field up: it takes the keyboard as it comes and at each call
    /// after. Taken as it appeared instead, it was now and then not told, and stayed without the keyboard, and so unseen
    /// (user, 2026-10-31, on the phone: "点击加号…没有输入框"). Either way it is told again as it goes (hosted in UIKit,
    /// `KeyboardRidingBar`), when it is to leave the keyboard alone (`KeyboardPresence.isFieldOut`).
    var summons = 0
    /// Whether the field has the keyboard.
    @State private var focused = false
    @State private var dictation = Dictation.shared
    /// This bar, to `Dictation`.
    @State private var dictating = UUID().uuidString
    /// Alone, it shows with the keyboard, fading in as the keyboard sets off up and out as it sets off down, so it rides
    /// up and down with it rather than standing at the foot of the screen before and after; and there while it is typed
    /// into with no keyboard on the screen (`KeyboardPresence`).
    private var withKeyboard: Bool {
        let keyboard = KeyboardPresence.shared
        return keyboard.isUp || keyboard.isElsewhere && !keyboard.isEnding
    }
    /// Follows `focused` inside an animation of its own. Left to the keyboard's timing, Review vanished in a single
    /// frame on the way in, and on the way out it sometimes grew out of the field and slid across its placeholder.
    @State private var typing = false
    /// Whether it is as it is while typing: alone, from first to last. Turned into it as it came and out of it as it went,
    /// its Close was seen coming after it and going before it, and its microphone sliding out from under the Close.
    private var asTyping: Bool { typing || alone }
    @Namespace private var glass

    var body: some View {
        GlassEffectContainer(spacing: WallMetrics.barSpacing) {
            HStack(spacing: WallMetrics.barSpacing) {
                entryBar
            }
            .frame(height: WallMetrics.barHeight)
            // The whole bar takes taps, so none falls through to a card behind.
            .contentShape(.rect)
        }
        .padding(.leading, side(.leading))
        .padding(.trailing, side(.trailing))
        // It fades in as it is to stand, rather than closing in on it as it does.
        .animation(nil, value: KeyboardPresence.shared.isElsewhere)
        .opacity(alone && !withKeyboard ? 0 : 1)
        // Where the bar stands is `KeyboardRidingBar`'s doing: resting, it reaches into the home indicator's safe area
        // like the system's (34 pt there, 27.5 pt from the screen's edge); over the keyboard it sits 8 pt above the
        // keys, and goes from the one to the other with the keyboard.
        .onChange(of: focused) {
            WallLog.note("focused \(focused)")
            withAnimation(.smooth) { typing = focused }
        }
        .onChange(of: summons, initial: true) { if alone, KeyboardPresence.shared.isFieldOut { focused = true } }
    }

    /// How far in from a side it stands.
    private func side(_ edge: HorizontalEdge) -> CGFloat {
        if column == edge { return WallMetrics.columnMiddle - WallMetrics.barHeight / 2 }
        return asTyping && !KeyboardPresence.shared.isElsewhere ? WallMetrics.barInsetOverKeyboard : restingInset
    }

    /// Review, the field, and AI; while typing, the field and Close.
    @ViewBuilder
    private var entryBar: some View {
        if !asTyping {
            circle(Image(systemName: "rectangle.stack"), label: "Review", id: "review") {
                stopListening()
                onReview()
            }
        }
        HStack(spacing: 0) {
            // As tall as the capsule and from its round end, for its text to fade out along the bend (`FadeMask`).
            WordField(placeholder: placeholder, text: $text, focused: $focused, onSubmit: onSubmit,
                      onBeginEditing: onBeginEditing)
                .frame(maxHeight: .infinity)
            // What was said comes up in the field with the keyboard, to be looked over and added with Return. Alone, the
            // field takes the keyboard back after a message, as it shows only with it.
            DictationButton(owner: dictating, text: $text, asWords: true,
                            onDictated: { focused = true }, onTold: { if alone { focused = true } })
        }
            .padding(.trailing, 5)
            .frame(height: WallMetrics.barHeight)
            // The whole capsule takes the tap, so a tap near its edge can't fall through to a card behind.
            .contentShape(.capsule)
            .onTapGesture { focused = true }
            .glassEffect(.regular.interactive(), in: .capsule)
            .glassEffectID("field", in: glass)
        if asTyping {
            circle(Image(systemName: "xmark"), label: "Close", id: "close") {
                stopListening()
                text = ""
                focused = false
            }
        } else {
            circle(Image(.ask), label: "Ask AI", id: "ai") {
                stopListening()
                onAI()
            }
        }
    }

    /// Listening stops, keeping nothing, as the bar is closed or left for Review or Ask AI: left, it went on unseen
    /// under them, to put what it heard in the field a minute later.
    private func stopListening() {
        if dictation.owner == dictating || dictation.telling == dictating { dictation.cancel() }
    }

    private var placeholder: String {
        switch dictation.owner == dictating ? dictation.phase : .idle {
        case .idle: String(localized: "Add a word")
        case .recording: String(localized: "Listening…")
        case .transcribing: String(localized: "Writing it down…")
        }
    }

    /// A 48 pt glass circle, the height of the field, like the circle Messages shows beside its search field.
    private func circle(_ symbol: Image, label: LocalizedStringKey, id: String,
                        style: AnyShapeStyle = AnyShapeStyle(.primary), action: @escaping () -> Void) -> some View {
        Button(action: action) {
            circleFace(symbol, id: id, style: style)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func circleFace(_ symbol: Image, id: String, style: AnyShapeStyle = AnyShapeStyle(.primary)) -> some View {
        symbol
            .font(.system(size: 19, weight: .medium))
            .foregroundStyle(style)
            .frame(width: WallMetrics.barHeight, height: WallMetrics.barHeight)
            .contentShape(.circle)
            .glassEffect(.regular.interactive(), in: .circle)
            .glassEffectID(id, in: glass)
            // Circles fade in and out where they stand, the way the user liked best, instead of growing out of
            // the field or being swallowed by it.
            .glassEffectTransition(.materialize)
    }
}

/// The wall's UIKit scroll view, and what carries its glide through the keyboard's coming, kept out of the view's state.
private final class WallScroll {
    weak var view: UIScrollView?
    var carrier: GlideCarrier?

    init(at word: UUID?) { kept = word.map(Place.card) }

    func found(_ scrollView: UIScrollView) {
        guard scrollView !== view else { return }
        view = scrollView
        carrier = GlideCarrier(scrollView)
        scrollView.leaveKeyboardAside()
    }

    enum Place {
        /// How far down its words: 0 its top, 1 its end.
        case place(CGFloat)
        /// At a word's card, wherever that is with as many to a row as there is room for.
        case card(UUID)
    }

    /// Where the wall stood as the room for it began to change, iPhone Duo opened, closed or turned, or the card it is to
    /// stand at (`HomeView.stand`). Kept for half a second past the last change, the wall standing there each time it is
    /// laid out. The system takes it through three or four rooms on the way, one of them four cards wide, going down as
    /// far in each as the last was wide of it, and left it at other words, or back at its top (found 2026-12-25).
    var kept: Place?
    private var forgetting: Task<Void, Never>?

    /// Keeps the wall where it stands, or at another place, while the room for it changes.
    func keepPlace(_ other: Place? = nil) {
        if let other { kept = other } else if kept == nil { kept = (view?.place).map(Place.place) }
        forgetting?.cancel()
        forgetting = Task { [weak self] in
            try? await Task.sleep(for: .seconds(0.5))
            guard !Task.isCancelled else { return }
            self?.kept = nil
        }
    }
}

/// The room the wall keeps under its last cards for the home indicator, the bar, and the keyboard while it is up: the
/// bar's height and its gap over the keys, the same with the keyboard up or away (at rest the bar sits 14.5 pt lower,
/// in the home indicator's room, and the last cards simply end that much higher). A fixed room never changes under a
/// finger, and costs nothing as the keyboard moves: following the keyboard frame by frame, it redrew the wall's inset
/// on every frame of the keyboard's way (measured on the phone, 2026-10-09: 12–14 ms of the main thread a frame as the
/// keyboard went down, against a budget of 8).
private struct BarRoom: View {
    var keyboard: KeyboardRoom
    /// How many bars stand at the foot of the wall, one over another (`HomeView.barsAtFoot`).
    var bars = 1
    /// Whether the field over the keyboard comes on top of them, the bar being elsewhere.
    var field = false
    /// How far the wall goes on under the foot of the screen (`WallMetrics.staggerRoom`).
    var under: CGFloat = 0

    var body: some View {
        Color.clear.frame(height: WallMetrics.homeIndicator + under + Self.room(bars: bars)
                              + Self.room(keyboard: keyboard.room, field: field))
    }

    /// What the bars take of it, over the home indicator's.
    static func room(bars: Int) -> CGFloat {
        CGFloat(bars) * (WallMetrics.barHeight + WallMetrics.barInsetOverKeyboard)
    }

    /// What a keyboard reaching `keyboard` above the home indicator takes, with the field it brings. (The field's, on
    /// iPhone Duo's cover, came in an animation of its own as the field did, laying the wall out on every frame of the
    /// keyboard's way: 2026-12-25.)
    static func room(keyboard: CGFloat, field: Bool) -> CGFloat {
        keyboard > 0 ? keyboard + (field ? room(bars: 1) : 0) : 0
    }
}

/// How far the keyboard reaches above the home indicator, while the wall makes room for it: read by `BarRoom` alone, so
/// the room changing as the keyboard comes and goes redraws the room, not the wall. Redrawn, the wall took ~35 ms of the
/// phone's main thread (2026-10-09) just as the keyboard's coming held it for ~150.
@Observable
private final class KeyboardRoom {
    var room: CGFloat = 0
}

/// The field words are added through: UIKit's, so that Return adds what was typed and the keyboard simply stays up
/// for the next word (user, 2026-10-07: "发出去了之后，键盘应该不自己收起来…才能方便我这个持续的输入新的单词"), on the
/// keyboard's own return key rather than a check mark ("我们把回车当成输入来用就可以了，而不是这个对勾"). SwiftUI's field
/// ends its editing on Return, and taking the focus back at once brought the keyboard down and up again ("它会掉下去一下，
/// 然后再上来一下"). The caret is in the text's own colour, black (white in dark mode), never the system's blue.
/// A text field that takes the keyboard as soon as it can: asked for it before it is in a window, as it arrives in one
/// (`WordField`). Asked once only, it stayed without the keyboard when the ask came first (Add a Word on the phone).
final class SummonedField: UITextField {
    var wantsKeyboard = false

    private static weak var shown: SummonedField?
    /// Whether what is typed goes to such a field.
    static var isTypedInto: Bool { shown?.isFirstResponder == true }

    /// Where the text starts, as far in from the capsule's round end as the field's padding put it, and how far before
    /// the microphone text running on past the field's end fades out.
    static let leading: CGFloat = 20
    static let trailingFade: CGFloat = 20

    private let fade = FadeMask()
    private weak var editor: UIScrollView?
    private var watching: [NSKeyValueObservation] = []

    /// Up to the field's end, with no room kept there for the fade: typing at the end, the last letters go right up to
    /// the microphone (user, 2026-11-01, of the 20 pt kept: "这个空档的话有必要吗？我总觉得没啥大必要").
    override func textRect(forBounds bounds: CGRect) -> CGRect {
        bounds.inset(by: UIEdgeInsets(top: 0, left: Self.leading, bottom: 0, right: 0))
    }

    override func editingRect(forBounds bounds: CGRect) -> CGRect { textRect(forBounds: bounds) }
    override func placeholderRect(forBounds bounds: CGRect) -> CGRect { textRect(forBounds: bounds) }

    override func layoutSubviews() {
        super.layoutSubviews()
        unclip()
        fade.lay(in: bounds, fading: Self.trailingFade)
        if layer.mask !== fade { layer.mask = fade }
        fadeEnd()
    }

    /// The text scrolled out of its rect is drawn whole, for the mask to fade it out at the field's ends. The scroll view
    /// it is in (UIKit's field editor) cuts it off at the rect's ends again each time it lays itself out, as the caret
    /// moves or the text changes, and after the field has laid itself out, so it is let show again as soon as it does.
    private func unclip() {
        guard let editor = subviews.lazy.compactMap({ $0 as? UIScrollView }).first, editor !== self.editor else { return }
        self.editor = editor
        editor.clipsToBounds = false
        watching = [
            editor.observe(\.clipsToBounds) { editor, _ in
                MainActor.assumeIsolated { if editor.clipsToBounds { editor.clipsToBounds = false } }
            },
            // Scrolled, or grown or shrunk: whether text now runs on past the end.
            editor.observe(\.contentOffset) { [weak self] _, _ in MainActor.assumeIsolated { self?.fadeEnd() } },
            editor.observe(\.contentSize) { [weak self] _, _ in MainActor.assumeIsolated { self?.fadeEnd() } },
        ]
    }

    /// The end fades out only while there is more text past it, and not over the caret: the field's end is otherwise
    /// where the text ends, or where it is being typed, and shows whole.
    func fadeEnd() {
        guard let editor else { return }
        let runsOn = editor.contentOffset.x + editor.bounds.width < editor.contentSize.width - 1
        let caret = selectedTextRange.map { convert(caretRect(for: $0.end), from: textInputView) }
        fade.fadesEnd(runsOn && (caret?.maxX ?? 0) <= bounds.width - Self.trailingFade)
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil else { return }
        Self.shown = self
        if wantsKeyboard, !isFirstResponder { becomeFirstResponder() }
    }

    /// Given up, it isn't asked for again by the field's moving on its way out.
    override func resignFirstResponder() -> Bool {
        wantsKeyboard = false
        guard super.resignFirstResponder() else { return false }
        KeyboardPresence.shared.isTypedInto(false)
        return true
    }

    override func becomeFirstResponder() -> Bool {
        guard super.becomeFirstResponder() else { return false }
        KeyboardPresence.shared.isTypedInto(true)
        return true
    }
}

/// The word field's text fading out at its two ends rather than cut off there: along the capsule's round end at the
/// start, as a running track bends (user, 2026-11-01: "左边的话…左边的半圆的这种…跑道型的这种渐变"), and straight
/// across before the microphone at the other ("麦克风那边…竖直的渐变").
private final class FadeMask: CALayer {
    private let bend = CAGradientLayer()
    private let middle = CALayer()
    private let end = CAGradientLayer()
    private var endFades = false

    override init() {
        super.init()
        bend.type = .radial
        bend.startPoint = CGPoint(x: 0.5, y: 0.5)
        bend.endPoint = CGPoint(x: 1, y: 1)
        bend.colors = [UIColor.white.cgColor, UIColor.white.cgColor, UIColor.clear.cgColor]
        middle.backgroundColor = UIColor.white.cgColor
        end.startPoint = CGPoint(x: 0, y: 0.5)
        end.endPoint = CGPoint(x: 1, y: 0.5)
        end.colors = [UIColor.white.cgColor, UIColor.white.cgColor]
        [bend, middle, end].forEach(addSublayer)
    }

    /// Whether the end fades out, or shows whole up to the field's end.
    func fadesEnd(_ fades: Bool) {
        guard fades != endFades else { return }
        endFades = fades
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.2)
        end.colors = [UIColor.white.cgColor, (fades ? UIColor.clear : UIColor.white).cgColor]
        CATransaction.commit()
    }

    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { fatalError("Not from a coder.") }

    /// For a field as tall as its capsule, starting at the capsule's round end.
    func lay(in bounds: CGRect, fading: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        frame = bounds
        let radius = bounds.height / 2
        bend.frame = CGRect(x: 0, y: 0, width: bounds.height, height: bounds.height)
        // Whole within 11 pt of the bend's centre, so a line's own height is, gone 2 pt short of the capsule's edge.
        bend.locations = [0, NSNumber(value: 11 / radius), NSNumber(value: (radius - 2) / radius)]
        middle.frame = CGRect(x: radius, y: 0, width: max(bounds.width - fading - radius, 0), height: bounds.height)
        end.frame = CGRect(x: bounds.width - fading, y: 0, width: fading, height: bounds.height)
        CATransaction.commit()
    }
}

struct WordField: UIViewRepresentable {
    var placeholder: String
    @Binding var text: String
    @Binding var focused: Bool
    var onSubmit: () -> Void
    var onBeginEditing: () -> Void = {}

    func makeUIView(context: Context) -> SummonedField {
        let field = SummonedField()
        field.placeholder = placeholder
        field.font = .preferredFont(forTextStyle: .body)
        field.adjustsFontForContentSizeCategory = true
        field.tintColor = .label
        field.autocapitalizationType = .none
        field.autocorrectionType = .no
        field.returnKeyType = .default
        field.delegate = context.coordinator
        field.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .editingChanged)
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateUIView(_ field: SummonedField, context: Context) {
        context.coordinator.parent = self
        if field.placeholder != placeholder { field.placeholder = placeholder }
        // Words being composed (pinyin, say) aren't the field's text yet: left alone until they are.
        if field.markedTextRange == nil, field.text != text { field.text = text }
        field.wantsKeyboard = focused
        if focused, !field.isFirstResponder {
            // Only if it is still to have it by then. As the field gives the keyboard up, the bar is drawn once more
            // before that is known here, and what was asked for then took the keyboard back, over the sheet that a first
            // word brings up, half of it hidden (found 2026-12-25).
            let coordinator = context.coordinator
            DispatchQueue.main.async { if coordinator.parent.focused { field.becomeFirstResponder() } }
        } else if !focused, field.isFirstResponder {
            DispatchQueue.main.async { field.resignFirstResponder() }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: WordField
        #if DEBUG
        private var stalled = Date.distantPast
        #endif

        init(_ parent: WordField) { self.parent = parent }

        @objc func changed(_ field: UITextField) {
            guard field.markedTextRange == nil else { return }
            parent.text = field.text ?? ""
        }

        /// Adds the word and keeps the keyboard.
        func textFieldShouldReturn(_ field: UITextField) -> Bool {
            parent.text = field.text ?? ""
            parent.onSubmit()
            return false
        }

        func textFieldShouldBeginEditing(_ field: UITextField) -> Bool {
            parent.onBeginEditing()
            #if DEBUG
            // `-stallKeyboard <ms>` holds the main thread as the keyboard comes, as long as it is held on the phone, for
            // checking in the simulator what a glide does meanwhile.
            let stall = UserDefaults.standard.double(forKey: "stallKeyboard")
            if stall > 0, !field.isFirstResponder, Date.now.timeIntervalSince(stalled) > 1 {
                stalled = .now
                usleep(useconds_t(stall * 1000))
            }
            #endif
            return true
        }

        func textFieldDidBeginEditing(_ field: UITextField) {
            if !parent.focused { parent.focused = true }
        }

        /// The caret moved, perhaps to the field's end, where it shows whole.
        func textFieldDidChangeSelection(_ field: UITextField) {
            (field as? SummonedField)?.fadeEnd()
        }

        func textFieldDidEndEditing(_ field: UITextField) {
            if parent.focused { parent.focused = false }
        }
    }
}
