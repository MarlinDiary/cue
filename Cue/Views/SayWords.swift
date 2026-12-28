#if DEBUG && os(iOS)
import SwiftUI

/// A word to say aloud as it stands on a page (`SayPages`) and in the list (`SayList`), the same in both (user, 2026-12-27:
/// "这个 list 的话，它就是这个 quick 的…一个可滚动版"). A tap marks it as said wrong, with a dot and where its trap is, or takes
/// the mark off; held, it opens its page ("长按的话是进入…这个单词的一个更全面的解释"). Either way it is read.
struct SayRow: View {
    /// How large it is set: in the list beside a word's page, on a page or in the list, and on a wide screen's page.
    enum Size {
        case small, regular, large
        var fonts: (word: Font, sounds: Font, chinese: Font) {
            switch self {
            case .small: (.body, .subheadline, .subheadline)
            case .regular: (.title2, .body, .subheadline)
            case .large: (.title, .title3, .body)
            }
        }
    }

    let card: SayDeck.Card
    var size = Size.regular
    var missed: Bool
    /// Whether it has been read: gone through, it stands back.
    var read: Bool
    /// Whether one is at it: it stands out, all of its line as black as the word.
    var lit: Bool
    /// Whether how it sounds and what it means are shown before it has been read.
    var open = false
    /// When its trap is told.
    var trap = Trap.marked
    enum Trap { case never, marked, always }
    var tap: () -> Void
    var hold: () -> Void

    var body: some View {
        let told = open || read || lit
        let hangs = trap == .marked
        VStack(alignment: .leading, spacing: 1) {
            SayLine(card: card, word: size.fonts.word, sounds: size.fonts.sounds, chinese: size.fonts.chinese,
                    brief: size == .small, told: told, lit: lit)
                .overlay(alignment: .leading) {
                    Circle().frame(width: 6, height: 6).offset(x: size == .small ? -10 : -12).opacity(missed ? 1 : 0)
                }
                .alignmentGuide(.word) { $0[VerticalAlignment.center] }
            if trap == .always || hangs && missed && told, !card.trap.isEmpty {
                Text(card.trap)
                    .font(size == .small ? .footnote : .subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .transition(.opacity)
            }
        }
        // As it is marked, the word stays where it is, all of them as far from one another as before, and its trap comes to hang
        // under it. With both in the middle of the line, it went up at the touch, close to the one over it (user, 2026-12-27:
        // "上面这个间距窄，下面间距大").
        .frame(maxWidth: .infinity, maxHeight: .infinity,
               alignment: Alignment(horizontal: .leading, vertical: hangs ? .word : .center))
        .foregroundStyle(read && !missed && !lit ? .secondary : .primary)
        // With all of the trap, a touch on whose foot would be on the next word.
        .contentShape(Rectangle().offset(y: hangs ? 8 : 0))
        // Not a button, whose touch leaves no room for a long press: held, the word was marked all the same.
        .onTapGesture(perform: tap)
        .onLongPressGesture(perform: hold)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityValue(missed ? "Missed" : "")
        .accessibilityAction(named: "View Details", hold)
        .animation(.smooth(duration: 0.25), value: read)
        .animation(.smooth(duration: 0.25), value: missed)
        .animation(.smooth(duration: 0.15), value: lit)
    }
}

private extension VerticalAlignment {
    /// The middle of a word, whatever hangs under it.
    enum WordLine: AlignmentID {
        static func defaultValue(in context: ViewDimensions) -> CGFloat { context[VerticalAlignment.center] }
    }
    static let word = VerticalAlignment(WordLine.self)
}

/// A word with how it sounds beside it and, across from them, its Chinese, as the wall's list sets a word and its meaning
/// (`WordRow`; user, 2026-12-27: "在这些读音旁边没有就是中文啊？…难道不应该把中文也该显示上去吗"). Too long for the line, what
/// stands beside the word is set smaller, and the word itself, for all of them to be as large on a page, only if that isn't
/// enough. The very longest, one in a hundred on a folded Duo, then lose their parts of speech, and what is still too long
/// ("gastroenterologist") is set smaller as a whole: nothing is ever cut. Beside a word's page, which has them, all go without
/// their parts of speech: with them one line in twenty was cut there.
struct SayLine: View {
    let card: SayDeck.Card
    var word = Font.body
    var sounds = Font.subheadline
    var chinese = Font.subheadline
    /// Whether its Chinese goes without its parts of speech.
    var brief = false
    /// Whether more than the word is shown yet.
    var told = true
    /// Whether what stands beside the word is as black as it.
    var lit = false

    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        ViewThatFits(in: .horizontal) {
            line(beside: size)
            line(beside: .small)
            line(beside: .xSmall)
            line(beside: .xSmall).dynamicTypeSize(.xSmall)
            line(beside: .xSmall, brief: true).dynamicTypeSize(.xSmall)
            shrunk.dynamicTypeSize(.xSmall)
        }
        .lineLimit(1)
    }

