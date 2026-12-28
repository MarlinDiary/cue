#if DEBUG && os(iOS)
import SwiftUI

/// The words most easily said wrong (`SayDeck`), each to be said to oneself and then heard. Only then is it shown how it is
/// written in sounds and what it means. One that sounds other than one said it is tapped: it is marked, and read once more.
/// The others were said right, and ask for nothing but the next, for ten thousand of them to be gone through at all (user,
/// 2026-12-27: "让我们快速的把这个上万个单词过掉").
///
/// None is read by itself: every touch reads one, the next or the one before ("不直接播放，去掉直接播放的那个按钮，就直接是上一个
/// 词下一个词…随着用户的点击"). They used to be read one after another with a pause before each, like a podcast. From a word
/// that was tapped or held, on and back go as from any other (`SayRun`): whatever is read, one is at it.
///
/// They stand ten to a page, which turns with its last word or when swiped (`SayPages`); or in a list to scroll through, all of
/// them or those marked (`SayList`). Either opens where it was left.
struct SayView: View {
    /// The ways to go through the words.
    enum Way: String, CaseIterable, Identifiable {
        case quick, list, missed
        var id: Self { self }
        var symbol: String {
            switch self {
            case .quick: "bolt"
            case .list: "list.bullet"
            case .missed: "circlebadge.fill"
            }
        }
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.columnEdge) private var columnEdge
    @Environment(\.horizontalSizeClass) private var widthClass
    @Environment(\.scenePhase) private var phase

    /// The way asked for, and the one on the screen.
    @AppStorage("sayWay") private var way = Way.quick
    @State private var showing = Way.quick
    /// Where the words were left: the one to be read next, and the one at the top of the list if it has been scrolled since
    /// the last was read. And when they were begun from the first.
    @AppStorage("sayNext") private var next = ""
    @AppStorage("sayTop") private var top = ""
    @AppStorage("sayBegun") private var begun = 0.0

    @State private var run: SayRun?
    /// The word whose page is open, and the one whose page stands beside the list, with whether that was asked for or it was
    /// only tapped there.
    @State private var path: [String] = []
    @State private var picked: String?
    @State private var opened = false

    @State private var over = false
    /// The page in front, and the one scrolled to: the same, but for a swipe on its way.
    @State private var page = 0
    @State private var front = SayPages.Front()
    @State private var turning = false
    @State private var lines = SayList.Lines()
    @State private var touched = false
    /// The word to be read once it has come on the screen, unless something else is touched first.
    @State private var coming: Task<Void, Never>?
    /// Counted up as a mark changes and as a word is held.
    @State private var marks = 0
    @State private var holds = 0
    /// Whether it is asked if all of it is to be reset.
    @State private var asking = false

    /// Whether the list has room for a word's page beside it, as the wall's has: iPhone Duo's inner screen on its side.
    private var beside: Bool { showing != .quick && widthClass == .regular && columnEdge != nil }

