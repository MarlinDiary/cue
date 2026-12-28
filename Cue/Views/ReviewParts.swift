import SwiftUI
import SwiftData

/// A review card: the wall's card for the word, as big as the screen allows: the English, its Chinese line, the
/// picture. All of it is laid out where it belongs on the answer's side from the start; asking, only the words it asks
/// with show, moved to the middle of the card: the English, to recall what it means, or the meaning in Chinese, to
/// recall the English. As the answer shows, those words move into their place, the very same words, never a second
/// copy (user, 2026-10-07: "全部信息里面有一部分是点击之前的文字，为什么他们之间没有做一个匹配？"), and the rest comes
/// in around them. Nothing turns over: a glass card turning edge-on looked wrong ("我们这个世界太玻璃，所以做翻页这个
/// 动画的话，似乎有点诡异").
struct ReviewCard: View {
    let word: Word
    var revealed: Bool
    /// With its answer showing, whether its example stands where its picture does, and since when.
    var swap: ExampleSwap?

    /// The inside of the card, and where in it the words the card asks with lie on the answer's side.
    @State private var area: CGSize = .zero
    @State private var cueSlot: CGRect = .zero

    private static let space = "card"

    /// The opaque back a card lies on, in the screen's own colour, casting the shadow of a card: soft, a little below,
    /// as the glass's own would. The deck lies on one too. Cast by the card's shape alone, which is cheaper to draw as
    /// it moves than a shadow of everything on it.
    static func shadow(opacity: Double) -> some View {
        CardShape()
            .fill(Color(.systemGroupedBackground))
            .shadow(color: .black.opacity(0.16 * opacity), radius: 20, y: 8)
    }

    var body: some View {
        Color.clear
            .aspectRatio(CardMetrics.aspect, contentMode: .fit)
            .background {
                // The card itself: glass with nothing in it. What is on the card lies over it, not in it: words in the
                // glass were drawn off their place on it while the card was turned, by as much as 25 pt at 3°, so
                // they slid about on it as it moved (user, 2026-10-07: "卡片里面的内容和这个卡片本体在滑动的时候是有
                // 视差效果的").
                Color.clear
                    .glassEffect(.regular, in: CardShape())
                    .glassEffectTransition(.identity)
                    // Clipped to its shape, the glass casts no shadow of its own: the deck's one shadow lies under
                    // every card at rest, and a card off the deck casts its own (`shadow(opacity:)`, laid under it).
                    .clipShape(CardShape())
            }
            .overlay {
                GeometryReader { proxy in
                    let s = proxy.size.width / CardMetrics.baseWidth
                    content(scale: s)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .coordinateSpace(.named(Self.space))
                        .onGeometryChange(for: CGSize.self) { $0.size } action: { area = $0 }
                        .padding(20 * s)
                }
            }
            .contentShape(CardShape())
    }