    /// The whole line as one text, for all of it to be made smaller alike until it fits.
    private var shrunk: some View {
        let beside = !told ? Color.clear : lit ? .primary : .secondary
        let rest = Text("  /\(card.ipa)/  ").font(sounds) + Text(card.meaning).font(chinese)
        return Text("\(Text(card.word).font(word).fontWeight(.semibold))\(rest.foregroundStyle(beside))")
            .minimumScaleFactor(0.6)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func line(beside size: DynamicTypeSize, brief: Bool? = nil) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(card.word)
                .font(word)
                .fontWeight(.semibold)
                .layoutPriority(2)
            Group {
                Text("/\(card.ipa)/")
                    .font(sounds)
                    .layoutPriority(1)
                Text(brief ?? self.brief ? card.meaning : card.chinese)
                    .font(chinese)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .dynamicTypeSize(size)
            .foregroundStyle(lit ? Color.primary : Color.secondary)
            .opacity(told ? 1 : 0)
        }
    }
}

/// The words ten at a time (`SayRun`), each page turned to the next after its last word, or by hand.
struct SayPages: View {
    /// The page on the screen, or the one it is being turned to. Of its own for each time the words are taken up, as a list's
    /// place is (`SayList.Lines`): those that go would turn to the first page as those that come begin there.
    @Observable @MainActor final class Front: Identifiable {
        nonisolated let id = UUID()
        var page: Int?
        init(_ page: Int? = nil) { self.page = page }
    }

    let run: SayRun
    @Bindable var front: Front
    /// Whether it is turning by itself. A finger set down on it then would stop it halfway: tapping the last word is easily
    /// that late.
    var turning: Bool
    var tap: (String) -> Void
    var hold: (String) -> Void

    @Environment(\.horizontalSizeClass) private var widthClass
    @Environment(\.columnEdge) private var columnEdge

    private var isDuo: Bool { widthClass == .regular || columnEdge != nil }

    var body: some View {
        GeometryReader { proxy in
            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    ForEach(0 ..< run.pages, id: \.self) { page in
                        // As wide as the screen, or the next page would look out from behind the buttons beside this one.
                        words(on: page)
                            .padding(.leading, proxy.safeAreaInsets.leading)
                            .padding(.trailing, proxy.safeAreaInsets.trailing)
                            .containerRelativeFrame(.horizontal)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.viewAligned(limitBehavior: .alwaysByOne))
            .scrollPosition(id: $front.page)
            .scrollIndicators(.hidden)
            .scrollDisabled(turning)
            // As much room under the last word as over the first (user, 2026-12-27: "上面这个间距窄，下面间距大"). iPhone Duo
            // keeps more of the screen's foot free than of its top where the buttons are beside the words, and less than they
            // take up where they are under them.
            .padding(.bottom, isDuo ? proxy.safeAreaInsets.top : proxy.safeAreaInsets.bottom)
            .ignoresSafeArea(edges: [.horizontal, .bottom])
        }
    }

    private func words(on page: Int) -> some View {
        let words = Array(run.words(on: page))
        return VStack(spacing: 0) {
            ForEach(0 ..< SayRun.page, id: \.self) { at in
                if at < words.count, let card = run.deck.cards[words[at]] {
                    SayRow(card: card, size: widthClass == .regular ? .large : .regular, missed: run.deck.isMissed(card.word),
                           read: run.isRead(card.word), lit: run.word == card.word,
                           tap: { tap(card.word) }, hold: { hold(card.word) })
                } else {
                    Color.clear
                }
            }
        }
        .frame(maxWidth: 480)
        .padding(.horizontal, WordList<Word, EmptyView>.inset(sidebar: false))
    }
}

/// The words as a list to scroll through, or those marked: the lines of the pages, with how each sounds and what it means shown
/// whether it has been read or not. Every line is as high as the next, marked or not, so none moves as another is tapped.
struct SayList: View {
    /// Where a list stands. Of its own for each: with one for both, the list going was moved by the one that came. And as iPhone
    /// Duo is opened or closed there is another list: brought back to its place, one went on looking for it for ever, the screen
    /// black (2026-12-27).
    @Observable @MainActor final class Lines: Identifiable {
        /// What is over the first word, to be scrolled to as the words are: the list's name, where that is one of its lines.
        /// Told to stand at its top edge instead, the list stood at its first word, its name scrolled away (2026-12-27).
        fileprivate static let start = ""