    var body: some View {
        NavigationStack(path: $path) {
            ZStack {
                if let run {
                    if showing == .quick {
                        pages(run).id(front.id).transition(.opacity)
                    } else {
                        list(run).id(lines.id).transition(.opacity)
                    }
                }
            }
            // For all of them alike: once the list with its title had gone, the bar kept room for a large one that wasn't there,
            // and what had come moved down by it a moment later.
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(role: .close) { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    // The button opens into the question, as the wall's trash does for several words (`HomeView.deleteButton`).
                    More(way: $way, asking: $asking, isNew: run?.deck.heard.isEmpty != false)
                        .confirmationDialog("Reset", isPresented: $asking, titleVisibility: .hidden) {
                            Button("Reset", role: .destructive, action: reset)
                        } message: {
                            Text("All marks and progress will be cleared.")
                        }
                }
                if hasMore {
                    ToolbarItemGroup(placement: .bottomBar) {
                        // Up and down as in Safari's Find on Page, for the lines one goes through. They were a player's, from
                        // when the words were read by themselves (user, 2026-12-27: "这个两个按钮的…图标也不太好").
                        Button("Previous Word", systemImage: "chevron.up", action: back).disabled(run?.previous == nil)
                        Button("Next Word", systemImage: "chevron.down", action: forward)
                    }
                }
            }
            .navigationDestination(for: String.self) { word in
                if let card = run?.deck.cards[word] { details(of: card) }
            }
        }
        .sensoryFeedback(.impact(flexibility: .solid, intensity: 0.7), trigger: marks)
        .sensoryFeedback(.impact(weight: .medium), trigger: holds)
        .onChange(of: way) {
            guard way != showing, let deck = run?.deck else { return }
            withAnimation(.smooth(duration: 0.3)) { take(up: deck) }
        }
        .onChange(of: run?.next) {
            if let run, !run.isMissed { next = run.next < run.words.count ? run.words[run.next] : "" }
        }
        .onChange(of: phase) {
            guard phase == .background else { return }
            coming?.cancel()
            run?.deck.save()
        }
        // As the phone is opened, a page open over the list goes beside it; and back over it as the phone is closed. The list is
        // another one then, with other lines and its name as one of them or not, and stands where this one stood.
        .onChange(of: [beside, columnEdge == nil]) { was, _ in
            guard showing != .quick, let run else { return }
            var still = Transaction()
            still.disablesAnimations = true
            withTransaction(still) {
                lines = SayList.Lines(of: run.words, at: lines.first)
                if beside, !was[0] {
                    opened = !path.isEmpty
                    pick(path.last)
                    path = []
                } else if was[0], !beside, opened, let picked {
                    path = [picked]
                }
            }
        }
        .onAppear {
            guard run == nil else { return }
            let deck = SayDeck(begun: Date(timeIntervalSinceReferenceDate: begun))
            if way == .missed, deck.missed.isEmpty { way = .quick }
            take(up: deck)
        }
        .onDisappear {
            coming?.cancel()
            run?.deck.save()
        }
    }

    // MARK: What is on the screen

    @ViewBuilder
    private func pages(_ run: SayRun) -> some View {
        if over {
            ContentUnavailableView {
                Label("All Said", systemImage: "checkmark")
            } description: {
                Text(run.deck.missed.isEmpty ? "You’ve said every one of them right." : "The ones you marked are under Missed.")
            } actions: {
                if !run.deck.missed.isEmpty { Button("Show Missed") { way = .missed }.buttonStyle(.glass) }
                Button("Start Over", action: startOver).buttonStyle(.glass)
            }
            .transition(.opacity)
        } else {
            SayPages(run: run, front: front, turning: turning, tap: tap(_:), hold: hold(_:))
                .dynamicTypeSize(Self.sizes)
                .onScrollPhaseChange { _, phase in
                    touch(Self.byHand.contains(phase))
                    if phase == .idle { settle() }
                }
                .transition(.opacity)
        }
    }

    @ViewBuilder
    private func list(_ run: SayRun) -> some View {
        if run.words.isEmpty {
            ContentUnavailableView("None Missed", systemImage: "checkmark",
                                   description: Text("Words you tap are marked, and listed here."))
        } else {
            HStack(spacing: 0) {
                SayList(run: run, picked: beside ? picked : nil, lines: lines, tap: tap(_:), hold: hold(_:))
                    .dynamicTypeSize(Self.sizes)
                    .onScrollPhaseChange { _, phase in
                        let isOver = touched && phase == .idle
                        touch(Self.byHand.contains(phase))
                        if isOver { settle() }
                    }
                    .frame(width: beside ? WallMetrics.besidePage : nil)
                if beside, let picked, let card = run.deck.cards[picked] {
                    details(of: card, beside: true).id(picked)
                }
            }
        }
    }

    private func details(of card: SayDeck.Card, beside: Bool = false) -> some View {
        SayPage(card: card, family: card.family.compactMap { run?.deck.cards[$0] }, beside: beside)
    }

    /// How large the type may be for a word, and what hangs under it, to have room on its line.
    private static let sizes = ...DynamicTypeSize.xxxLarge

    /// Whether there is anything to go through. After its last word a list begins again from its first.
    private var hasMore: Bool { !over && run?.words.isEmpty == false }

    /// Takes the words up where they were left.
    private func take(up deck: SayDeck) {
        coming?.cancel()
        showing = way
        let run = way == .missed ? SayRun(missedIn: deck) : SayRun(deck, from: next)
        self.run = run
        over = way == .quick && run.following == nil
        let place = run.following ?? 0
        if way == .quick {
            page = place / SayRun.page
            front = SayPages.Front(page)
            if !onScreen.contains(place - 1) { self.run?.leave() }
        } else if !run.words.isEmpty {
            // With the last two read over the one to be read next.
            lines = SayList.Lines(of: run.words, at: run.isMissed ? 0 : run.place(of: top) ?? max(0, place - 2))
            opened = false
            pick()
        }
    }

    /// The word whose page stands beside the list: the one asked for, or the one one is at, though the list has been scrolled on
    /// from it, or the one to begin with.
    private func pick(_ word: String? = nil) {
        guard let run else { return }
        picked = word ?? run.word ?? run.following.map { run.words[$0] } ?? run.words.first
    }

    /// All the words are to be read again, from the first. The marks stay.
    private func beginAgain() {
        run?.startOver(at: .now)
        if let run { begun = run.deck.begun.timeIntervalSinceReferenceDate }
    }

    private func startOver() {
        beginAgain()
        guard let run else { return }
        withAnimation(.smooth(duration: 0.3)) { take(up: run.deck) }
    }

    /// All is as it was before the first word was ever read: none marked, none read, from the first page (user, 2026-12-27:
    /// "把所有的这些…我点的，就是不会的呀，或者背过的呀，或者是看过的呀…要有个还原 reset 按钮，最好是不是也放在这个三个点里面").
    private func reset() {
        guard var deck = run?.deck else { return }
        deck.reset()
        deck.save()
        (next, top, begun) = ("", "", 0)
        if way == .missed { way = .quick }
        withAnimation(.smooth(duration: 0.3)) { take(up: deck) }
    }

    // MARK: Touches

    /// Marks the word, or takes its mark off, and reads it. Taking one off used to be silent: of the marked ones, a word tapped
    /// to be heard wasn't.
    private func tap(_ word: String) {
        coming?.cancel()
        run?.mark(word, at: .now)
        run?.deck.save()
        marks += 1
        come(to: word)
    }

    /// Opens the word's page, and reads it.
    private func hold(_ word: String) {
        coming?.cancel()
        holds += 1
        run?.come(to: word, at: .now)
        come(to: word)
        if beside { opened = true } else { path = [word] }
    }

    /// The phases of a scroll by hand. A list that has just come tells of one from idle to idle, before it has any lines.
    private static let byHand: [ScrollPhase] = [.tracking, .interacting, .decelerating]

    /// A finger scrolls them, or no more: a word still to come is not read then.
    private func touch(_ isTouched: Bool) {
        touched = isTouched
        if isTouched { coming?.cancel() }
    }

    /// They have been scrolled by hand, to what is on the screen now.
    private func settle() {
        if showing == .quick {
            guard let shown = front.page, shown != page else { return }
            page = shown
        } else if let run, !run.words.isEmpty {
            lines.settle()
            if !run.isMissed { top = run.words[lines.first] }
        }
        run?.deck.save()
    }

    // MARK: One word after another

    /// Reads the next word. One that only comes on the screen with that, as the first of a page does, is read a moment later,
    /// to be said before it is heard like the others; at another touch, at once.
    private func forward() {
        guard halt(for: forward) else { return }
        run?.goOn(from: onScreen, reach: reach)
        if let run, run.following == nil {
            switch showing {
            case .quick: return finish()
            case .list: beginAgain()
            // Those still marked.
            case .missed: withAnimation(.smooth(duration: 0.3)) { take(up: run.deck) }
            }
        }
        guard let place = run?.following else { return }
        let isSeen = onScreen.contains(place)
        bring(place)
        if isSeen {
            come(to: run?.goOn(at: .now))
        } else {
            run?.leave()
            wait(1.1) { come(to: run?.goOn(at: .now)) }
        }
    }

    /// Reads the word before.
    private func back() {
        guard halt(for: back) else { return }
        run?.goBack(from: onScreen, reach: reach)
        guard let place = run?.previous else { return }
        let isSeen = onScreen.contains(place)
        bring(place, back: true)
        come(to: run?.goBack(at: .now), after: isSeen ? 0 : 0.4)
    }

    /// What was on its way is left at that: the word to come, and a list set going by hand. A page turned by hand comes first:
    /// sent elsewhere on its way it came all the same, and the word read was on another. False if that is to be waited for.
    private func halt(for act: @escaping () -> Void) -> Bool {
        coming?.cancel()
        guard touched else { return true }
        if showing == .quick {
            wait(0.2, then: act)
            return false
        }
        lines.stop()
        settle()
        // That was it: told of the stop a moment later, it settled once more, on its way to the word already, and took that
        // for where it was (found 2026-12-27).
        touched = false
        return true
    }

    /// The places of the words on the screen.
    private var onScreen: Range<Int> {
        showing == .quick ? page * SayRun.page ..< (page + 1) * SayRun.page : lines.places
    }
    /// How far from the screen the word one is at may be for one to be at it still: a page turned by hand is another place, a
    /// list moved by less than the screen's height is not.
    private var reach: Int { showing == .quick ? 0 : onScreen.count }

    /// Has a word on the screen: its page, or its line.
    private func bring(_ place: Int, back: Bool = false) {
        if showing == .quick {
            turn(to: place / SayRun.page)
        } else {
            withAnimation(.smooth(duration: 0.3)) { lines.bring(place, back: back) }
        }
    }

    private func turn(to page: Int) {
        guard page != self.page else { return }
        run?.deck.save()
        turning = true
        let isNext = abs(page - self.page) == 1
        self.page = page
        withAnimation(isNext ? .smooth(duration: 0.4) : nil) { front.page = page }
        Task {
            try? await Task.sleep(for: .seconds(0.5))
            turning = false
        }
    }

    /// One has come to a word, by whichever touch: it is read, and its page stands beside the list.
    private func come(to word: String?, after seconds: TimeInterval = 0) {
        guard let word else { return }
        if run?.isMissed == false { top = "" }
        if beside { (picked, opened) = (word, false) }
        if seconds == 0 { say(word) } else { wait(seconds) { say(word) } }
    }

    private func wait(_ seconds: TimeInterval, then act: @escaping () -> Void) {
        coming = Task {
            try? await Task.sleep(for: .seconds(seconds))
            if !Task.isCancelled { act() }
        }
    }

    private func say(_ word: String) {
        Speech.shared.speak(word, from: word, file: SayDeck.voice(of: word))
    }

    /// All of them have been read.
    private func finish() {
        run?.deck.save()
        withAnimation(.smooth(duration: 0.3)) { over = true }
    }

    /// The ways to go through the words, and to begin with none of them read or marked. A view of its own, which has nothing to
    /// do with the words being read: drawn anew with them, the menu lost a tap that came just then (found 2026-12-27).
    private struct More: View {
        @Binding var way: Way
        @Binding var asking: Bool
        /// Whether there is nothing to reset.
        var isNew: Bool

        var body: some View {
            Menu("More", systemImage: "ellipsis") {
                Picker("View", selection: $way) {
                    ForEach(Way.allCases) { Label($0.rawValue.capitalized, systemImage: $0.symbol).tag($0) }
                }
                .pickerStyle(.inline)
                Button("Reset", systemImage: "arrow.counterclockwise", role: .destructive) { asking = true }.disabled(isNew)
            }
        }
    }
}
#endif
