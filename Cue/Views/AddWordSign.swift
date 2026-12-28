import SwiftUI

/// Add a Word's sign as it is held down and let go of (`HoldToSpeak`). The ＋ parts: its cross-stroke draws out to either
/// side and its upright in to the middle, three dots, where bars go with the voice (`VoiceMotion`). Let go of, the bars
/// draw back into the dots, lit one after another while what was said is written out, and the dots draw together into the
/// ＋ again, or first into a ✓ where the word isn't seen going up. The same three strokes all along, in the button's own
/// glass, as the dots of the “…” in the user's other app do (`VoiceMeter`): until then a black strip came up over it (user,
/// 2026-12-24: "干嘛弄成那种黑色的条子，而且动画过渡又非常的不自然…这些都不是我想要的").
@MainActor
final class AddWordSign {
    enum Look { case plus, bars, dots, tick }

    /// One of its strokes, round at both ends, from the sign's middle, each of the ＋'s four arms being 1 long.
    struct Stroke: Equatable {
        var from: CGPoint
        var to: CGPoint
        var light = 1.0
    }

    /// The sign in one frame: its strokes, and how thick they are.
    struct Drawing: Equatable {
        var strokes: [Stroke]
        var width: CGFloat
    }

    /// What it is, or is turning into.
    var look = Look.plus
    /// How far it has come up out of the button, over the finger that hides it there (`HoldBubble`), 0–1: as bars it is up.
    var lift: Double { lifted.value }

    private let voice = VoiceMotion()
    /// How far the ＋ has parted into the dots, and how far they have drawn into the ✓.
    private var parted = Settling()
    private var ticked = Settling()
    private var lifted = Settling()
    private var last: Date?

    /// How thick the bars are, which stand as wide all together as the ＋.
    private static let thick: CGFloat = 0.41
    /// The ✓ as the system draws it: the top of its short stroke, the corner, and the top of its long one.
    private static let tick = [CGPoint(x: -0.92, y: 0.09), CGPoint(x: -0.26, y: 0.92), CGPoint(x: 0.92, y: -0.92)]

    /// Whether it is the ＋, and nothing moves.
    var isStill: Bool {
        look == .plus && voice.isStill && ![parted, ticked, lifted].contains { !$0.isSettled(at: 0) }
    }

    func move(to date: Date, calm: Bool) {
        let step = last.map { min(0.1, max(0, date.timeIntervalSince($0))) } ?? 0
        last = date
        voice.move(to: date, doing: look == .bars ? .listening : look == .dots ? .writing : .nothing, calm: calm)
        ticked.move(to: look == .tick ? 1 : 0, rate: 16, over: step)
        // The ✓ goes back by way of the dots it came from: straight into the ＋, it looked like a bird half way.
        parted.move(to: look == .plus && ticked.value < 0.1 ? 0 : 1, rate: 14, over: step)
        lifted.move(to: look == .bars ? 1 : 0, rate: 16, over: step)
    }

    /// As it is now, the ＋'s strokes being `thin` thick, as the system draws the one it stands in for.
    func drawing(thin: CGFloat) -> Drawing {
        let open = parted.value
        var width = Self.mix(thin, Self.thick, open)
        // The cross-stroke's outer ends stay where they are as it parts, and the ＋ takes no more room for its bars.
        let end = 1 - width / 2
        let apart = Self.smooth(open / 0.65)
        let side = end * apart
        // Once it has parted, the outer dots may stand up as bars.
        let up = Self.smooth((open - 0.65) / 0.35)
        let bars = voice.bars.map { $0.height * end }
        var strokes = [
            Stroke(from: CGPoint(x: -end, y: -bars[0] * up), to: CGPoint(x: -side, y: bars[0] * up)),
            Stroke(from: CGPoint(x: 0, y: -Self.mix(end, bars[1], Self.smooth(open))),
                   to: CGPoint(x: 0, y: Self.mix(end, bars[1], Self.smooth(open)))),
            Stroke(from: CGPoint(x: side, y: -bars[2] * up), to: CGPoint(x: end, y: bars[2] * up)),
        ]
        for index in strokes.indices { strokes[index].light = voice.bars[index].light }
        if ticked.value > 0 {
            let tick = [Stroke(from: Self.tick[0], to: Self.tick[1]), Stroke(from: Self.tick[1], to: Self.tick[1]),
                        Stroke(from: Self.tick[1], to: Self.tick[2])]
            for index in strokes.indices { strokes[index] = Self.mix(strokes[index], tick[index], ticked.value) }
            width = Self.mix(width, thin, ticked.value)
        }
        return Drawing(strokes: strokes, width: width)
    }

    private static func mix(_ a: CGFloat, _ b: CGFloat, _ share: CGFloat) -> CGFloat { a + (b - a) * share }

    private static func mix(_ a: Stroke, _ b: Stroke, _ share: CGFloat) -> Stroke {
        Stroke(from: CGPoint(x: mix(a.from.x, b.from.x, share), y: mix(a.from.y, b.from.y, share)),
               to: CGPoint(x: mix(a.to.x, b.to.x, share), y: mix(a.to.y, b.to.y, share)),
               light: mix(a.light, b.light, share))
    }

    static func smooth(_ share: CGFloat) -> CGFloat {
        let x = min(max(share, 0), 1)
        return x * x * (3 - 2 * x)
    }
}

extension AddWordSign {
    /// How much of it is seen in the button, and in the glass that takes it up over the finger: one sign, in either.
    var shareInButton: Double { 1 - Self.smooth((lift - 0.1) / 0.3) }
    var shareOverFinger: Double { Self.smooth((lift - 0.25) / 0.35) }

    /// One of its strokes, as a line, the sign's arms `arm` points long from `middle`.
    static func line(_ stroke: Stroke, arm: CGFloat, middle: CGPoint) -> Path {
        var line = Path()
        line.move(to: CGPoint(x: middle.x + stroke.from.x * arm, y: middle.y + stroke.from.y * arm))
        // A dot is a line of hardly any length, for its round ends to be drawn.
        line.addLine(to: CGPoint(x: middle.x + stroke.to.x * arm, y: middle.y + stroke.to.y * arm + 0.01))
        return line
    }
}

/// The sign in one frame, `arm` points from its middle to each side, in the colour it is given. Handed the drawing and not
/// the sign, which stays the same one all along, and was drawn once.
/// Of plain shapes: a `Canvas`, the app's first, held the screen still for half a second as it was made (2026-12-24).
struct AddWordSignFace: View {
    var drawing: AddWordSign.Drawing
    var arm: CGFloat

    var body: some View {
        ZStack {
            ForEach(drawing.strokes.indices, id: \.self) { index in
                Line(stroke: drawing.strokes[index], arm: arm)
                    .stroke(style: StrokeStyle(lineWidth: drawing.width * arm, lineCap: .round))
                    .opacity(drawing.strokes[index].light)
            }
        }
        .frame(width: 2 * arm, height: 2 * arm)
        // As one: dimmed under a finger, or fading, the ＋ showed where its strokes cross.
        .compositingGroup()
    }

    private struct Line: Shape {
        var stroke: AddWordSign.Stroke
        var arm: CGFloat

        func path(in rect: CGRect) -> Path {
            AddWordSign.line(stroke, arm: arm, middle: CGPoint(x: rect.midX, y: rect.midY))
        }
    }
}