    /// The answer's side, set as the wall's card is (`WordCard`), at its scale.
    private func content(scale s: CGFloat) -> some View {
        let parts = word.summaryParts
        let asksEnglish = word.asksForEnglish
        // The Chinese line in the wall card's grey; the meaning asked with is in the text's own colour until the
        // answer shows, turning grey as it settles into the line.
        let grey = Color(uiColor: .secondaryLabel)
        // A second part of speech on a line of its own where the two don't fit on one (`Senses`).
        let apart = !parts.rest.isEmpty && !Senses.fit(parts.label + parts.meaning + parts.rest, size: 16 * s,
                                                       width: (CardMetrics.baseWidth - 40) * s)
        return VStack(alignment: .leading, spacing: 0) {
            piece(cue: !asksEnglish, delay: 0.12) { lean in
                // A single word on one line, shrinking to fit, as on the wall's card: given four, a long one broke in
                // the middle ("procrastinat", "e").
                Text(word.text)
                    .font(.system(size: 24 * s, weight: .bold))
                    .multilineTextAlignment(.center)
                    .lineLimit(word.text.contains(" ") ? 4 : 1)
                    .minimumScaleFactor(0.6)
                    .textRenderer(LeaningLines(lean: lean))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            (apart ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
                : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 0))) {
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    if !parts.label.isEmpty {
                        Text(parts.label).modifier(ComesIn(revealed: revealed, delay: 0.3))
                    }
                    piece(cue: asksEnglish, scale: 1.5, delay: 0.2) { lean in
                        Text(parts.meaning)
                            .multilineTextAlignment(.center)
                            .lineLimit(3)
                            .textRenderer(LeaningLines(lean: lean))
                            .foregroundStyle(revealed || !asksEnglish ? grey : Color(uiColor: .label))
                    }
                }
                if !parts.rest.isEmpty {
                    Text(apart ? parts.rest.trimmingCharacters(in: .whitespaces) : parts.rest)
                        .modifier(ComesIn(revealed: revealed, delay: 0.3))
                }
            }
            .font(.system(size: 16 * s))
            .foregroundStyle(grey)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 6 * s)
            PictureOrExample(word: word, swap: swap, scale: s)
                .padding(.top, 10 * s)
                .modifier(ComesIn(revealed: revealed, delay: 0.28))
        }
    }

    /// One piece of the answer's side. The words the card asks with (`cue`) are laid out in their place, unseen and
    /// measured, and drawn over it: moved to the middle of the card, `scale` times larger (as far as the card allows),
    /// their lines centred, until the answer shows; then they move into their place, their lines leaning over to
    /// flush left. Any other piece comes in with the answer, `delay` after it shows.
    @ViewBuilder
    private func piece<V: View>(cue: Bool, scale: CGFloat = 1, delay: Double,
                                @ViewBuilder _ text: @escaping (Double) -> V) -> some View {
        if cue {
            text(1)
                .hidden()
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: { cueSlot = $0 }
                .overlay {
                    let fit = cueSlot.isEmpty ? 1 : min(scale, area.width / cueSlot.width,
                                                        area.height * 0.6 / cueSlot.height)
                    text(revealed ? 1 : 0)
                        .scaleEffect(revealed ? 1 : fit)
                        .offset(revealed ? .zero : CGSize(width: area.width / 2 - cueSlot.midX,
                                                          height: area.height / 2 - cueSlot.midY))
                        // Not drawn until its place is known, so it never shows there first.
                        .opacity(cueSlot.isEmpty ? 0 : 1)
                }
        } else {
            text(1).modifier(ComesIn(revealed: revealed, delay: delay))
        }
    }
}

/// When a card's example last came in place of its picture, or went.
struct ExampleSwap: Equatable {
    var shown = false
    var at = Date.distantPast

    /// How far the letters are into gathering into the picture at `now`, on `Gather`'s timing: none with the example
    /// standing, all the way with the picture whole.
    func gone(at now: Date) -> TimeInterval {
        let time = min(max(now.timeIntervalSince(at), 0), PictureOrExample.duration)
        return (shown ? PictureOrExample.duration - time : time) * PictureOrExample.speed
    }

    /// The other way, from wherever this one has got to: tapped again on the way, the letters turn back where they are.
    func turned(at now: Date) -> ExampleSwap {
        let time = gone(at: now) / PictureOrExample.speed
        return shown ? ExampleSwap(shown: false, at: now.addingTimeInterval(-time))
            : ExampleSwap(shown: true, at: now.addingTimeInterval(time - PictureOrExample.duration))
    }
}

/// A review card's picture, and its example in its place once tapped for (user, 2026-11-01: "再点击一下的时候呢，图片变成
/// 例句加中文"): the picture comes apart into the example's letters, which fly out of it to their places, and tapped
/// again they gather back into it, as a new word's picture forms out of its description (`WordPicture`): the same
/// motion, run backwards and forwards (user, the same day: "能不能复用…那个从文字到图片的动画呢？").
private struct PictureOrExample: View {
    let word: Word
    var swap: ExampleSwap?
    /// The card's scale: 1 on the wall.
    var scale: CGFloat

    /// Twice as fast as a new picture forms (1.3 s, until the last of its words has gone), which is waited for; this is
    /// tapped for (user, 2026-11-01: "我们这里速度得快点吧").
    static let speed = 2.0
    static let duration: TimeInterval = 1.3 / speed
    /// The sizes the example may be set at, on a card: the largest it fits at.
    private static let sizes: [CGFloat] = [16, 14, 12, 10]
    private static let space = "room"

