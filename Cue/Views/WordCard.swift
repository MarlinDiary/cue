import os
import SwiftUI

/// Siri's cards are one template scaled to the column: type, padding and corner radius all grow with the card's
/// width, while the gaps between cards stay fixed. Everything here is measured from the iOS 27 Siri app at a
/// 179 pt card.
enum CardMetrics {
    static let baseWidth: CGFloat = 179
    /// Width over height. Siri's cards are a touch squatter than 4:3: 179 by 238 pt on a 402 pt phone, and 562 by
    /// 748 px (at 3x) on a 420 pt phone.
    static let aspect: CGFloat = 562 / 748
    static let radiusRatio: CGFloat = 39 / 179
}

/// Continuous corners (Apple's squircle, as Siri's cards measure) whose radius follows the card's width. Insetting
/// keeps the corners concentric.
struct CardShape: InsettableShape {
    var insetAmount: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        // Every card on the wall is the same size, and SwiftUI asks each one's path several times (its glass, its touch
        // area, its menu's lift): a continuous corner is costly to work out, so each size's is worked out once and
        // moved into place.
        let key = CardPathKey(width: rect.width, height: rect.height, inset: insetAmount)
        if let path = Self.paths.withLock({ $0[key] }) { return path.offsetBy(dx: rect.minX, dy: rect.minY) }
        let radius = rect.width * CardMetrics.radiusRatio - insetAmount
        let path = RoundedRectangle(cornerRadius: max(radius, 0), style: .continuous)
            .path(in: CGRect(origin: .zero, size: rect.size).insetBy(dx: insetAmount, dy: insetAmount))
        Self.paths.withLock { paths in
            if paths.count > 64 { paths.removeAll() }
            paths[key] = path
        }
        return path.offsetBy(dx: rect.minX, dy: rect.minY)
    }

    private struct CardPathKey: Hashable, Sendable {
        let width, height, inset: CGFloat
    }

    /// Shapes are asked for their paths on whichever thread draws them, hence the lock.
    private static let paths = OSAllocatedUnfairLock<[CardPathKey: Path]>(initialState: [:])

    func inset(by amount: CGFloat) -> CardShape {
        var shape = self
        shape.insetAmount += amount
        return shape
    }
}

#if os(iOS)
/// The line round the system's glass, a pixel wide and darker down its sides: its round buttons have it, and Siri's own
/// cards, but not glass as large as a card, whose edge couldn't be seen on the white the wall stands on beside a page
/// (iPhone Duo's inner screen; user, 2026-12-25: "你看看人家 Siri"). Measured from Siri's cards there, and the shadow with it
/// (`shadow(in:)`). In the dark a card's glass is lighter than the wall and needs neither.
struct CardRim: View {
    @Environment(\.displayScale) private var scale
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        if scheme == .light {
            GeometryReader { Image(uiImage: Self.line(round: $0.size, scale: scale)) }.allowsHitTesting(false)
        }
    }

    /// How dark it is along the top and the foot, and down the sides, turning from the one to the other along the corners.
    private static let shades: CGGradient? = {
        let level = UIColor.black.withAlphaComponent(0.2).cgColor, upright = UIColor.black.withAlphaComponent(0.5).cgColor
        let stops: [(degrees: CGFloat, color: CGColor)] = [
            (0, upright), (42, upright), (67, level), (113, level), (138, upright),
            (222, upright), (247, level), (293, level), (318, upright), (360, upright),
        ]
        return CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: stops.map(\.color) as CFArray,
                          locations: stops.map { $0.degrees / 360 })
    }()

    /// The line round a card of a size, drawn once for all of that size, which is all of the wall. Stroked round each card
    /// as it came in, it cost the wall one frame in eight as it was flung through (in the simulator, 2026-12-25).
    private static func line(round size: CGSize, scale: CGFloat) -> UIImage {
        let key = LineKey(width: size.width, height: size.height, scale: scale)
        if let line = lines[key] { return line }
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        let line = UIGraphicsImageRenderer(size: size, format: format).image { renderer in
            guard let shades else { return }
            let context = renderer.cgContext, width = 1 / scale
            context.addPath(CardShape(insetAmount: width / 2).path(in: CGRect(origin: .zero, size: size)).cgPath)
            context.setLineWidth(width)
            context.replacePathWithStrokedPath()
            context.clip()
            CGContextDrawConicGradient(context, shades, CGPoint(x: size.width / 2, y: size.height / 2), 0)
        }
        if lines.count > 16 { lines.removeAll() }
        lines[key] = line
        return line
    }

    private struct LineKey: Hashable {
        let width, height, scale: CGFloat
    }

    private static var lines: [LineKey: UIImage] = [:]

    /// The shadow under the card, to be cast where nothing cuts it off: 8 pt round and 3 down.
    static func shadow(in scheme: ColorScheme) -> Color { .black.opacity(scheme == .light ? 0.055 : 0) }
}
#endif