        nonisolated let id = UUID()
        private let words: [String]
        fileprivate var position: ScrollPosition
        /// The first line whole on the screen, by its word's place, and how much is seen of what is over it: as the list was
        /// last brought there, be it still on its way, or scrolled by hand. As iPhone Duo is opened or closed, others come past
        /// at the top of the screen.
        @ObservationIgnored private(set) var first: Int
        @ObservationIgnored private var over: CGFloat
        @ObservationIgnored fileprivate var height: CGFloat = 0
        /// Whether no bar lies over its top, as where the buttons stand in a column beside it: what is there is seen as well.
        @ObservationIgnored fileprivate var isBare = false
        @ObservationIgnored fileprivate weak var view: UIScrollView?

        init(of words: [String] = [], at place: Int = 0) {
            self.words = words
            first = place
            over = place > 0 ? 0 : .infinity
            position = ScrollPosition(id: place > 0 ? words[place] : Self.start, anchor: .top)
        }

        /// Brings this line to the top of the screen; the first with all there is over it.
        private func stand(at place: Int) {
            first = max(0, place)
            over = first > 0 ? 0 : .infinity
            position.scrollTo(id: first > 0 ? words[first] : Self.start, anchor: .top)
        }

        /// Has a word on the screen, and the two after it the way one goes, to be said before they are heard: scrolled no
        /// further than that takes. One from elsewhere comes to the top, with the two before it over it.
        func bring(_ place: Int, back: Bool) {
            let places = places
            if !places.contains(place) {
                stand(at: place - 2)
            } else if back, place - 2 < places.lowerBound {
                stand(at: place - 2)
            } else if !back, min(place + 2, words.count - 1) >= places.upperBound {
                stand(at: min(place + 2, words.count - 1) - places.count + 1)
            }
        }

        /// Stops it where it is, gliding from a scroll by hand: the word asked for meanwhile was read as it went off the screen.
        func stop() { view?.hold() }

        /// It has been scrolled by hand to where it is now.
        func settle() {
            guard let view, height > 0, !words.isEmpty else { return }
            let top = view.contentOffset.y + view.adjustedContentInset.top - name(in: view)
            first = min(line(from: top), words.count - 1)
            over = height * CGFloat(first) - top
        }

        /// The lines whole on the screen, clear of its bars, by their words' places: those it is being brought to, if it is on
        /// its way there, for a word asked for then to be taken as seen.
        var places: Range<Int> {
            guard let view, height > 0 else { return first ..< first }
            let room = view.bounds.height - view.adjustedContentInset.top - view.adjustedContentInset.bottom
            let end = height * CGFloat(words.count) - room
            let top = max(-name(in: view), min(height * CGFloat(first) - over, end))
            let start = line(from: top)
            return start ..< max(start, min(Int(((top + room + 1) / height).rounded(.down)), words.count))
        }

        /// The first line seen whole with the bar's lower edge this far down: one cut by no more than the room over its word is.
        /// With no bar, that one was passed over which stood at the very top of the screen.
        private func line(from top: CGFloat) -> Int {
            let edge = isBare ? top - (view?.adjustedContentInset.top ?? 0) : top
            return max(0, Int(((edge - height / 5) / height).rounded(.up)))
        }

        /// How much there is over the first line, the list's name. All lines are as high.
        private func name(in view: UIScrollView) -> CGFloat { view.contentSize.height - height * CGFloat(words.count) }
    }

    let run: SayRun
    /// The word whose page stands beside the list, if one does.
    var picked: String?
    @Bindable var lines: Lines
    var tap: (String) -> Void
    var hold: (String) -> Void

    @Environment(\.columnEdge) private var columnEdge
    @ScaledMetric(relativeTo: .title2) private var regular: CGFloat = 60
    @ScaledMetric(relativeTo: .body) private var small: CGFloat = 50

    var body: some View {
        let beside = picked != nil
        let height = beside ? small : regular
        let name = run.isMissed ? "Missed" : "Pronunciation"
        let margin: CGFloat = beside ? 24 : 0
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                VStack(spacing: 0) {
                    VStack(spacing: 0) {
                        if columnEdge != nil { ListName(title: name, beside: beside).padding(.top, -margin) }
                    }
                    .id(Lines.start)
                }
                .scrollTargetLayout()
                LazyVStack(spacing: 0) {
                    // One view for every word, with no "if" around it: with one, the stack looked into all of them to find a
                    // place far down (0.6 s of eleven thousand, 2026-12-27).
                    ForEach(run.words, id: \.self) { word in
                        SayRow(card: run.deck.card(of: word), size: beside ? .small : .regular,
                               missed: run.deck.isMissed(word), read: run.isRead(word), lit: run.word == word, open: true,
                               // Beside a word's page, which tells its trap, the list only has the dot; that of the marked ones
                               // has the trap of each, marked or no more.
                               trap: !beside ? .marked : run.isMissed ? .always : .never,
                               tap: { tap(word) }, hold: { hold(word) })
                            .padding(.horizontal, WordList<Word, EmptyView>.inset(sidebar: beside))
                            .frame(height: height)
                            .background {
                                if picked == word { RowLight(sidebar: true, color: Color(.secondarySystemFill)) }
                            }
                    }
                }
                .scrollTargetLayout()
            }
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity)
            .background { ScrollViewProbe { lines.view = $0 } }
        }
        .onChange(of: height, initial: true) { lines.height = height }
        .onChange(of: columnEdge != nil, initial: true) { lines.isBare = columnEdge != nil }
        .scrollPosition($lines.position)
        .scrollEdgeEffectStyle(.soft, for: .top)
        // From the very top of the screen beside a page, as the wall's list, for its name to stand on the line of the page's
        // word; scrolled to a line, that one stands a little under the top.
        .contentMargins(.top, margin, for: .scrollContent)
        .ignoresSafeArea(.container, edges: beside ? .top : [])
        .navigationTitle(columnEdge == nil ? name : "")
    }
}