    /// The picture's subject, which the letters fly out of and back into.
    @State private var trace: Silhouette.Trace?
    /// How tall the example stands at each size, and where each of its texts lies in the room.
    @State private var heights: [CGFloat: CGFloat] = [:]
    @State private var frames: [Int: CGRect] = [:]
    /// Counted up once a change is over, for the timeline to stop.
    @State private var settled = 0
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let s = scale
        let swap = swap ?? ExampleSwap()
        let lines = word.exampleLines
        let _ = settled
        GeometryReader { proxy in
            let room = proxy.size
            let image = PictureCache.image(for: word)
            let area = 10_700 * s * s
            let pictureSize = image.map {
                Illustration.displaySize(aspect: $0.size.width / max($0.size.height, 1), area: area,
                                         maxWidth: room.width, maxHeight: room.height)
            } ?? .zero
            let pictureRect = CGRect(x: (room.width - pictureSize.width) / 2, y: (room.height - pictureSize.height) / 2,
                                     width: pictureSize.width, height: pictureSize.height)
            let size = Self.sizes.first { (heights[$0] ?? .infinity) <= room.height } ?? Self.sizes.last ?? 10
            let fits = (heights[size] ?? .infinity) <= room.height
            // Read here, not in the timeline, which doesn't see changes made to them after it has started.
            let trace = trace, frames = frames
            TimelineView(.animation(paused: Date.now.timeIntervalSince(swap.at) > Self.duration)) { context in
                let gone = swap.gone(at: context.date)
                // Whatever of the example is left once the letters have landed goes, as a new picture's words do.
                let went = Easing.smooth((gone - 0.9) / 0.4)
                ZStack {
                    if let image, gone > 0 {
                        FormingPicture(image: image, area: area, maxWidth: room.width, maxHeight: room.height,
                                       trace: trace, gone: gone, softness: min(s, 1.6))
                    }
                    if let lines {
                        example(lines, size: size * s, flight: Flight(gone: gone, trace: trace, picture: pictureRect,
                                                                       frames: frames))
                            .minimumScaleFactor(fits ? 1 : 0.6)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                            .opacity(1 - went)
                            .accessibilityHidden(!swap.shown)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .coordinateSpace(.named(Self.space))
            }
        }
        .background {
            // The example at each size, unseen, measured at the room's width.
            if let lines {
                ZStack {
                    ForEach(Self.sizes, id: \.self) { size in
                        example(lines, size: size * s, flight: nil)
                            .fixedSize(horizontal: false, vertical: true)
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { heights[size] = $0 }
                    }
                }
                .hidden()
            }
        }
        .task(id: word.picture?.count) {
            guard let data = word.picture else { return }
            trace = await Task.detached(priority: .utility) { Silhouette.trace(data) }.value
        }
        .task(id: swap.at) {
            let left = swap.at.timeIntervalSinceNow + Self.duration
            guard left > 0 else { return }
            try? await Task.sleep(for: .seconds(left + 0.05))
            settled += 1
        }
    }

    /// Where the letters are on their way between the example and the picture.
    private struct Flight {
        var gone: TimeInterval
        var trace: Silhouette.Trace?
        /// The picture's place in the room, and each text's.
        var picture: CGRect
        var frames: [Int: CGRect]
    }

    /// The example as the word's page sets it: the English in italics, the word in bold, its Chinese under it; a
    /// sentence's line after a dash, as dialogue is set. Its letters on their `flight`, if any; without one, it is only
    /// measured.
    private func example(_ lines: [WordEntry.Line], size: CGFloat, flight: Flight?) -> some View {
        VStack(alignment: .leading, spacing: size * 0.875) {
            ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                HStack(alignment: .firstTextBaseline, spacing: size / 2) {
                    if word.isSentence {
                        Text("—").foregroundStyle(.tertiary)
                    }
                    VStack(alignment: .leading, spacing: size * 0.375) {
                        flying(Text(emphasizing(word.text, in: line.english)), ink: .label, key: 2 * index,
                               flight: flight)
                        if !line.chinese.isEmpty {
                            flying(Text(line.chinese).font(.system(size: size * 0.8125)), ink: .secondaryLabel,
                                   key: 2 * index + 1, flight: flight)
                        }
                    }
                }
            }
        }
        .font(.system(size: size, design: .serif).italic())
    }