/// One word on the wall: a 3:4 Liquid Glass card. Everything inside it is plain content, never more glass.
struct WordCard: View {
    let word: Word
    /// Whether its word's page stands beside the wall (iPhone Duo's inner screen): a fine line round it then, close on
    /// its edge, in its picture's colour, the colour the page beside it lights up in (user, 2026-11-01: "描个边框，但是
    /// 用对应的颜色去描这个边框，而且边框的话要贴合，要窄"; it had been its glass tinted with the colour).
    var picked = false
    /// The colour of that line, found once it is picked: its picture's, or black where there is none.
    @State private var ring: Color?
    /// The title's frame while a new word is written, for the user's own words to rise into when the headword turns out
    /// to be them.
    @State private var titleFrame: CGRect = .zero
    /// Whether the title needs more than two lines at full size: a long sentence, which the card shows in English alone,
    /// on as many as four lines at full size rather than shrunk into two (user, 2026-10-06: "只显示英文似乎也可以",
    /// "句子为啥不多写几行").
    @State private var titleIsLong = false

    var body: some View {
        Color.clear
            .aspectRatio(CardMetrics.aspect, contentMode: .fit)
            .overlay {
                GeometryReader { proxy in
                    content(scale: proxy.size.width / CardMetrics.baseWidth, size: proxy.size)
                        .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
                }
            }
            // Plain glass: interactive glass lights up a glow under the finger, which reads as an odd oval mask
            // on a card this large. `CardPressStyle` gives the press feedback instead.
            .glassEffect(.regular, in: CardShape())
            .overlay {
                // Once its colour is found: black until then, it flashed as the app was opened (seen 2026-12-25). Only the
                // line fades: the card's picture, in at the same moment, faded in with it, after all the others'.
                ZStack {
                    if picked, let ring {
                        CardShape()
                            .strokeBorder(ring, lineWidth: 2)
                            .transition(.opacity)
                    } else {
                        #if os(iOS)
                        CardRim().transition(.opacity)
                        #endif
                    }
                }
                .animation(.smooth(duration: 0.25), value: picked)
                .animation(.smooth(duration: 0.25), value: ring)
            }
            .contentShape(CardShape())
            // Off the main thread, as the page finds the same colour.
            .task(id: picked ? word.picture ?? Data() : nil) {
                guard picked else { return }
                guard let data = word.picture else { return ring = .primary }
                ring = await Task.detached(priority: .userInitiated) { PictureTint.color(for: data) }.value ?? .primary
            }
    }

    private func content(scale s: CGFloat, size: CGSize) -> some View {
        // A new word's card is written in front of the user: the user's own words wait in the middle, then the
        // headword, the meaning and the picture's description come in word by word as AI sends them, one after another.
        let generation = Lexicographer.shared.generation(for: word)
        let schedule = generation?.cardSchedule
        let title = generation.map { $0.headword ?? " " } ?? word.text
        let summary = (generation.map(\.summary) ?? word.entry?.summary)
            .map { Senses.lines($0, size: 16 * s, width: size.width - 40 * s) }
        // A new word that couldn't be written says why where its meaning would be, under all of what was typed.
        let failure = generation == nil ? Lexicographer.shared.failure(for: word).flatMap { $0.isNew ? $0 : nil } : nil
        let showsPicture = WordPicture.isShown(for: word, hasPicture: word.picture != nil)
        let titleFont = Font.system(size: 24 * s, weight: .bold)
        let inner = CGSize(width: size.width - 40 * s, height: size.height - 40 * s)
        // The user's own words hold the card until the headword is in; when they are the headword, they stand in for
        // the title until then.
        let holding = generation.map { $0.headword == nil || !$0.cardSchedule.isDone(0, at: .now) } ?? false
        let standingIn = holding && generation?.same == true
        // A long sentence takes up to four lines; a phrase two; a single word one, shrinking to fit: "sophisticated" lost
        // its last letter to a line of its own while its card was written.
        // Only a sentence too long for two lines is set on up to four, in English alone. A long phrase ("fish with
        // pickled mustard greens") keeps two lines, shrinking to fit, and its Chinese (user, 2026-10-07: it took four).
        let couldBeSentence = EntryStyle.isSentence(title, summary: summary)
        let longSentence = titleIsLong && couldBeSentence && failure == nil
        let titleLines = EntryStyle.isOneWord(title) ? 1 : longSentence || failure != nil ? 4 : 2
        // No date: when a word was saved says little about it. The word leads, as on its page.
        return VStack(alignment: .leading, spacing: 0) {
            // The title takes the lines it needs, at the top. A two-line box with the title on its bottom line, kept so
            // nothing moved when the user's words in the title's place gave way to a longer headword, left a single
            // word sitting low under an empty line ("dog"); with the user's words waiting in the middle instead,
            // nothing is shown below the title yet when its length becomes known.
            Group {
                if let schedule, let generation, !generation.same {
                    TypedLine(text: title, schedule: schedule, index: 0)
                } else {
                    Text(title)
                }
            }
            .font(titleFont)
            .lineLimit(titleLines)
            .minimumScaleFactor(0.6)
            .opacity(standingIn ? 0 : 1)
            .transaction(value: standingIn) { $0.animation = nil }
            .background {
                if generation != nil {
                    Color.clear
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("card")) } action: { titleFrame = $0 }
                }
            }

