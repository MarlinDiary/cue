import SwiftData
import SwiftUI

/// Review beside the wall, as on the phone (`ReviewView`): the wall's cards one at a time, the word most likely forgotten
/// first (`ReviewQueue`), the same card (`ReviewCard`) and today's ring. On the Mac the keys do it all, as fast as typing:
/// Space shows the answer (and again, the example in place of the picture), → says it was remembered and ← that it
/// wasn't; a card can be dragged off either way as well, and clicked to show its answer.
struct ReviewColumn: View {
    @Environment(MacWindow.self) private var window
    @Environment(\.modelContext) private var context
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(Recall.goalKey) private var dailyGoal = Recall.defaultGoal
    @AppStorage("celebratedDay") private var celebratedDay = 0.0

    @State private var pool: [Word] = []
    @State private var words: [UUID: Word] = [:]
    @State private var states: [UUID: Recall.State] = [:]
    @State private var queue = ReviewQueue()
    @State private var top: ReviewQueue.Card?
    @State private var under: ReviewQueue.Card?
    /// Cards on their way off, and where each is headed.
    @State private var leaving: [ReviewQueue.Card] = []
    @State private var offsets: [Int: CGSize] = [:]
    @State private var revealed: Set<Int> = []
    @State private var swaps: [Int: ExampleSwap] = [:]
    @State private var progress = 0.0
    @State private var unwritten: Set<UUID> = []
    @State private var settingGoal = false
    @State private var loaded = false
    @FocusState private var focused: Bool

    private static let reader = UUID()