    /// A text of the example, in `ink`, its letters drawn on their flight to or from the picture: each flies between
    /// its place and a point of the picture's subject, in the picture's colour there as it nears it (`WordsRenderer`).
    @ViewBuilder
    private func flying(_ text: Text, ink color: UIColor, key: Int, flight: Flight?) -> some View {
        // Opaque, its own lightness given to the renderer, which mixes the picture's colours from it.
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        #if os(iOS)
        let _ = color.resolvedColor(with: UITraitCollection(userInterfaceStyle: colorScheme == .dark ? .dark : .light))
            .getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        #else
        let _ = NSAppearance(named: colorScheme == .dark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance {
            color.usingColorSpace(.sRGB)?.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        }
        #endif
        let ink = SIMD3(Float(red), Float(green), Float(blue))
        let styled = text.foregroundStyle(Color(.sRGB, red: red, green: green, blue: blue))
        if let flight {
            let frame = flight.frames[key] ?? .zero
            styled
                .textRenderer(WordsRenderer(shown: .infinity, words: [], gone: flight.gone, trace: flight.trace,
                                            pictureRect: flight.picture.offsetBy(dx: -frame.minX, dy: -frame.minY),
                                            ink: ink, plain: true, baseOpacity: alpha))
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: { frames[key] = $0 }
        } else {
            styled.opacity(alpha)
        }
    }
}

extension Word {
    /// What its review card shows in place of its picture: the first example its page gives, with the example's
    /// Chinese, as the widget shows it; for a sentence, which has none, the line said with it in its exchange, the
    /// sentence's own being on the card already, in large. Nil without one.
    var exampleLines: [WordEntry.Line]? {
        guard let entry else { return nil }
        if isSentence {
            let others = (entry.exchange ?? []).filter { EntryStyle.key($0.english) != EntryStyle.key(text) }
            return others.isEmpty ? nil : others
        }
        let sense = entry.parts.lazy.flatMap(\.senses).first { !($0.example ?? "").isEmpty }
        return sense.map { [WordEntry.Line(english: $0.example ?? "", chinese: $0.exampleChinese ?? "")] }
    }

    /// Whether it is a sentence, which an exchange stands for its senses in: a word's entry may have an empty one.
    var isSentence: Bool { !(entry?.exchange ?? []).isEmpty }
}

/// A piece of a review card that comes in with the answer, out of a slight blur, `delay` after it shows, and goes at
/// once when the card asks again; unseen, it is not read out either.
private struct ComesIn: ViewModifier {
    var revealed: Bool
    var delay: Double

    func body(content: Content) -> some View {
        content
            .opacity(revealed ? 1 : 0)
            .blur(radius: revealed ? 0 : 8)
            .animation((revealed ? Animation.smooth(duration: 0.4).delay(delay) : Animation.smooth(duration: 0.15))
                        .speed(reviewPace), value: revealed)
            .accessibilityHidden(!revealed)
    }
}

/// How fast review's cards move: as designed, or slowed by `-reviewSlow <factor>` in DEBUG, to catch them in
/// screenshots.
let reviewPace: Double = {
    #if DEBUG
    let slow = UserDefaults.standard.double(forKey: "reviewSlow")
    if slow > 1 { return 1 / slow }
    #endif
    return 1
}()

/// A 48 pt glass circle round the ring, where it stands on its own.
private struct OwnGlass: ViewModifier {
    let shown: Bool
    /// Whether the glass answers a finger, as a button's does.
    var interactive = false