            if summary != nil || schedule != nil || failure != nil, !longSentence {
                Group {
                    if let schedule {
                        TypedLine(text: summary ?? " ", schedule: schedule, index: 1)
                    } else if let failure {
                        Text(failure.line)
                    } else if let summary {
                        Text(summary)
                    }
                }
                .font(.system(size: 16 * s))
                .foregroundStyle(.secondary)
                .lineLimit(showsPicture ? 2 : 6)
                .padding(.top, 6 * s)
            }

            if showsPicture {
                // Centred in the space left, where the page's picture lands when the card zooms open: the page sets it
                // under the word at the same size as here, once the page is scaled to the card's width.
                GeometryReader { proxy in
                    WordPicture(word: word, area: 10_700 * s * s, maxWidth: proxy.size.width,
                                maxHeight: proxy.size.height, schedule: schedule)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .padding(.top, 10 * s)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(alignment: .topLeading) {
            // The title at full size with no line limit, to tell a long sentence from one that fits its two lines; only
            // for a title that could be a sentence, as laying out a second title for every card on the wall cost each
            // one coming into sight.
            if couldBeSentence {
                let line = UIFont.systemFont(ofSize: 24 * s, weight: .bold).lineHeight
                Text(title)
                    .font(titleFont)
                    .fixedSize(horizontal: false, vertical: true)
                    .hidden()
                    .onGeometryChange(for: Bool.self) { $0.size.height > 2.5 * line } action: { titleIsLong = $0 }
            }
        }
        .coordinateSpace(.named("card"))
        .overlay(alignment: .topLeading) {
            // The user's own words, in the middle of the card until the headword comes.
            if let generation, let schedule, holding {
                GenerationPlaceholder(text: generation.placeholder, headword: generation.same ? generation.headword : nil,
                                      font: titleFont, fontSize: 24 * s,
                                      center: CGPoint(x: inner.width / 2, y: inner.height / 2), width: inner.width,
                                      slot: titleFrame, schedule: schedule, lines: titleLines)
                    .transition(.identity)
            }
        }
        .padding(20 * s)
    }
}

/// How a card's Chinese line is set when a word has two parts of speech ("adj. 谦逊的  v. 使谦卑") and they don't fit on
/// one line: the second on a line of its own. Left to run on, it was broken wherever the first line ended ("v. 使" over
/// "谦卑"), and on review's card, where the two are texts of their own, squeezed into what the first left of the line, in
/// as many as three (both seen 2026-12-25).
enum Senses {
    static func fit(_ text: String, size: CGFloat, width: CGFloat) -> Bool {
        (text as NSString).size(withAttributes: [.font: UIFont.systemFont(ofSize: size)]).width <= width
    }

    /// The line as the wall's card has it, which gives it two lines: where one of the two is longer than a line itself,
    /// they run on, or its end would be cut off.
    static func lines(_ summary: String, size: CGFloat, width: CGFloat) -> String {
        let senses = summary.components(separatedBy: "  ")
        guard senses.count > 1, !fit(summary, size: size, width: width),
              senses.allSatisfy({ fit($0, size: size, width: width) }) else { return summary }
        return senses.joined(separator: "\n")
    }
}

/// Cards sink a little under the finger and keep their exact shape, like App Store cards. `onPress`: told as the
/// card is pressed and let go of.
struct CardPressStyle: ButtonStyle {
    var onPress: (Bool) -> Void = { _ in }

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.spring(duration: 0.25), value: configuration.isPressed)
            .onChange(of: configuration.isPressed) { _, pressed in onPress(pressed) }
    }
}

/// The card a finger is on, while the wall isn't picking cards: one card at a time takes a touch then, as one opens at
/// a time (user, 2026-10-09: "在非这样的情况之下，我们正常的点击打开页面的这个详情的时候，我们现在居然允许的是两张卡片同时点击";
/// two fingers on two cards opened both, one page over the other).
@Observable
final class CardPress {
    private(set) var card: UUID?

    func press(_ id: UUID, _ pressed: Bool) {
        if pressed {
            if card == nil { card = id }
        } else if card == id {
            card = nil
        }
    }

    /// Lets go of a card gone from the wall with a finger on it, which says nothing as it goes.
    func gone(_ id: UUID) {
        if card == id { card = nil }
    }
}

/// Takes no touch while a finger is on another card (`CardPress`), unless the wall is picking cards (`picking`), when
/// fingers pick several at once.
struct CardPressLock: ViewModifier {
    let press: CardPress
    let id: UUID
    let picking: Bool

    func body(content: Content) -> some View {
        content
            .allowsHitTesting(picking || press.card == nil || press.card == id)
            .onDisappear { press.gone(id) }
    }
}
