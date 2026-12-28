import Combine
import SwiftData
import SwiftUI

/// Review: the wall's cards one at a time, as many as the user likes, whenever they like, with no counts and no end (user,
/// 2026-10-07: "每天可以无限刷…不要格外在意每天刷了多少个，他就是想起来了就刷着玩玩"). First the words of the day, the same
/// all day (`ReviewPlan`), each until it is remembered (`ReviewQueue`); and for whoever goes on, more of them. A card
/// asks with the English alone, to recall what it means, or for something the user didn't know how to say, with its
/// meaning in Chinese, to recall the English (`Word.asksForEnglish`); a tap shows the answer where the card stands
/// (`ReviewCard`). Swiping right says it was remembered and left that it wasn't, either way with the answer seen or not.
/// The cards are a squared deck: the next lies exactly under the one in play, so it shows only as that one
/// is pulled aside; answered, the top card flies off the way it was thrown, and the next is already there, at once
/// swipeable. Every card is opaque behind its glass, so nothing of one shows through another. The deck casts one
/// shadow, its own, the same under every card at rest; a card casts one of its own only while it is off the deck.
///
/// The swipe is made to feel like handling a real card, good to do for its own sake (user, 2026-10-07: "我还是希望能让
/// 整个这个 swipe 的这个过程的话 more addictive…so plain"): the card is picked up as the finger starts to move, lifting a
/// touch and casting its own shadow; it turns a little with the pull, as a card held at its foot does; as letting go
/// comes to answer, it clicks a little further on; thrown, it flies off as fast as it was thrown; let go short, it
/// springs back onto the deck with a slight wobble. The deck under it lies still: the next card rising to meet the
/// finger was tried and taken out (user, 2026-10-07: "要不这个往前迎接的这个动作，不要有"). One tap under the finger per card, as it is answered, however it is answered, and none otherwise
/// ("无论成功还是失败，我都希望它只对应着一次震动": a tap on picking up and another on clicking on made two or three).
/// Nothing is drawn to say which way a pull answers: a tint on the card and a mark beside it were turned down.
/// The English is read aloud as the answer shows, whichever side the card asked with, in silent mode too
/// (user, 2026-10-07: "哪怕就是卡片的提示是英文，也得我们点完了之后再把这个英文发出声音来"; an English card used to read
/// itself as it came up; 2026-12-18: "静音时候的声音呢？").
///
/// Held, the card in play zooms out into its word's page, as the wall's cards open theirs, with a tap under the finger,
/// and the page closes back into it with ✕ (user, 2026-10-09: "变成这个卡片的长按…自动放大成整页…和首页一样的效果").
/// Every ✕ is at the top left ("左右叉叉都统一在左上角吧"); the menu at the top right leaves the word out of review from
/// now on, when the card falls off the deck.
///
/// A deck Ask AI handed over (`Chat.Deck`) is reviewed just the same, among its cards alone, all of them the day's, due or
/// not: endlessly, every answer counted as review (user, 2026-10-18: "跟…最主要的复习卡片一样的，是处于一个无限刷的状态的。
/// 但是有进度，建议直接复用"; it first ended once each card was remembered). Its ring is the share of its cards remembered
/// today, so it starts where the day's review left them, and goes back as one is forgotten.
struct ReviewView: View {
    /// The deck handed over that is reviewed, or none for review itself.
    var handed: Chat.Deck?

    init(deck: Chat.Deck? = nil) {
        handed = deck
    }

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase

    @State private var queue = ReviewQueue()
    /// The words that can come up (`ReviewQueue.pool`), read from the store as review opens, and again as it is come back
    /// to and as words come from iCloud (`refresh`). Never while cards are being swiped, and answers are written to the
    /// store only once the swiping pauses (`writeWhenPaused`): saving each answer as it was given made the store fetch
    /// every word again, for review and for the wall under it, 20–40 ms each time on the phone, which landed in the
    /// middle of the next swipe whenever the user swiped quickly (measured 2026-10-07).
    @State private var pool: [Word] = []
    @State private var words: [UUID: Word] = [:]
    @State private var loaded = false
    /// How firmly each word is remembered as review goes: read from the words as review opens, kept up to date here
    /// as answers are given, and written to the words answered since the last write (`unwritten`).
    @State private var states: [UUID: Recall.State] = [:]
    @State private var unwritten: Set<UUID> = []
    /// Reading the words again once the swiping pauses (`refreshWhenPaused`).
    @State private var refreshing: Task<Void, Never>?
    /// How the day stands, for the ring at the bottom left (`TodayRing`): measured as review opens and after each answer
    /// (`measure`).
    @State private var today = Recall.Today(goal: Recall.defaultGoal)
    /// The words to remember each day, set from the ring (`DailyGoalSheet`).
    @AppStorage(Recall.goalKey) private var dailyGoal = Recall.defaultGoal
    @State private var settingGoal = false
    /// The days in a row with the goal met (`ReviewHistory`), for the flame at the top; and its calendar, open.
    @State private var streak = 0
    @State private var showingStreak = false
    /// The day's goal reached, and again (`Recall.celebrates`): confetti over the screen (`Celebration`), each since when.
    @State private var celebrations: [Date] = []
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Answers given, to tell when the swiping has paused.
    @State private var answers = 0
    /// The card in play, the one under it that comes next, and answered cards on their way off.
    @State private var top: ReviewQueue.Card?
    @State private var under: ReviewQueue.Card?
    @State private var leaving: [ReviewQueue.Card] = []
    /// The card under the finger, picked up off the deck.
    @State private var held: Int?
    /// Where the deck is on the screen: how far a card must go to be off it, and what a card's turn is measured
    /// against.
    @State private var deck: CGRect = .zero
    /// How far the finger has got from where it touched the card: a touch that never moved is a tap.
    @State private var travel: CGFloat = 0
    /// Whether a finger is on the card, however its touch ends: one the system takes away ends no gesture.
    @GestureState private var touching = false
    /// Each touch counted as it starts and ends, so a hold waits on its own touch; and whether the touch in progress
    /// has opened the word's page, when letting go of it does nothing more.
    @State private var touches = 0
    @State private var opening = false
    /// By card: where it is, pulled or thrown aside; how far it has clicked on past the point where letting go
    /// answers; since when it shows its answer; and whether its example, in place of its picture, and since when.
    @State private var offsets: [Int: CGSize] = [:]
    @State private var detents: [Int: CGFloat] = [:]
    @State private var revealed: [Int: Date] = [:]
    @State private var swaps: [Int: ExampleSwap] = [:]
    /// The one tap under the finger per card, as it is answered, and how hard: as hard as the throw.
    @State private var throwCount = 0
    @State private var throwStrength = 0.7
    /// The card whose word's page is open over the deck.
    @State private var opened: ReviewQueue.Card?
    /// What a card zooms out of into its word's page, and back into.
    @Namespace private var zoom
    /// Where the bottom of the screen is: how far a card falls to be off it.
    @State private var screenBottom: CGFloat = 0
    #if DEBUG
    /// The user's own words to say aloud (`SayView`), open over review.
    @State private var saying = false
    #endif