    func body(content: Content) -> some View {
        if shown {
            content
                .frame(width: WallMetrics.barHeight, height: WallMetrics.barHeight)
                .glassEffect(interactive ? .regular.interactive() : .regular, in: .circle)
        } else {
            content
        }
    }
}

/// Today's review as a ring at the bottom left, in a glass circle like the bar's buttons (user, 2026-10-10: "要不要放到
/// 类似按钮的那种圆形玻璃中"): green as it fills. Once every word of the day is remembered, its line runs on into a check,
/// the way the iPhone Duo's status icon moves (`DuoLine`), and back the same way when one is forgotten: chosen after
/// five other ways ("大方向对了"), flung out twice as far as it first was ("更开那个我最喜欢"). For whoever goes on, the
/// ring goes round again (user, 2026-12-24: "圆环转第二圈…那转吧，转吧"), the check small in it from then on: today is
/// done, however far this round has come.
/// No number: review never counts.
struct TodayRing: View {
    var progress: Double
    /// How often it has closed today before (`Recall.Today.rounds`).
    var rounds = 0
    /// Whether it stands in a glass circle of its own: not in the column down the side of the screen (iPhone Duo),
    /// whose own glass it stands in there.
    var ownGlass = true
    /// Whether its glass answers a finger: it is a button (`ReviewView.ring`).
    var interactive = false
    /// The line's way between the ring (0) and the check (1).
    @State private var line: Run
    /// How far round the ring is drawn: the ring the line comes back as, and leaves from.
    @State private var fill: Glide
    /// Whether either is still on its way, so the ring is drawn afresh every frame only then, and when both are there.
    @State private var moving = false
    @State private var until = Date.distantPast

    /// Seconds the line takes from the ring to the check, or back.
    static let duration = 1.0

    /// The line's run, at an even pace, from where it was to where it is headed.
    struct Run {
        var from: Double
        var to: Double
        var start: Date
        var length: TimeInterval

        var end: Date { start.addingTimeInterval(length) }

        func value(at date: Date) -> Double {
            guard length > 0 else { return to }
            return from + (to - from) * min(max(date.timeIntervalSince(start) / length, 0), 1)
        }
    }

    /// The ring's fill on its way to `target`: a critically damped spring, as SwiftUI's `.smooth`, sent on from where
    /// it is at the speed it has whenever it is sent somewhere else.
    struct Glide {
        var target: Double
        var offset = 0.0
        var velocity = 0.0
        var start = Date.distantPast
        var omega = 1.0

        /// As good as there: within a two-thousandth of where it set off from.
        var end: Date { start.addingTimeInterval(10 / omega) }

        func value(at date: Date) -> Double {
            let t = date.timeIntervalSince(start)
            guard t < 10 / omega else { return target }
            let since = max(t, 0)
            return target + (offset + (velocity + omega * offset) * since) * exp(-omega * since)
        }

        func speed(at date: Date) -> Double {
            let t = date.timeIntervalSince(start)
            guard t < 10 / omega else { return 0 }
            let since = max(t, 0)
            return (velocity - omega * (velocity + omega * offset) * since) * exp(-omega * since)
        }

        /// On to `target` from where it is at `date`, settling in about `response` seconds.
        func going(to target: Double, at date: Date, response: Double) -> Glide {
            Glide(target: target, offset: value(at: date) - target, velocity: speed(at: date), start: date,
                  omega: 2 * .pi / response)
        }
    }

    init(progress: Double, rounds: Int = 0, ownGlass: Bool = true, interactive: Bool = false) {
        self.progress = progress
        self.rounds = rounds
        self.ownGlass = ownGlass
        self.interactive = interactive
        let time: Double = progress >= 1 ? 1 : 0
        _line = State(initialValue: Run(from: time, to: time, start: .distantPast, length: 0))
        _fill = State(initialValue: Glide(target: min(progress, 1)))
    }

