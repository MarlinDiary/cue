import SwiftUI

/// The voice as three bars, in the fields while they listen: each goes with a band of its pitch, low to high from left to
/// right, so they move apart as the sounds said do; and as what was said is written out they draw in to dots, lit one after
/// another. As in the user's other app (`VoiceMeter`); before, four bars rose together, each by its own share of how loud
/// it was.
struct VoiceBars: View {
    /// Whether what was said is being written out, rather than listened to.
    var writing: Bool
    @State private var motion = VoiceMotion()
    @Environment(\.accessibilityReduceMotion) private var calm

    private static let width: CGFloat = 3.5
    private static let spacing: CGFloat = 6.25
    private static let longest: CGFloat = 16

    var body: some View {
        TimelineView(.animation) { timeline in
            let bars = bars(at: timeline.date)
            HStack(spacing: Self.spacing - Self.width) {
                ForEach(bars.indices, id: \.self) { index in
                    Capsule()
                        .frame(width: Self.width, height: Self.width + bars[index].height * (Self.longest - Self.width))
                        .opacity(bars[index].light)
                }
            }
        }
        .frame(height: Self.longest)
    }

    private func bars(at date: Date) -> [VoiceMotion.Bar] {
        motion.move(to: date, doing: writing ? .writing : .listening, calm: calm)
        return motion.bars
    }
}

/// Where the three bars stand from one frame to the next. Each follows its band of what was heard a moment before as a
/// spring that doesn't overshoot, quick to rise and slower to fall back, as a level meter's do.
@MainActor
final class VoiceMotion {
    enum Doing { case nothing, listening, writing }

    struct Bar {
        /// From a dot, 0, to its longest, 1.
        var height = 0.0
        /// How bright it is, 0–1: as what was said is written out, its dot is lit in its turn.
        var light = 1.0
    }

    private(set) var bars = [Bar](repeating: Bar(), count: 3)
    private var heights = [Settling](repeating: Settling(), count: 3)
    private var listening = Settling()
    private var writing = Settling()
    /// When what was said began to be written out, for the dots to be lit from the first.
    private var wrote: Date?
    private var last: Date?

    /// How far into the past the bars go: what is heard comes a tenth of a second at a time.
    private static let behind = 0.12

    func move(to date: Date, doing: Doing, calm: Bool) {
        let step = last.map { min(0.1, max(0, date.timeIntervalSince($0))) } ?? 0
        last = date
        listening.move(to: doing == .listening ? 1 : 0, rate: 14, over: step)
        writing.move(to: doing == .writing ? 1 : 0, rate: 14, over: step)
        if doing != .writing { wrote = nil } else if wrote == nil { wrote = date }
        let time = date.timeIntervalSinceReferenceDate
        let voice = doing == .listening ? Dictation.shared.voice(at: time - Self.behind) ?? [0, 0, 0] : [0, 0, 0]
        for index in bars.indices {
            let offset = Double(index)
            // In silence, hardly stirring, a slow wave along them, for it to show that it listens.
            let stir = calm ? 0.2 : 0.2 + 0.06 * sin(time * 2 * .pi / 1.6 - offset * 1.2)
            // Calm, they go together, as loud as the voice is.
            let level = calm ? voice.reduce(0, +) / 3 : voice[index]
            // The middle one a little longer, as a voice's shape is.
            let share = index == 1 ? 1 : 0.82
            let height = listening.value * (stir + (1 - stir) * share * level)
            heights[index].move(to: height, rate: height > heights[index].value ? 30 : 12, over: step)
            // Lit in turn, left to right, once every 1.2 s.
            let turn = wrote.map { date.timeIntervalSince($0) / 1.2 - offset * 0.2 } ?? 0
            let dark = calm ? 0.5 : 0.5 + 0.5 * cos(2 * .pi * turn)
            bars[index] = Bar(height: heights[index].value, light: 1 - 0.75 * writing.value * dark)
        }
    }

    /// Whether nothing moves any more.
    var isStill: Bool { !([listening, writing] + heights).contains { !$0.isSettled(at: 0) } }
}

/// A share, 0–1, that goes where it is sent as a spring that doesn't overshoot, setting off and settling gently.
struct Settling {
    private(set) var value = 0.0
    private var speed = 0.0

    /// `rate` is the spring's natural frequency, in radians a second.
    mutating func move(to target: Double, rate: Double, over step: Double) {
        let off = value - target
        let fade = exp(-rate * step)
        let pull = (speed + rate * off) * step
        value = target + (off + pull) * fade
        speed = (speed - rate * pull) * fade
        if value < 0 || value > 1 {
            value = min(1, max(0, value))
            speed = 0
        }
    }

    func isSettled(at target: Double) -> Bool { abs(value - target) < 0.004 && abs(speed) < 0.04 }
}