    @Environment(\.verticalBar) private var verticalBar
    @Environment(\.columnEdge) private var columnEdge
    @Environment(\.addInColumn) private var addInColumn
    @Environment(\.horizontalSizeClass) private var widthClass
    /// As a tab (iPhone Duo): nothing to close, and the ring in the bar with its menu, the tabs being at the foot.
    @Environment(\.asTab) private var asTab
    @Environment(\.addWord) private var addWord
    @Environment(\.layoutDirection) private var layoutDirection
    private let speech = Speech.shared
    /// What review reads aloud unasked: nothing on the card lights up for it.
    private static let reader = "review"
    /// How far a card is pulled, or would carry on if let go, before letting go answers it.
    private static let threshold: CGFloat = 110
    /// The hint under the card: its height, its gap from the card, and the room both take, kept above the card too.
    private static let hintHeight: CGFloat = 40
    private static let hintGap: CGFloat = 24
    private static var hintRoom: CGFloat { hintGap + hintHeight }
    /// What is kept under the card, and above it: the hint's room, and the ring's under it where that is in the corner.
    /// Only the smallest iPhone is too short for both as it is: its hint had the ring over its first word (found
    /// 2026-12-25). On iPhone Duo's inner screen the ring is far out at the side.
    private var room: CGFloat {
        let ringBelow = !verticalBar && !asTab && widthClass != .regular
        return Self.hintRoom + (ringBelow ? 8 + WallMetrics.barHeight + WallMetrics.barInset : 0)
    }
    /// The card's width on the widest iPhone, 440 pt less its margins.
    private static let largestCard: CGFloat = 392
    /// What the card's glass makes of its opaque back, in the light and in the dark, as measured on the screen.
    private static let face = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(white: 32 / 255, alpha: 1)
            : UIColor(red: 250 / 255, green: 250 / 255, blue: 1, alpha: 1)
    })

    /// How far the card in play has been pulled aside.
    private var pull: CGSize { top.flatMap { offsets[$0.serial] } ?? .zero }

    /// Whether letting go now answers.
    private var armed: Bool { held != nil && held == top?.serial && abs(pull.width) > Self.threshold }

    /// Whether there are no cards left: none to review, or the last one has fallen off the deck.
    private var empty: Bool { loaded && top == nil && leaving.isEmpty }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // The card itself in the middle, the hint under it having no say in where it stands: as much room is
                // kept above the card as the hint takes below it (user, 2026-10-31: "上下居中的时候不应该考虑什么'tap
                // the card'这一行小字啊？它是应该直接居中才对啊"; centred together with the hint, the card stood 32 pt
                // above the middle).
                Spacer(minLength: room)
                ZStack {
                    // The deck's shadow, under everything and always the same, whatever cards come and go above it,
                    // until there are none.
                    Color.clear
                        .aspectRatio(CardMetrics.aspect, contentMode: .fit)
                        .background(ReviewCard.shadow(opacity: empty ? 0 : 1))
                    // The deck, bottom up: the next card, the one in play, and answered cards flying off over it.
                    ForEach([under, top].compactMap { $0 } + leaving, id: \.serial) { card in
                        if let word = words[card.word] {
                            deckCard(card, word: word)
                        }
                    }
                }
                // The card itself, not the room it has: on the shortest screens it is narrower than that.
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { deck = $0 }
                // No larger than the largest iPhone has it: on iPhone Duo's inner screen it was as tall as the screen
                // let it be, the hint pressed against the bottom.
                .frame(maxWidth: Self.largestCard)
                // The hint just under the card, behind the deck, so a card drifting down as it goes passes over it
                // (user, 2026-10-07: "'tap the card'…难道不该在下面吗？怎么浮在最上方？"), as wide as the card's margins
                // let it be.
                .background(alignment: .bottom) {
                    hint
                        .opacity(empty ? 0 : 1)
                        .frame(height: Self.hintHeight)
                        .padding(.horizontal, -24)
                        .alignmentGuide(.bottom) { $0[.top] - Self.hintGap }
                }
                .padding(.leading, columnEdge == .leading ? WallMetrics.towardColumn : 24)
                .padding(.trailing, columnEdge == .trailing ? WallMetrics.towardColumn : 24)
                .zIndex(1)
                Spacer(minLength: room)
            }
            .frame(maxWidth: .infinity)
            // In the middle of the screen itself: the bar at the top is only its two buttons, floating, and below it
            // the card stood 40 pt low on a phone. Under a keyboard too: nothing is typed here, so one that comes over it
            // was called up in another window of the app, on an iPad, and made way for, it left the card no room at all
            // (found 2026-12-27).
            .ignoresSafeArea(edges: .vertical)
            .overlay {
                // Where the wall's Review button is, in the same glass, so review opens on what was tapped.
                if loaded && !empty && !verticalBar && !asTab {
                    ring
                        .padding(WallMetrics.barInset)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                        .ignoresSafeArea()
                }
            }
            .overlay {
                // With the bars down the side of the screen (iPhone Duo): at the foot of the column, under its ✕ and
                // More, where the wall keeps Review, rather than at the bottom left (user, 2026-10-31: "那个进度条，它怎么
                // 也还仍然在左下角呀，这也是不对的吧"). Placed by hand: the column takes only buttons with a symbol, and
                // a ring of our own as one went into a bar along the bottom instead.
                if loaded && !empty && verticalBar && !asTab {
                    GeometryReader { proxy in
                        // Down the middle of the column, as the system sets its buttons and the status bar there.
                        let size = UIWindow.shown?.bounds.size ?? .zero
                        let origin = proxy.frame(in: .global).origin
                        let onLeft = (columnEdge == .leading) == (layoutDirection == .leftToRight)
                        let x = onLeft ? WallMetrics.columnMiddle : size.width - WallMetrics.columnMiddle
                        ring
                            .position(x: x - origin.x,
                                      y: size.height - WallMetrics.barInset - WallMetrics.barHeight / 2 - origin.y)
                    }
                }
            }
            .overlay {
                // Once the last card has gone, fallen off the deck if it was left out.
                if empty {
                    ContentUnavailableView {
                        Label("Nothing to Review", systemImage: "rectangle.stack")
                    } description: {
                        Text("The words you add come up here.")
                    }
                    .transition(.opacity)
                }
            }
            .background {
                Color(.systemGroupedBackground)
                    .ignoresSafeArea()
                    .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxY } action: { screenBottom = $0 }
            }
            .toolbar {
                if !asTab {
                    ToolbarItem(placement: .topBarLeading) {
                        Button(role: .close) { dismiss() }
                    }
                }
                if top != nil {
                    ToolbarItem(placement: .topBarTrailing) { menu }
                }
                // The streak, a flame, coloured only while one runs, opening its calendar (`StreakSheet`; user, 2026-12-16:
                // "是不是加一个 Streak 的这个图标，然后点到那个图标上之后的话，有一个日历的弹窗"). How many days, only in there:
                // beside so small a symbol, the number crowded the bar (user, 2026-12-25: "这个一二三四在这个缩略的图标上面
                // 应该不要写吧，不然是不是会太乱了"). Not over a deck.
                if handed == nil, loaded {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Streak", systemImage: streak > 0 ? "flame.fill" : "flame") { showingStreak = true }
                            // Bars draw their symbols in their own colour, the flame's orange only from the button.
                            .tint(streak > 0 ? .orange : nil)
                            .popover(isPresented: $showingStreak) { StreakSheet().inPopover() }
                            .accessibilityValue("\(streak) days")
                    }
                }
                if addInColumn, let addWord {
                    ToolbarItem(placement: .bottomBar) { AddWordButton(action: addWord) }
                }
                // As a tab: next to its menu, where a corner is taken by the tabs. The column takes only buttons with a
                // symbol (the ring of our own went into a bar across the top), so it is the system's circle, drawn as far
                // round as today has come, its check once done, and going round again the one with a check in it
                // (`TodayRing`); it sets the goal, as the ring does.
                if asTab, loaded, !empty {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { settingGoal = true } label: {
                            Label {
                                Text("Today’s Review")
                            } icon: {
                                Image(systemName: today.progress >= 1 ? "checkmark"
                                        : today.rounds > 0 ? "checkmark.circle" : "circle",
                                      variableValue: today.progress >= 1 ? nil : max(today.progress, 0.02))
                                    .symbolVariableValueMode(.draw)
                                    .contentTransition(.symbolEffect(.replace))
                            }
                        }
                        .tint(.green)
                        .popover(isPresented: $settingGoal) { DailyGoalSheet().inPopover() }
                        .accessibilityValue(TodayRing.spoken(progress: today.progress, rounds: today.rounds))
                        .accessibilityHint("Sets the daily goal")
                    }
                }
            }
            // A deck's name over it; review itself has none.
            .navigationTitle(handed?.title ?? "")
            .navigationBarTitleDisplayMode(.inline)
        }
        // iPhone Duo opened or closed, what was out of a button goes in: the button is another one then, and a calendar
        // left to it came out by itself the next time the phone was opened, at the far side of the screen (2026-12-25).
        .onChange(of: verticalBar) {
            showingStreak = false
            settingGoal = false
        }
        // From the ring in the corner; as a tab, out of the one among its bar's buttons.
        .sheet(isPresented: asTab ? .constant(false) : $settingGoal) { DailyGoalSheet() }
        .overlay { celebration }
        .onChange(of: dailyGoal) { measure() }
        // The day ends while review is open: a new one's ring.
        .onChange(of: DayEnd.shared.today) { refresh() }
        // The word's page, zoomed out of the card and closed back into it: the page alone, to read.
        .fullScreenCover(item: $opened) { card in
            if let word = words[card.word] {
                NavigationStack {
                    WordPager(word: word, onClose: { opened = nil })
                }
                .modifier(ReadsVerticalBar())
                .navigationTransition(.zoom(sourceID: card.serial, in: zoom))
                // Closed with ✕ alone: the zoom's own swipe from the edge closed it too ("它不是一个左滑的逻辑").
                .interactiveDismissDisabled()
            }
        }
        #if DEBUG
        .fullScreenCover(isPresented: $saying) { SayView().modifier(ReadsVerticalBar()) }
        #endif
        // A card coming to answer clicks on a little, and back as it no longer would.
        .onChange(of: armed) { _, isArmed in
            guard let held, held == top?.serial else { return }
            withAnimation(.spring(duration: 0.3, bounce: 0.45).speed(Self.pace)) {
                detents[held] = isArmed ? (pull.width > 0 ? 14 : -14) : 0
            }
        }
        .sensoryFeedback(trigger: throwCount) { _, _ in .impact(flexibility: .solid, intensity: throwStrength) }
        // A tap as a held card opens its page, as a long press gives across the system (user, 2026-10-09: "卡片长按出来要有
        // 振动效果么？"): without it the half second held felt like nothing happening.
        .sensoryFeedback(.impact(weight: .medium), trigger: opened) { old, new in old == nil && new != nil }
        .onChange(of: scenePhase) { _, phase in
            // Come back to: what was added, deleted or reviewed on another device meanwhile, and a new day's ring.
            if phase == .active { refresh() } else { write() }
        }
        .onChange(of: CloudSync.shared.imports) { refreshWhenPaused() }
        // A word deleted on this device while review is open goes from it at once.
        .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave).receive(on: DispatchQueue.main)) { _ in
            if words.values.contains(where: \.isGone) { refresh() }
        }
        // A touch the system took away (a call, Control Center) ends with no gesture ending: the card held goes back
        // onto the deck. Looked at a moment later, once a gesture that did end has been dealt with.
        .onChange(of: touching) { _, touching in
            touches += 1
            guard !touching else { return hold() }
            DispatchQueue.main.async {
                opening = false
                travel = 0
                if let held, held == top?.serial { setDown(held, velocity: .zero) }
            }
        }
        .onAppear {
            // As a tab, come back to from the others (`asTab`): the wall may have changed since. Until 2026-12-22 the
            // words stayed as they were when review was first opened: one deleted still came up, and one added never did.
            guard !loaded else { return refresh() }
            read()
            measure()
            measureStreak()
            loaded = true
            // The confetti's pictures drawn ahead, so the day's burst never waits for them.
            Task.detached(priority: .utility) { _ = ConfettiPicture.sheets }
            #if DEBUG
            // `-frameLog YES`: every frame of review noted for Documents/frames.txt (`FrameLog`); off otherwise, as it
            // kept every frame of a long review in memory.
            if UserDefaults.standard.bool(forKey: "frameLog") { FrameLog.shared.start() }
            // `-celebrationLab YES`: the day's confetti, three times over, over review.
            if UserDefaults.standard.bool(forKey: "celebrationLab") {
                Task {
                    for _ in 0..<3 {
                        try? await Task.sleep(for: .seconds(1.2))
                        celebrations.append(.now)
                        try? await Task.sleep(for: .seconds(Celebration.length))
                    }
                }
            }
            // `-openStreak YES`: the streak's calendar, open; `-streakDays <n>` notes that many days met, ending
            // yesterday, in an in-memory way only (nothing saved), to see a running streak.
            if UserDefaults.standard.bool(forKey: "openStreak") { showingStreak = true }
            // `-openReview YES -openSay YES`: the words to say aloud, over review.
            if UserDefaults.standard.bool(forKey: "openSay") { saying = SayDeck.isHere }
            if UserDefaults.standard.integer(forKey: "streakDays") > 0 { streak = UserDefaults.standard.integer(forKey: "streakDays") }
            // `-openReview YES -reviewWord <word>` starts review on that word.
            if let text = UserDefaults.standard.string(forKey: "reviewWord"),
               let word = pool.first(where: { $0.text == text }) {
                top = queue.start(with: word.id)
                dealUnder()
                // `-reviewPull <points> [-reviewLeft YES]` holds the card pulled that far aside, to look at the deck
                // under it (a negative argument would be read as another key).
                let pull = UserDefaults.standard.double(forKey: "reviewPull")
                let left = UserDefaults.standard.bool(forKey: "reviewLeft")
                if pull != 0, let top {
                    held = top.serial
                    offsets[top.serial] = CGSize(width: left ? -pull : pull, height: 0)
                }
                return
            }
            #endif
            top = deal()
            dealUnder()
        }
        .onDisappear {
            refreshing?.cancel()
            write()
            #if DEBUG
            FrameLog.shared.stop()
            #endif
        }
    }

    private func deckCard(_ card: ReviewQueue.Card, word: Word) -> some View {
        let isTop = card.serial == top?.serial
        let lifted = held == card.serial || leaving.contains(card)
        let offset = offsets[card.serial] ?? .zero
        // Turned with the pull, clockwise to the right, as a card held at its foot turns: a few degrees while it is
        // held, more as it flies.
        let turn = deck.width > 0 ? min(max(Double(offset.width / deck.width) * 8, -14), 14) : 0
        let scale = lifted ? 1.03 : 1
        let detent = detents[card.serial] ?? 0
        // Moved, turned and scaled as a picture of itself only, out of layout's sight: a drag changes nothing on it.
        return ReviewCard(word: word, revealed: revealed[card.serial] != nil, swap: swaps[card.serial])
            // Its opaque back once more, inside what the page zooms out of: that has its own colour behind the glass, at
            // rest too, and the glass is as light as what is behind it (on the wall's white the card was whiter than the
            // deck's).
            .background(CardShape().fill(Color(.systemGroupedBackground)))
            // What its word's page zooms out of, and closes back into, in the card's own shape and colour, as on the
            // wall. A page wider than the card, as on iPhone Duo's inner screen, shows that colour beside it on its way
            // back: in the screen's grey, the card had a slab standing out from under it (found 2026-12-25).
            .matchedTransitionSource(id: card.serial, in: zoom) { source in
                source
                    .background(Self.face)
                    .clipShape(RoundedRectangle(cornerRadius: deck.width * CardMetrics.radiusRatio, style: .continuous))
            }
            // Opaque behind its glass, so it looks as it does over the bare screen while hiding whatever card is under
            // it: nothing shows through, and what is covered is simply covered. It casts a shadow of its own only off
            // the deck. Kept out of the card itself, so picking it up changes nothing on it: the card's whole face was
            // worked out again as it was picked up, which cost the drag its first frames.
            .background(ReviewCard.shadow(opacity: lifted ? 1 : 0))
            .visualEffect { content, _ in
                content
                    .scaleEffect(scale)
                    .rotationEffect(.degrees(turn))
                    .offset(offset)
                    .offset(x: detent)
            }
            #if DEBUG
            .modifier(MotionProbe(offset: offset))
            #endif
            .allowsHitTesting(isTop)
            .gesture(swipe)
            .transition(.identity)
            .accessibilityAction(named: "Show Answer", reveal)
            .accessibilityAction(named: "View Details") { opened = top }
            .accessibilityAction(named: "Knew It") { answer(remembered: true, velocity: .zero) }
            .accessibilityAction(named: "Forgot") { answer(remembered: false, velocity: .zero) }
    }

    /// Under the card, for the first ten words reviewed: how review works. Nothing else, and never a count. (With
    /// nothing marking which way a pull answers, this is where the two directions are learnt.)
    @ViewBuilder
    private var hint: some View {
        // Always there: shown only for the first ten words, it was soon missed (user, 2026-10-08: "卡片下方的…关于这个
        // 卡片怎么用的文字说明怎么没有").
        Text("Tap the card to see the answer. Swipe right if you knew it, left if you didn’t.")
            .font(.footnote)
            // In the lighter grey of a placeholder it could hardly be read (1.7:1 on this ground, 2026-12-22).
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            // On one line where the screen has the room (iPhone Duo's inner screen): broken in two there, it left
            // "it, left if you didn't." by itself on the home indicator.
            .lineLimit(widthClass == .regular ? 1 : 2)
            // With larger text it is drawn as large as its room allows: cut short instead, it read "Tap the card to see
            // the answer. Sw…" on iPhone Duo's cover (found 2026-12-25).
            .minimumScaleFactor(0.3)
            .frame(width: widthClass == .regular ? WallMetrics.readableWidth : nil)
            .padding(.horizontal, 48)
    }

    /// Today's ring, which sets the day's goal when tapped (user, 2026-11-01: "点击这个 ring 的时候，我们可以去把这个 set
    /// goal 的设置页面给呼出来"); a deck's, its share of its cards, only shows.
    private var ring: some View {
        Button { settingGoal = true } label: {
            TodayRing(progress: today.progress, rounds: today.rounds, interactive: handed == nil)
        }
        .buttonStyle(.plain)
        .allowsHitTesting(handed == nil)
        .accessibilityHint(handed == nil ? "Sets the daily goal" : "")
    }

    /// Confetti over everything, the bars too.
    private var celebration: some View {
        ForEach(celebrations, id: \.self) { start in
            Celebration(start: start) { celebrations.removeAll { $0 == start } }
        }
    }

    /// The card in play's menu, at the top right, where the wall has its More: leaving the word out of review. (Its
    /// page, here at first, is the card's long press now.)
    private var menu: some View {
        Menu("More", systemImage: "ellipsis") {
            Button("Don’t Show Again", systemImage: "eye.slash") {
                if let top { leaveOut(top) }
            }
            #if DEBUG
            if SayDeck.isHere {
                Section {
                    Button("Pronunciation", systemImage: "waveform") { saying = true }
                }
            }
            #endif
        }
    }

    /// One gesture for a tap and a swipe, so a swipe let go short of answering is never taken for a tap too, which
    /// showed the answer and read it out (user, 2026-10-07): a touch that has moved more than a few points is a swipe,
    /// even if it comes back. Measured on the screen, not the card, which turns and moves under the finger.
    private var swipe: some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .global)
            .updating($touching) { _, touching, _ in touching = true }
            .onChanged { value in
                guard let top, !opening else { return }
                travel = max(travel, hypot(value.translation.width, value.translation.height))
                guard travel > 6 else { return }
                if held != top.serial {
                    // Picked up off the deck, uncovering the card under it, dealt now if the card thrown before is
                    // still on its way off.
                    dealUnder()
                    withAnimation(.snappy(duration: 0.22).speed(Self.pace)) { held = top.serial }
                    #if DEBUG
                    FrameLog.shared.mark("p")
                    #endif
                }
                // It follows the finger.
                offsets[top.serial] = value.translation
            }
            .onEnded { value in
                defer { travel = 0 }
                guard let top, !opening else { return }
                guard travel > 6 else { return reveal() }
                // Where it would come to rest, carried on by how fast it was moving when let go.
                let x = value.translation.width + value.velocity.width * 0.15
                guard abs(x) > Self.threshold else { return setDown(top.serial, velocity: value.velocity) }
                answer(remembered: x > 0, velocity: value.velocity)
            }
    }

    /// Back onto the deck, as fast as it was moving, settling with a slight wobble.
    ///
    /// The speed is the finger's along the card's way back, in lengths of that way. Taken from the sideways speed
    /// alone, a card pulled straight down, a point or two sideways, started back at many hundred lengths a second,
    /// and shot past the deck and back (user, 2026-10-08: "卡片往正下方滑动的时候，会产生一个诡异的回弹效果").
    private func setDown(_ serial: Int, velocity: CGSize) {
        let from = offsets[serial] ?? .zero
        withAnimation(.interpolatingSpring(duration: 0.5, bounce: 0.3,
                                           initialVelocity: Self.relative(velocity, from: from, to: .zero))
                      .speed(Self.pace)) {
            offsets[serial] = .zero
            detents[serial] = 0
            held = nil
        }
    }

    /// A finger held still on the card for half a second opens its word's page, zoomed out of the card, the finger
    /// still down; letting go of it then does nothing more.
    private func hold() {
        let touch = touches
        guard let card = top else { return }
        Task {
            try? await Task.sleep(for: .milliseconds(500))
            guard touches == touch, travel <= 6, top == card, opened == nil else { return }
            opening = true
            opened = card
        }
    }

    /// Shows the card's answer, the English read as it shows; tapped again, its example in place of its picture, and
    /// the picture again (user, 2026-11-01: "再点击一下的时候呢，图片变成例句加中文…会更方便我去学习一些"). The second tap
    /// used to ask again.
    private func reveal() {
        guard let top, let word = words[top.word] else { return }
        if revealed[top.serial] == nil {
            // The words asked with move into their place on a spring with the faintest settle.
            withAnimation(.spring(duration: 0.5, bounce: 0.12).speed(Self.pace)) { revealed[top.serial] = .now }
            read(word)
        } else if word.exampleLines != nil {
            swaps[top.serial] = (swaps[top.serial] ?? ExampleSwap()).turned(at: .now)
        }
    }

    /// The card is answered and goes, whether its answer was seen or not. (A card not remembered before its answer was
    /// shown used to spring back and show it, read aloud: the user took it for the swipe failing, or for a tap.)
    private func answer(remembered: Bool, velocity: CGSize) {
        guard let card = top, let word = words[card.word] else { return }
        // Kept here, and written to the word once the swiping pauses.
        let now = Date.now
        states[word.id] = Recall.reviewed(states[word.id], remembered: remembered, at: now)
        unwritten.insert(word.id)
        answers += 1
        let before = today
        measure()
        if handed == nil, !reduceMotion, Recall.celebrates(from: before, to: today, at: now) {
            // As the ring's line comes round into the check. Its first pieces fall into view a quarter of a second after
            // the burst; the fall is worked out meanwhile.
            celebrations.append(now.addingTimeInterval(0.35))
        }
        writeWhenPaused()
        #if DEBUG
        FrameLog.shared.mark("t")
        #endif
        // The one tap, as hard as the throw.
        let speed = abs(velocity.width)
        throwStrength = min(0.55 + Double(speed) / 5000, 1)
        throwCount += 1
        // Off the way it was thrown, carrying on at the speed it was let go at, speeding up evenly only if that was
        // slow, until no corner of it, turned any way, nor its shadow, is left on the screen: only then is it gone. It
        // carries its drift up or down. Sent off on a spring at a set pace, as it was, a card let go slowly leapt off at
        // over 4000 pt a second and was gone in a tenth of a second, seen in a dozen frames 30 pt apart, which looked
        // like a low frame rate (user, 2026-10-07: "是不是这个卡片消失得太早了，或者什么的，显得帧率低啊"). It doesn't
        // fade ("要不要做渐变消失…应该可能不要做"): a card thrown off a deck just goes.
        let side: CGFloat = remembered ? 1 : -1
        let from = offsets[card.serial] ?? .zero
        let reach = hypot(deck.width, deck.width / CardMetrics.aspect) / 2 * 1.03 + 40
        let out = side * (deck.midX + reach)
        let distance = abs(out - from.width)
        let start = min(max(side * velocity.width, 400), 4000)
        let end = max(start, 2800)
        let time = 2 * distance / (start + end)
        let to = CGSize(width: out, height: from.height + min(max(velocity.height * time, -300), 300))
        // Speed rising evenly from `start` to `end`: the curve leaves at `start` over the average speed. Left to a
        // SwiftUI animation, which runs a card setting off slowly at 80 frames a second before 120: moving the card
        // frame by frame at 120 throughout, from a display link, felt worse to the user (2026-10-07: "我觉得没有上上个
        // 版本好，就是80帧率的那个"), and so did pinning the screen at 120, which only made those frames 60.
        let lead = Double(2 * start / (start + end))
        withAnimation(.timingCurve(1 / 3, lead / 3, 2 / 3, (1 + lead) / 3, duration: Double(time)).speed(Self.pace)) {
            leaving.append(card)
            offsets[card.serial] = to
            held = nil
            advance()
        } completion: {
            leaving.removeAll { $0.serial == card.serial }
            offsets[card.serial] = nil
            detents[card.serial] = nil
            revealed[card.serial] = nil
            swaps[card.serial] = nil
            dealUnder()
        }
    }

    /// The word on the card in play is left out of review from now on, and its card falls off the deck.
    private func leaveOut(_ card: ReviewQueue.Card) {
        guard let word = words[card.word] else { return }
        word.hiddenFromReview = true
        // Saved once the card is off the screen: a save has the store fetch every word again.
        drop(card) { write() }
    }

    /// Off the deck and out of review: the card falls, as one let go of, from where it is, speeding up evenly from
    /// nothing until no corner of it, nor its shadow, is left on the screen. Down, not to a side, where it would read
    /// as an answer, and like a thrown card, it doesn't fade. The next card is already there under it, unless that was
    /// the same word, the only one left: another is dealt, or none.
    private func drop(_ card: ReviewQueue.Card, then gone: @escaping () -> Void) {
        queue.leaveOut(card.word)
        measure()
        if under?.word == card.word { under = nil }
        let from = offsets[card.serial] ?? .zero
        // From the middle of the card, lifted as it goes, past the bottom of the screen: half the card and its shadow.
        let reach = deck.height / 2 * 1.03 + 40
        let fall = max(screenBottom - deck.midY - from.height + reach, 0)
        // Leaving the screen as fast as a card thrown slowly does.
        let time = 2 * fall / 3200
        #if DEBUG
        FrameLog.shared.mark("d")
        #endif
        withAnimation(.timingCurve(1 / 3, 0, 2 / 3, 1 / 3, duration: Double(time)).speed(Self.pace)) {
            leaving.append(card)
            offsets[card.serial] = CGSize(width: from.width, height: from.height + fall)
            held = nil
            advance()
        } completion: {
            // The way an empty deck says so comes in, if this was the last card.
            withAnimation(.smooth(duration: 0.3)) { leaving.removeAll { $0.serial == card.serial } }
            offsets[card.serial] = nil
            detents[card.serial] = nil
            revealed[card.serial] = nil
            swaps[card.serial] = nil
            dealUnder()
            gone()
        }
    }

    /// The card under the one in play comes up into play, as it is. The card after it is dealt under it once the
    /// thrown card is off the screen, or as the card in play is picked up, if that comes first: dealt as the thrown
    /// card flew, making it cost the flight two or three frames.
    private func advance() {
        let next = under ?? deal()
        under = nil
        top = next
    }

    private func dealUnder() {
        guard top != nil, under == nil else { return }
        under = deal()
    }

    /// The next card, of a word the wall still has: one may have been deleted on another device since the words were read.
    private func deal() -> ReviewQueue.Card? {
        while let card = queue.next(after: top?.word, states: states, goal: goal, at: .now) {
            if words[card.word]?.isKept == true { return card }
            leave(card.word)
        }
        return nil
    }

    /// The word comes up no more.
    private func leave(_ word: UUID) {
        pool.removeAll { $0.id == word }
        queue.remove(word)
    }

    /// The words to remember today: the daily goal's, or a deck's every one.
    private var goal: Int { handed == nil ? dailyGoal : .max }

    /// How the day stands now.
    private func measure() { today = queue.today(states: states, goal: goal, at: .now) }

    /// Writes the answers given to their words and saves them, once no answer has come for 2 s and no card is held or
    /// moving; and as review closes, or the app leaves the screen.
    private func writeWhenPaused() {
        let given = answers
        Task {
            try? await Task.sleep(for: .seconds(2))
            guard answers == given, held == nil, leaving.isEmpty else { return }
            write()
        }
    }

    /// The words that can come up, and how firmly each is remembered, as the store has them now.
    private func read() {
        pool = ReviewQueue.pool(in: context, deck: handed)
        words = Dictionary(pool.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        states = words.compactMapValues(\.recall)
        queue.take(pool, states: states, handed: handed != nil, at: .now)
    }

    /// Takes in what the wall has become since the words were read: those added, deleted, left out or reviewed on another
    /// device. The card in play and the one under it stay, unless their words have gone or were reviewed elsewhere
    /// meanwhile, or the day they were dealt on has ended (`ReviewQueue.stands`).
    private func refresh() {
        guard loaded else { return }
        guard held == nil, leaving.isEmpty, opened == nil else { return refreshWhenPaused() }
        refreshing?.cancel()
        write()
        let before = states
        read()
        func stands(_ card: ReviewQueue.Card) -> Bool {
            queue.stands(card, shown: revealed[card.serial], changed: states[card.word] != before[card.word], at: .now)
        }
        if let card = under, !stands(card) { under = nil }
        if let card = top, !stands(card) {
            revealed[card.serial] = nil
            swaps[card.serial] = nil
            top = nil
        }
        if top == nil { advance() }
        dealUnder()
        measure()
        measureStreak()
    }

    /// `refresh`, once no answer has come for 2 s and no card is held, moving or open.
    private func refreshWhenPaused() {
        refreshing?.cancel()
        refreshing = Task {
            var given: Int
            repeat {
                given = answers
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled else { return }
            } while answers != given || held != nil || !leaving.isEmpty || opened != nil
            refresh()
        }
    }

    private func write() {
        let answered = !unwritten.isEmpty
        let all = answered ? (try? context.fetch(FetchDescriptor<Word>())) ?? [] : []
        // The days these words were on until now, before they leave them.
        if answered {
            ReviewHistory.notePastDays(of: all, in: context, goal: dailyGoal)
            ReviewHistory.noteRestDays(of: all, in: context)
        }
        for id in unwritten {
            // Deleted meanwhile, it has nowhere to keep it.
            guard let word = words[id], word.isKept else { continue }
            word.recall = states[id]
        }
        unwritten.removeAll()
        // The day as it stands now, kept for the calendar: each word keeps only its latest review.
        if answered { ReviewHistory.noteToday(of: all, in: context, goal: dailyGoal) }
        if context.hasChanges { try? context.save() }
        if answered { measureStreak(of: all) }
    }

    /// The days in a row so far, from every word and the days noted.
    private func measureStreak(of words: [Word]? = nil) {
        let all = words ?? (try? context.fetch(FetchDescriptor<Word>())) ?? []
        let records = (try? context.fetch(FetchDescriptor<ReviewDay>())) ?? []
        let current = ReviewHistory.streak(in: ReviewHistory.days(words: all, records: records, goal: dailyGoal)).current
        if current != streak { withAnimation(.smooth) { streak = current } }
    }

    private static var pace: Double { reviewPace }

    private func read(_ word: Word) {
        speech.speak(word.text, from: Self.reader, unasked: true)
    }

    /// A gesture's speed along a move in the plane as a spring's starting velocity, in lengths of the move per second:
    /// the part of it that goes the move's way. Nothing for a move too short to have a way.
    private static func relative(_ velocity: CGSize, from: CGSize, to: CGSize) -> Double {
        let way = CGSize(width: to.width - from.width, height: to.height - from.height)
        let length = way.width * way.width + way.height * way.height
        guard length > 16 else { return 0 }
        return Double((velocity.width * way.width + velocity.height * way.height) / length)
    }
}