    var body: some View {
        let line = line, fill = fill, moving = moving
        // Worked out frame by frame from the line's run and the ring's glide, not left to SwiftUI's animations: the two
        // were one animated value, and any change on the way, even of the ring alone, took the line on with it, twice as
        // fast and then slowing (measured 2026-10-10, as the check came back with a word forgotten and then another).
        TimelineView(.animation(paused: !moving)) { context in
            let date = moving ? context.date : .distantFuture
            let time = line.value(at: date)
            ZStack {
                // The faint track, and the small check, only with the ring: gone the moment the line sets off ("甩的时候背
                // 后的淡绿不该有啊"), and coming up under it over the last stretch as it lands back as the ring.
                ZStack {
                    Circle()
                        .stroke(.green.opacity(0.2), lineWidth: 3.5)
                    if rounds > 0 {
                        Image(systemName: "checkmark")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(.green)
                    }
                }
                .opacity(line.to == 0 ? min(max(1 - time / 0.15, 0), 1) : (time > 0.0005 ? 0 : 1))
                DuoLine(fill: fill.value(at: date), time: time, duration: Self.duration, extraTurns: 0, flingScale: 2)
                    .stroke(.green, style: StrokeStyle(lineWidth: 3.5 - 0.5 * min(time * 2, 1), lineCap: .round,
                                                       lineJoin: .round))
            }
            .transaction { $0.animation = nil }
        }
        .frame(width: 22, height: 22)
        .modifier(OwnGlass(shown: ownGlass, interactive: interactive))
        .onChange(of: progress) { _, new in show(new) }
        .task(id: until) {
            let rest = until.timeIntervalSinceNow
            guard rest > -1 else { return }
            // A frame past the end, so the last one drawn has both where they were going.
            try? await Task.sleep(for: .seconds(max(rest, 0) + 0.05))
            if !Task.isCancelled { self.moving = false }
        }
        .accessibilityElement()
        .accessibilityLabel("Today’s Review")
        .accessibilityValue(Self.spoken(progress: progress, rounds: rounds))
    }

    static func spoken(progress: Double, rounds: Int) -> String {
        let percent = "\(Int((progress * 100).rounded())) percent"
        return progress >= 1 ? "Done" : rounds > 0 ? "Done, and \(percent) again" : percent
    }

    /// Takes the ring towards `progress` from wherever it is. Done, the ring closes and its line runs on into the check,
    /// or turns back that way from wherever it is. Not done, the line runs back from wherever it is into the ring as
    /// far as today has come, at its own even pace whatever happens to the ring meanwhile (user, 2026-10-10: "对勾回到
    /// 非闭环圆圈的过程中圆环如果发生变化动画会卡", "还是有问题"); the ring glides to each change on the way, from where
    /// it is, at the speed it has.
    private func show(_ progress: Double) {
        let now = Date.now
        let at = line.value(at: now)
        if progress >= 1 {
            fill = fill.going(to: 1, at: now, response: 0.3)
            if at == 0 && line.to == 0 {
                // At rest as the ring: it closes first, and the line sets off from the closed ring.
                line = Run(from: 0, to: 1, start: now.addingTimeInterval(0.3), length: Self.duration)
            } else if line.to != 1 {
                line = Run(from: at, to: 1, start: now, length: Self.duration * (1 - at))
            }
        } else {
            fill = fill.going(to: progress, at: now, response: 0.5)
            if line.to != 0 {
                line = Run(from: at, to: 0, start: now, length: Self.duration * at)
            }
        }
        moving = true
        until = max(line.end, fill.end)
    }
}

/// Where the screen has room for it (iPhone Duo's inner screen), the streak and the daily goal come out of their own
/// buttons in the bar, no wider than what is left beside the card: as sheets they lay over the card in play, whose
/// picture came through behind the figures as smears of its colours (2026-12-25). Elsewhere they are sheets as before.
enum ReviewPopover {
    static let width: CGFloat = 290
}

extension View {
    /// Out of a button in a bar, with nothing of the button's own handed down: its colour, and the bar's larger symbols,
    /// which had the streak's flame half as tall again as its number.
    func inPopover() -> some View {
        tint(nil).imageScale(.medium)
    }
}

/// The words to remember each day, set from today's ring (user, 2026-11-01: "还是要设置一个每日目标，这个大家才有动力
/// 学习"): a large number with − and + either side, as Fitness changes its Move goal, in steps of five, kept as it is
/// changed, the ring following.
struct DailyGoalSheet: View {
    @AppStorage(Recall.goalKey) private var goal = Recall.defaultGoal
    @Environment(\.dismiss) private var dismiss

