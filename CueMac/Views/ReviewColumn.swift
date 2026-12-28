import Combine
import SwiftData
import SwiftUI

/// Review beside the wall, as on the phone (`ReviewView`): the day's words one at a time, each until it is remembered
/// (`ReviewQueue`), the same card (`ReviewCard`) and today's ring. On the Mac the keys do it all, as fast as typing:
/// Space shows the answer (and again, the example in place of the picture), → says it was remembered and ← that it
/// wasn't; a card can be dragged off either way as well, and clicked to show its answer.
struct ReviewColumn: View {
    @Environment(MacWindow.self) private var window
    @Environment(\.modelContext) private var context
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(Recall.goalKey) private var dailyGoal = Recall.defaultGoal

    @State private var pool: [Word] = []
    @State private var words: [UUID: Word] = [:]
    @State private var states: [UUID: Recall.State] = [:]
    @State private var queue = ReviewQueue()
    @State private var top: ReviewQueue.Card?
    @State private var under: ReviewQueue.Card?
    /// Cards on their way off, and where each is headed.
    @State private var leaving: [ReviewQueue.Card] = []
    @State private var offsets: [Int: CGSize] = [:]
    @State private var revealed: [Int: Date] = [:]
    @State private var swaps: [Int: ExampleSwap] = [:]
    @State private var today = Recall.Today(goal: Recall.defaultGoal)
    @State private var unwritten: Set<UUID> = []
    @State private var settingGoal = false
    @State private var loaded = false
    /// Answers given, and reading the words again once they pause (`refreshWhenPaused`).
    @State private var answers = 0
    @State private var refreshing: Task<Void, Never>?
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
                if loaded {
                    Button { settingGoal = true } label: {
                        TodayRing(progress: today.progress, rounds: today.rounds, interactive: window.deck == nil)
                    }
                    .buttonStyle(.plain)
                    .disabled(window.deck != nil)
                    .help("Daily Goal")
                    .padding(20)
                }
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
        // The day ends while review is open: a new one's ring.
        .onChange(of: DayEnd.shared.today) { refresh() }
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
        // Words come from the user's other devices, and Cue come back to: a word deleted or reviewed on the phone
        // meanwhile no longer comes up, one added does, and a new day has a new ring.
        .onChange(of: CloudSync.shared.imports) { refreshWhenPaused() }
        // A word deleted on this Mac while review is open (by Claude, or in the lookup panel) goes from it at once.
        .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave).receive(on: DispatchQueue.main)) { _ in
            if words.values.contains(where: \.isGone) { refresh() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in refresh() }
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
        revealed = [:]
        swaps = [:]
        load()
    }

    /// A card of the deck as the phone's deck draws it: opaque behind its glass, hiding the card under it, with a
    /// shadow of its own only once it is off the deck; turned with the pull, a few degrees while held, more as it flies.
    private func cardView(_ card: ReviewQueue.Card, word: Word, size: CGSize) -> some View {
        let offset = offsets[card.serial] ?? .zero
        let lifted = offset != .zero || leaving.contains(card)
        let turn = min(max(Double(offset.width / size.width) * 8, -14), 14)
        return ReviewCard(word: word, revealed: revealed[card.serial] != nil, swap: swaps[card.serial])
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
                Label(top.map { revealed[$0.serial] != nil } == true ? "Example" : "Show Answer",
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
        read()
        measure()
        top = deal()
        under = deal()
        loaded = true
        focused = true
        // The confetti's pictures drawn ahead, so the day's burst never waits for them.
        Task.detached(priority: .utility) { _ = ConfettiPicture.sheets }
    }

    /// The words that can come up, and how firmly each is remembered, as the store has them now.
    private func read() {
        pool = ReviewQueue.pool(in: context, deck: window.deck)
        words = Dictionary(pool.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        states = words.compactMapValues(\.recall)
        queue.take(pool, states: states, handed: window.deck != nil, at: .now)
    }

    /// The next card, of a word the wall still has: one may have been deleted on another device since the words were read.
    private func deal() -> ReviewQueue.Card? {
        while let card = queue.next(after: top?.word, states: states, goal: goal, at: .now) {
            if words[card.word]?.isKept == true { return card }
            pool.removeAll { $0.id == card.word }
            queue.remove(card.word)
        }
        return nil
    }

    /// The words to remember today: the daily goal's, or a deck's every one.
    private var goal: Int { window.deck == nil ? dailyGoal : .max }

    /// Whether a card is held or on its way off.
    private var moving: Bool { !leaving.isEmpty || top.map { offsets[$0.serial] != nil } == true }

    /// Takes in what the wall has become since the words were read, as the phone's review does (`ReviewView.refresh`).
    /// Not shown, review deals afresh as it is shown anyway.
    private func refresh() {
        guard loaded, window.mode == .review else { return }
        guard !moving else { return refreshWhenPaused() }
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
            top = under
            under = nil
        }
        if top == nil { top = deal() }
        if top != nil, under == nil { under = deal() }
        measure()
    }

    /// `refresh`, once no answer has come for 2 s and no card is held or moving.
    private func refreshWhenPaused() {
        refreshing?.cancel()
        refreshing = Task {
            var given: Int
            repeat {
                given = answers
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled else { return }
            } while answers != given || moving
            refresh()
        }
    }

    /// Shows the card's answer, the English read as it shows; again, its example in place of its picture, and back.
    private func reveal() {
        guard let top, let word = words[top.word] else { return }
        if revealed[top.serial] == nil {
            withAnimation(.spring(duration: 0.5, bounce: 0.12)) { revealed[top.serial] = .now }
            Speech.shared.speak(word.text, from: Self.reader, unasked: true)
        } else if word.exampleLines != nil {
            swaps[top.serial] = (swaps[top.serial] ?? ExampleSwap()).turned(at: .now)
        }
    }

    /// The card is answered and flies off the way it was thrown; the next is already under it.
    private func answer(remembered: Bool) {
        guard let card = top, let word = words[card.word] else { return }
        let now = Date.now
        states[word.id] = Recall.reviewed(states[word.id], remembered: remembered, at: now)
        unwritten.insert(word.id)
        answers += 1
        let before = today
        measure()
        // The day's goal reached, or as many again: confetti over the window; none with Reduce Motion on.
        if window.deck == nil, !reduceMotion, Recall.celebrates(from: before, to: today, at: now) {
            window.celebrations.append(now.addingTimeInterval(0.35))
        }
        let side: CGFloat = remembered ? 1 : -1
        let from = offsets[card.serial] ?? .zero
        withAnimation(.easeIn(duration: 0.32)) {
            leaving.append(card)
            offsets[card.serial] = CGSize(width: side * 1400, height: from.height + 60)
            top = under ?? deal()
            under = nil
        } completion: {
            leaving.removeAll { $0.serial == card.serial }
            offsets[card.serial] = nil
            revealed[card.serial] = nil
            swaps[card.serial] = nil
            if top != nil, under == nil { under = deal() }
        }
        write()
    }

    /// How the day stands now.
    private func measure() { today = queue.today(states: states, goal: goal, at: .now) }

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
        // The day as it stands now, kept for the streak's calendar, as the phone keeps it (`ReviewHistory`).
        if answered { ReviewHistory.noteToday(of: all, in: context, goal: dailyGoal) }
        if context.hasChanges { try? context.save() }
    }
}