#if DEBUG
/// How smoothly review moves on the phone itself. Every frame a card is moved on, by the finger or by an animation, is
/// noted as SwiftUI works out where the card is (`MotionProbe`), with when each card was picked up, thrown or let fall;
/// as review closes, all of it is appended to Documents/frames.txt, to be fetched with `xcrun devicectl device copy
/// from` and read on the Mac. Nothing here asks for a frame rate (the display link this used to keep asked for 120 a second
/// itself), so the gaps between frames are the rate the cards really move at: 8.3 ms at 120 a second, 16.7 ms at 60;
/// a frame the main thread had no time for shows as a gap twice as long or more.
nonisolated final class FrameLog: @unchecked Sendable {
    static let shared = FrameLog()
    private let lock = NSLock()
    private var running = false
    private var lines: [String] = []

    func start() {
        lock.withLock {
            running = true
            lines = ["# \(Date.now.formatted(date: .numeric, time: .standard))"]
        }
    }

    /// A card moved on this frame: several cards on one frame, or one worked out twice, count once.
    func frame() {
        let now = CACurrentMediaTime()
        lock.withLock {
            guard running else { return }
            if let last = lastFrame, now - last < 0.002 { return }
            lastFrame = now
            lines.append(String(format: "f %.5f", now))
        }
    }

    private var lastFrame: CFTimeInterval?

    /// "p" as a card is picked up, "t" as one is thrown, "d" as one falls off the deck.
    func mark(_ kind: String) {
        let now = CACurrentMediaTime()
        lock.withLock {
            if running { lines.append(kind + String(format: " %.5f", now)) }
        }
    }

    func stop() {
        let text: String? = lock.withLock {
            defer { running = false; lines = []; lastFrame = nil }
            return running && lines.count > 1 ? lines.joined(separator: "\n") + "\n" : nil
        }
        guard let text else { return }
        let url = URL.documentsDirectory.appending(path: "frames.txt")
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(Data(text.utf8))
            try? handle.close()
        } else {
            try? text.write(to: url, atomically: true, encoding: .utf8)
        }
    }
}

/// Tells `FrameLog` of each frame a card's place is worked out on, from its offset, moving nothing itself.
nonisolated struct MotionProbe: GeometryEffect {
    var offset: CGSize

    var animatableData: CGSize.AnimatableData {
        get { offset.animatableData }
        set { offset.animatableData = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        FrameLog.shared.frame()
        return ProjectionTransform()
    }
}
#endif