    private static let step = 5
    private static let range = 5...200

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                Text("Words to remember each day")
                    .font(.headline)
                    .foregroundStyle(.secondary)
                HStack(spacing: 0) {
                    Button("Fewer", systemImage: "minus") { change(by: -Self.step) }
                        .disabled(goal <= Self.range.lowerBound)
                    Text(goal, format: .number)
                        .font(.system(size: 64, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .contentTransition(.numericText(value: Double(goal)))
                        .fixedSize()
                        .frame(maxWidth: .infinity)
                    Button("More", systemImage: "plus") { change(by: Self.step) }
                        .disabled(goal >= Self.range.upperBound)
                }
                .frame(maxWidth: 274)
                .padding(.horizontal, 20)
                .labelStyle(BarCircle())
                .buttonStyle(.plain)
                Text("Any you miss come back until you’ve remembered them all.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // In the middle of the sheet, as the streak's calendar is in its own, whichever side the column runs down.
            .ignoresSafeArea(.container, edges: .horizontal)
            .navigationTitle("Daily Goal")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirming) {
                    Button(role: .confirm) { dismiss() }
                }
            }
        }
        #if os(macOS)
        .frame(width: 420, height: 340)
        #else
        .frame(idealWidth: ReviewPopover.width, idealHeight: 284)
        #endif
        .presentationDetents([.medium])
        .sensoryFeedback(.selection, trigger: goal)
    }

    private func change(by amount: Int) {
        withAnimation(.smooth) { goal = min(max(goal + amount, Self.range.lowerBound), Self.range.upperBound) }
    }
}

/// The springs and curves the Duo's status icon moves on, as reacticx rebuilt them (helper.ts): a damped spring whose
/// start is eased in, finished off with a smootherstep, so every part sets off softly, overshoots a touch and settles.
enum DuoMotion {
    static let decay = 6.5
    static let onset = 0.16

    static func phase(_ t: Double, _ window: (Double, Double)) -> Double {
        min(1, max(0, (t - window.0) / (window.1 - window.0)))
    }

    static func smoother(_ a: Double) -> Double { a * a * a * (a * (a * 6 - 15) + 10) }

    /// Up and back down: 0 at both ends, 1 in the middle.
    static func bump(_ a: Double) -> Double {
        let rise = a * (1 - a)
        return 64 * rise * rise * rise
    }

    static func warp(_ a: Double) -> Double {
        let eased = a < onset ? a * a / (2 * onset) : a - onset / 2
        return eased / (1 - onset / 2)
    }

    static func response(_ a: Double, _ damping: Double) -> Double {
        let natural = decay / damping
        let damped = natural * sqrt(1 - damping * damping)
        return 1 - exp(-decay * a) * (cos(damped * a) + (decay / damped) * sin(damped * a))
    }

    static func spring(_ t: Double, _ window: (Double, Double), _ damping: Double) -> Double {
        let linear = phase(t, window)
        if linear <= 0 { return 0 }
        if linear >= 1 { return 1 }
        let a = warp(linear)
        return response(a, damping) + (1 - response(1, damping)) * smoother(a)
    }

    static func softAbs(_ value: Double, _ softness: Double) -> Double {
        sqrt(value * value + softness * softness) - softness
    }
}

/// The ring's line on its way into the check, at `time` (0 to 1 of the way). Open, it is the ring filled from the top as
/// far as `fill`. Closed, it is one line drawn from its middle outwards by its curvature, as the Duo's arc is: its
/// ends draw back from the top where they met as it winds up the other way and then swings round anticlockwise, flung
/// out from the middle by its speed, leaning and stretching with it; as it comes round to where the check's long
/// stroke lies it straightens, and folds at the check's corner, overshooting a little, onto the system `checkmark`,
/// 19 pt bold, as measured in the ring's glass (2026-10-10): short stroke from (−6.5, 1.0) to (−1.67, 6.83), long one
/// to (6.88, −6.55), from the glass's middle, against a ring of radius 11.
struct DuoLine: Shape {
    var fill: Double
    var time: Double
    var duration: Double
    var extraTurns: Double
    var flingScale: Double

    // The check, against a ring of radius 11: its length, where its corner lies from its middle along it, the turn
    // there, and its middle's place and heading.
    private static let shortStroke = hypot(-1.67 - -6.5, 6.83 - 1.0)
    private static let longStroke = hypot(6.88 - -1.67, -6.55 - 6.83)
    private static let checkLength = shortStroke + longStroke
    private static let cornerFromMiddle = shortStroke - checkLength / 2
    private static let firstHeading = atan2(6.83 - 1.0, -1.67 - -6.5)
    private static let secondHeading = atan2(-6.55 - 6.83, 6.88 - -1.67)
    private static let corner = secondHeading - firstHeading
    private static let middle = CGPoint(x: -1.67 + (6.88 + 1.67) * (checkLength / 2 - shortStroke) / longStroke,
                                       y: 6.83 + (-6.55 - 6.83) * (checkLength / 2 - shortStroke) / longStroke)