/// What there is to know of a word, set as a word's page is on the wall (`WordPage`), with where its trap is, and the others that
/// hide the same one.
struct SayPage: View {
    let card: SayDeck.Card
    let family: [SayDeck.Card]
    /// Whether it stands beside the list, with its lines at its side rather than the screen's edge.
    var beside = false

    @Environment(\.columnEdge) private var columnEdge
    @State private var id = UUID()
    @State private var picture: Data?
    @State private var tint: Color?
    @State private var lookingUp = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(card.word)
                    .font(.system(size: 44, weight: .bold, design: .serif))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .textSelection(.enabled)
                Spoken(card.word, file: SayDeck.voice(of: card.word), grey: true) { Text("/\(card.ipa)/").font(.body) }
                    .padding(.top, 10)
                if !card.trap.isEmpty {
                    Text(card.trap).font(.body).lineSpacing(4).padding(.top, 20)
                }
                if let picture {
                    SettledPicture(id: id, data: picture, area: 52_900, maxWidth: 320, maxHeight: 265)
                        .frame(height: 265)
                        .padding(.top, 20)
                }
                meaning.padding(.top, 34)
                if !family.isEmpty {
                    section("Same Trap") {
                        VStack(alignment: .leading, spacing: 14) {
                            ForEach(family, id: \.word) { card in
                                Spoken(card.word, file: SayDeck.voice(of: card.word)) { SayLine(card: card) }
                            }
                        }
                    }
                }
                Button("Look Up in Dictionary", systemImage: "character.book.closed") { lookingUp = true }
                    .buttonStyle(.glass)
                    .padding(.top, 38)
            }
            .padding(.top, 12)
            .padding(.bottom, 48)
            .padding(.leading, beside ? WallMetrics.besideText : columnEdge == .leading ? 12 : 24)
            .padding(.trailing, columnEdge == .trailing ? 12 : 24)
            .frame(maxWidth: WallMetrics.readableWidth + 48)
            .frame(maxWidth: .infinity)
        }
        .scrollEdgeEffectStyle(.soft, for: .top)
        .environment(\.readingColor, tint)
        .sheet(isPresented: $lookingUp) { SystemDictionaryView(term: card.word).ignoresSafeArea() }
        .navigationBarTitleDisplayMode(.inline)
        .task {
            guard let data = try? Data(contentsOf: SayDeck.picture(of: card.word)) else { return }
            picture = data
            tint = await Task.detached(priority: .userInitiated) { PictureTint.color(for: data) }.value
        }
    }

    /// Its part of speech and what it means, as `WordPage` sets them, and an example. Of two parts of speech it isn't said
    /// whose the example is.
    private var meaning: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 24) {
                ForEach(card.senses, id: \.self) { sense in
                    VStack(alignment: .leading, spacing: 10) {
                        if !sense.part.isEmpty {
                            Text(sense.part).font(.system(.body, design: .serif).italic()).foregroundStyle(.secondary)
                        }
                        Text(sense.chinese).font(.title3.weight(.semibold))
                    }
                }
            }
            if !card.example.isEmpty {
                Spoken(card.example) {
                    Text(emphasizing(card.word, in: card.example))
                        .font(.system(.body, design: .serif).italic())
                        .multilineTextAlignment(.leading)
                }
                .padding(.top, card.senses.count > 1 ? 24 : 8)
                Text(card.exampleChinese)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.top, 6)
            }
        }
    }

    private func section<Content: View>(_ title: LocalizedStringKey, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.footnote.weight(.semibold))
                .textCase(.uppercase)
                .tracking(0.8)
                .foregroundStyle(.secondary)
            content()
        }
        .padding(.top, 38)
    }
}
#endif