    var body: some View {
        GeometryReader { proxy in
            let size = cardSize(in: proxy.size)
            ZStack {
                if top == nil, leaving.isEmpty, loaded {
                    ContentUnavailableView("Nothing to Review", systemImage: "rectangle.stack",
                                           description: Text("Add words to the wall, and they come up here."))
                }
                // The deck's one shadow, under the card in play and the one under it.
                if top != nil {
                    ReviewCard.shadow(opacity: 1)
                        .frame(width: size.width, height: size.height)
                }
                if let under, let word = words[under.word] {
                    ReviewCard(word: word, revealed: false, swap: nil)
                        .frame(width: size.width, height: size.height)
                        .background(ReviewCard.shadow(opacity: 0))
                        .id(under.serial)
                }
                ForEach(leaving) { card in
                    if let word = words[card.word] {
                        cardView(card, word: word, size: size)
                    }
                }
                if let top, let word = words[top.word] {
                    cardView(top, word: word, size: size)
                        .gesture(drag(of: top, width: proxy.size.width))
                        .onTapGesture { reveal() }
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .overlay(alignment: .bottom) { controls.padding(.bottom, 22) }
            .overlay(alignment: .bottomLeading) {
                Button { settingGoal = true } label: {
                    TodayRing(progress: progress, interactive: window.deck == nil)
                }
                .buttonStyle(.plain)
                .disabled(window.deck != nil)
                .help("Daily Goal")
                .padding(20)
            }
            // A deck handed over by Ask AI: its name, and the way back to the whole wall.
            .overlay(alignment: .top) {
                if let deck = window.deck {
                    HStack(spacing: 8) {
                        Label(deck.title, systemImage: "rectangle.stack")
                            .font(.headline)
                        Button("Review All Words", systemImage: "xmark") { window.deck = nil }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.plain)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .glassEffect(.regular, in: .capsule)
                    .padding(.top, 16)
                }
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
        // Only while shown: hidden behind the other sides (`MainView`), it never takes the keys.
        .focusable(window.mode == .review)
        .focusEffectDisabled()
        .focused($focused)
        .onKeyPress(.space) { reveal(); return .handled }
        .onKeyPress(.return) { reveal(); return .handled }
        .onKeyPress(.rightArrow) { answer(remembered: true); return .handled }
        .onKeyPress(.leftArrow) { answer(remembered: false); return .handled }
        .sheet(isPresented: $settingGoal) { DailyGoalSheet() }
        .onChange(of: dailyGoal) { measure() }
        .onChange(of: window.deck) { restart() }
        // Kept while the window shows Words or Ask AI (`MainView`): what was answered is kept as it goes, and coming
        // back deals afresh from the wall as it is then, as coming up for the first time does.
        .onChange(of: window.mode) { old, new in
            if new == .review {
                restart()
            } else if old == .review {
                write()
                focused = false
            }
        }
        .onAppear(perform: load)
        .onDisappear(perform: write)
    }

    /// The answers so far kept, and the deck dealt afresh.
    private func restart() {
        write()
        loaded = false
        queue = ReviewQueue()
        top = nil
        under = nil
        revealed = []
        swaps = [:]
        load()
    }

    /// A card of the deck as the phone's deck draws it: opaque behind its glass, hiding the card under it, with a
    /// shadow of its own only once it is off the deck; turned with the pull, a few degrees while held, more as it flies.
    private func cardView(_ card: ReviewQueue.Card, word: Word, size: CGSize) -> some View {
        let offset = offsets[card.serial] ?? .zero
        let lifted = offset != .zero || leaving.contains(card)
        let turn = min(max(Double(offset.width / size.width) * 8, -14), 14)
        return ReviewCard(word: word, revealed: revealed.contains(card.serial), swap: swaps[card.serial])
            .frame(width: size.width, height: size.height)
            .background(ReviewCard.shadow(opacity: lifted ? 1 : 0))
            .scaleEffect(lifted ? 1.03 : 1)
            .rotationEffect(.degrees(turn), anchor: .bottom)
            .offset(offset)
            .id(card.serial)
    }

    /// Under the card: the keys, as buttons too.
    private var controls: some View {
        HStack(spacing: 12) {
            Button { answer(remembered: false) } label: {
                Label("Didn’t Remember", systemImage: "arrow.left")
            }
            Button { reveal() } label: {
                Label(top.map { revealed.contains($0.serial) } == true ? "Example" : "Show Answer",
                      systemImage: "space")
            }
            Button { answer(remembered: true) } label: {
                Label("Remembered", systemImage: "arrow.right")
            }
        }
        .buttonStyle(.glass)
        .controlSize(.large)
        .labelStyle(.titleAndIcon)
        .disabled(top == nil)
        .opacity(top == nil ? 0 : 1)
    }

    /// The card at the largest it fits, as the phone's deck sets it, a margin round it and room for the keys below.
    private func cardSize(in room: CGSize) -> CGSize {
        let height = min(room.height - 150, (room.width - 80) / CardMetrics.aspect, 640)
        return CGSize(width: max(height, 120) * CardMetrics.aspect, height: max(height, 120))
    }

    private func drag(of card: ReviewQueue.Card, width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 6)
            .onChanged { offsets[card.serial] = $0.translation }
            .onEnded { value in
                let thrown = value.translation.width + value.predictedEndTranslation.width / 4
                if abs(thrown) > width / 5 {
                    answer(remembered: thrown > 0)
                } else {
                    withAnimation(.spring(duration: 0.35, bounce: 0.2)) { offsets[card.serial] = nil }
                }
            }
    }

    private func load() {
        guard !loaded else { focused = true; return }
        let all = (try? context.fetch(FetchDescriptor<Word>(sortBy: [SortDescriptor(\.createdAt)]))) ?? []
        if let deck = window.deck {
            // Its cards still on the wall, whether or not they are left out of review.
            let byID = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            pool = deck.words.compactMap { byID[$0] }.filter { $0.entryData != nil }
        } else {
            pool = all.filter { $0.entryData != nil && !$0.hiddenFromReview }
        }
        words = Dictionary(pool.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        states = words.compactMapValues(\.recall)
        measure()
        top = queue.next(among: pool, states: states, at: .now)
        under = queue.next(among: pool, states: states, at: .now)
        loaded = true
        focused = true
        // The confetti's pictures drawn ahead, so the day's burst never waits for them.
        Task.detached(priority: .utility) { _ = ConfettiPicture.sheets }
    }

    /// Shows the card's answer, the English read as it shows; again, its example in place of its picture, and back.
    private func reveal() {
        guard let top, let word = words[top.word] else { return }
        if !revealed.contains(top.serial) {
            withAnimation(.spring(duration: 0.5, bounce: 0.12)) { _ = revealed.insert(top.serial) }
            Speech.shared.speak(word.text, from: Self.reader, unasked: true)
        } else if word.exampleLines != nil {
            swaps[top.serial] = (swaps[top.serial] ?? ExampleSwap()).turned(at: .now)
        }
    }

    /// The card is answered and flies off the way it was thrown; the next is already under it.
    private func answer(remembered: Bool) {
        guard let card = top, let word = words[card.word] else { return }
        let state = states[word.id]
        let now = Date.now
        let owedToday = state.map { $0.forgotten == true && $0.reviewedAt >= Recall.dayStart(at: now) } ?? false
        if card.comeback || owedToday {
            if remembered, state?.forgotten == true {
                states[word.id]?.forgotten = false
                unwritten.insert(word.id)
            }
        } else {
            states[word.id] = Recall.reviewed(state, remembered: remembered, at: now)
            unwritten.insert(word.id)
        }
        let before = progress
        measure()
        if window.deck == nil, before < 1, progress >= 1 { celebrate() }
        if !remembered { queue.forgot(word.id, among: pool.count) }
        let side: CGFloat = remembered ? 1 : -1
        let from = offsets[card.serial] ?? .zero
        withAnimation(.easeIn(duration: 0.32)) {
            leaving.append(card)
            offsets[card.serial] = CGSize(width: side * 1400, height: from.height + 60)
            top = under ?? queue.next(among: pool, states: states, at: .now)
            under = nil
        } completion: {
            leaving.removeAll { $0.serial == card.serial }
            offsets[card.serial] = nil
            revealed.remove(card.serial)
            swaps[card.serial] = nil
            if top != nil, under == nil { under = queue.next(among: pool, states: states, at: .now) }
        }
        write()
    }

    /// The day's review done with this answer: confetti over the window, once a day; none with Reduce Motion on.
    private func celebrate() {
        let day = Recall.dayStart(at: .now).timeIntervalSinceReferenceDate
        guard celebratedDay != day, !reduceMotion else { return }
        celebratedDay = day
        window.celebrating = Date.now.addingTimeInterval(0.35)
    }

    /// Today's review so far (`Recall.todayProgress`); a deck's, the share of its cards remembered today.
    private func measure() {
        let now = Date.now
        if window.deck != nil {
            let start = Recall.dayStart(at: now)
            let done = pool.filter { word in
                states[word.id].map { $0.reviewedAt >= start && $0.forgotten != true } ?? false
            }.count
            progress = pool.isEmpty ? 1 : Double(done) / Double(pool.count)
            return
        }
        progress = Recall.todayProgress(pool.map { states[$0.id] }, goal: dailyGoal, at: now)
    }

    private func write() {
        let answered = !unwritten.isEmpty
        for id in unwritten { words[id]?.recall = states[id] }
        unwritten.removeAll()
        // The day as it stands now, kept for the streak's calendar, as the phone keeps it (`ReviewHistory`).
        if answered { ReviewHistory.noteToday(in: context, goal: dailyGoal) }
        if context.hasChanges { try? context.save() }
    }
}