    /// Degrees round the ring of the line's middle: from the middle of the ring as far as it is drawn (the bottom, closed),
    /// winding up the other way first, then swinging anticlockwise to where its heading is the long stroke's.
    private func orbit(_ t: Double) -> Double {
        let end = Self.secondHeading * 180 / .pi - 90 - 360 * extraTurns
        let start = -90 + 180 * min(max(fill, 0), 1)
        return start + 18 * DuoMotion.bump(DuoMotion.phase(t, (0, 0.24)))
            + (end - start) * DuoMotion.spring(t, (0.06, 0.8), 0.78)
    }

    func path(in rect: CGRect) -> Path {
        let radius = min(rect.width, rect.height) / 2
        let center = CGPoint(x: rect.midX, y: rect.midY)
        var path = Path()
        guard time > 0.0005 else {
            guard fill > 0.004 else { return path }
            path.addArc(center: center, radius: radius, startAngle: .degrees(-90), endAngle: .degrees(-90 + 360 * fill),
                        clockwise: false)
            return path
        }
        let unit = radius / 11
        let t = time
        // Degrees a second, round the ring.
        let step = 0.002
        let speed = (orbit(t + step) - orbit(t - step)) / (2 * step) / duration
        let flung = 2.2 * flingScale * unit * tanh(4e-6 * speed * speed / (2.2 * flingScale))
        let angle = orbit(t) * .pi / 180
        let shrink = DuoMotion.spring(t, (0.0, 0.5), 0.8)
        let bend = DuoMotion.spring(t, (0.42, 0.95), 0.72)
        let settle = DuoMotion.spring(t, (0.4, 0.9), 0.8)

        // The line's length, its middle's place and heading, and how far it has folded.
        let ringLength = 2 * Double.pi * radius * min(max(fill, 0.001), 1)
        let length = ringLength + (Self.checkLength * unit - ringLength) * shrink
            + 0.0035 * unit * DuoMotion.softAbs(speed, 60)
        let swung = CGPoint(x: center.x + (radius + flung) * cos(angle), y: center.y + (radius + flung) * sin(angle))
        let landed = CGPoint(x: center.x + Self.middle.x * unit, y: center.y + Self.middle.y * unit)
        let anchor = CGPoint(x: swung.x + (landed.x - swung.x) * settle, y: swung.y + (landed.y - swung.y) * settle)
        let heading = angle + .pi / 2 + 0.01 * speed * .pi / 180 * (1 - settle)
        let ringCurvature = 1 / (radius + flung)
        let cornerAt = Self.cornerFromMiddle * length / Self.checkLength
        let sharpness = 2.0 * unit + (0.35 * unit - 2.0 * unit) * min(bend, 1)

        func curvature(_ s: Double) -> Double {
            let spread = (s - cornerAt) / sharpness
            let fold = Self.corner * exp(-0.5 * spread * spread) / (sharpness * sqrt(2 * .pi))
            return ringCurvature * (1 - bend) + fold * bend
        }

        // Out from the middle both ways, a heading carried along by the curvature.
        let count = 140
        let ds = length / 2 / Double(count)
        var forward = [anchor]
        var point = anchor
        var direction = heading
        for i in 0..<count {
            direction += curvature((Double(i) + 0.5) * ds) * ds
            point = CGPoint(x: point.x + cos(direction) * ds, y: point.y + sin(direction) * ds)
            forward.append(point)
        }
        var backward: [CGPoint] = []
        point = anchor
        direction = heading
        for i in 0..<count {
            direction -= curvature(-(Double(i) + 0.5) * ds) * ds
            point = CGPoint(x: point.x - cos(direction) * ds, y: point.y - sin(direction) * ds)
            backward.append(point)
        }
        path.move(to: backward.last ?? anchor)
        for p in backward.reversed().dropFirst() { path.addLine(to: p) }
        for p in forward { path.addLine(to: p) }
        return path
    }
}
