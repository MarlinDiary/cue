import SwiftUI

/// Add a Word held down, to speak rather than type (iPhone Duo, where the field is away until called up; user,
/// 2026-12-22: "加号的话就没有语音输入的功能…长按语音输入"): the phone listens while it is held, and what was said goes up on
/// the wall as the finger lets go, as if typed and sent. No field and no keyboard come out for it, and the page stays
/// where it is; until then the field came out, listening (user, 2026-12-24: "它就不应该再弹出来那个语音输入框了…听我说话，
/// 然后就直接发出去了。等我松手的时候"). Slid off it before letting go, nothing goes up, as with any button.
@MainActor
@Observable
final class HoldToSpeak {
    enum Stage: Equatable {
        /// Not held, and nothing being written out.
        case away
        /// Held; `on`: with the finger on it still, or slid off, for letting go to add nothing.
        case held(on: Bool)
        /// Let go of: what was said is being written out.
        case writing
        /// It has gone up, for a moment, where it isn't seen going up on the wall.
        case added
    }

    private(set) var stage = Stage.away {
        didSet {
            sign.look = switch stage {
            case .away, .held(on: false): .plus
            case .held(on: true): .bars
            case .writing: .dots
            case .added: .tick
            }
            if stage != .away { isSigning = true }
        }
    }
    /// What the button shows meanwhile in place of its ＋, and whether it does: until that is the ＋ again.
    @ObservationIgnored let sign = AddWordSign()
    private(set) var isSigning = false
    /// Where Add a Word stands on the screen, as it was last touched.
    private(set) var circle = CGRect.zero
    /// Whether the touch it had last was held rather than tapped: the button's own tap, which comes as the finger lifts
    /// all the same, then does nothing (`AddWordButton`).
    @ObservationIgnored var wasHeld = false
    /// Counted up as something said goes up on the wall, and as the finger slides off and back on, to be felt.
    private(set) var added = 0
    private(set) var slides = 0
    var failure: DictationFailure?
    var gate: AIGate?

    /// Adds what was said, as if typed. Whether it is seen going up.
    @ObservationIgnored var add: (String) -> Bool = { _ in false }

    @ObservationIgnored private let dictation = Dictation.shared
    /// Which hold this is, and whether a finger still has it.
    @ObservationIgnored private var hold = 0
    @ObservationIgnored private var isHeld = false
    /// What was just said, still being listened to for its last sound.
    @ObservationIgnored private var trailing = false
    /// How many things said are being written out.
    @ObservationIgnored private var writing = 0
    /// Those that couldn't be: tried again, rather than said again.
    @ObservationIgnored private var unwritten: [Dictation.Recording] = []
    /// When the last message about them was answered.
    @ObservationIgnored private var answered = ContinuousClock.now

    /// This, to `Dictation`.
    private static let owner = "hold"
    /// How loud a voice comes to at the least, a quiet one: quieter all along, nothing was said, and nothing is asked of
    /// AI, which now and then makes words up out of silence.
    private static let quiet = 0.2
    /// How long it listens on after the finger has let go, which it does as the last sound is still being said.
    private static let trail: Duration = .milliseconds(250)
    /// How far the finger may roll off the button, thumbs being as they are, before it has slid off.
    private static let slack: CGFloat = 40

    /// Whether a finger is on it, and being listened to.
    var isListening: Bool { if case .held = stage { true } else { false } }

    /// A finger comes down on Add a Word, at `circle`.
    func touch(at circle: CGRect) {
        if self.circle != circle { self.circle = circle }
        wasHeld = false
    }

    /// The finger has let go of what it held, with the button's own tap coming at once if it does: VoiceOver's, which comes
    /// with no touch before it, is no part of the hold any more.
    func released() {
        Task {
            try? await Task.sleep(for: .seconds(0.3))
            if !isHeld { wasHeld = false }
        }
    }

    /// The sign is the ＋ again, and the button shows its own.
    func signed() { isSigning = false }

    /// Held down: it listens. Whether it does, or something stands before AI, which is told instead.
    func begin() -> Bool {
        // What Ask AI's field was told is still being written out.
        guard dictation.phase != .transcribing else { return false }
        if let stop = AIGate.check(needing: Points.dictation + Points.newWord) {
            gate = stop
            return false
        }
        if trailing { cut() }
        if dictation.phase == .recording { dictation.cancel() }
        hold += 1
        isHeld = true
        stage = .held(on: true)
        let hold = hold
        WallLog.note("hold \(hold) began")
        Task {
            do {
                // The one before, let go of before it began to listen, is still on its way out.
                var started = false
                while !started, isHeld, hold == self.hold {
                    started = try await dictation.start(for: Self.owner) { _ in }
                    if !started { try await Task.sleep(for: .milliseconds(20)) }
                }
                WallLog.note("hold \(hold) listening \(started)")
                // Let go of just as it began to.
                if started, !(isHeld && hold == self.hold) { dictation.cancel(for: Self.owner) }
                // At its longest, it goes as it is.
                if started {
                    try await Task.sleep(for: .seconds(Dictation.longest - 1))
                    if hold == self.hold { end() }
                }
            } catch {
                guard hold == self.hold else { return }
                WallLog.note("hold \(hold) failed: \(error)")
                isHeld = false
                tell(DictationFailure(error))
                settle()
            }
        }
        return true
    }

    /// The finger, still down, at `point`.
    func move(to point: CGPoint) {
        guard isHeld else { return }
        let on = Self.keeps(point, on: circle)
        guard stage != .held(on: on) else { return }
        stage = .held(on: on)
        slides += 1
    }

    /// Whether a finger at `point` is still on the button.
    static func keeps(_ point: CGPoint, on circle: CGRect) -> Bool {
        circle.insetBy(dx: -slack, dy: -slack).contains(point)
    }

    /// The finger lets go: what was said goes on its way, unless it slid off first or nothing was.
    func end() {
        guard isHeld else { return }
        isHeld = false
        WallLog.note(String(format: "hold %d ended, loudest %.2f", hold, dictation.loudest))
        guard stage == .held(on: true), dictation.isListening(for: Self.owner), dictation.loudest > Self.quiet else {
            if stage == .held(on: true), dictation.isDeaf { tell(DictationFailure(DictationError.couldNotRecord)) }
            dictation.cancel(for: Self.owner)
            return settle()
        }
        stage = .writing
        trailing = true
        let hold = hold
        Task {
            try? await Task.sleep(for: Self.trail)
            if trailing, hold == self.hold { cut() }
        }
    }

    /// The touch is taken away (a call, the Home Screen): nothing goes up.
    func cancel() {
        guard isHeld else { return }
        isHeld = false
        dictation.cancel(for: Self.owner)
        settle()
    }

    /// The last sound is in: what was said is written out, while the next thing may already be listened to.
    private func cut() {
        trailing = false
        guard let recording = dictation.take(for: Self.owner) else { return settle() }
        write { try? await recording.value }
    }

    /// Writes out what `recorded` hands over, and adds it.
    private func write(_ recorded: @escaping () async -> Dictation.Recording?) {
        writing += 1
        Task {
            // Left as soon as it was said, the app goes on until it is on the wall.
            let keepAlive = KeepAlive("Writing a word down")
            defer { keepAlive.end() }
            guard let recording = await recorded() else {
                writing -= 1
                return settle()
            }
            do {
                let said = Dictation.words(in: try await dictation.text(of: recording))
                writing -= 1
                guard !said.isEmpty else { return settle() }
                let seen = add(said)
                added += 1
                AccessibilityNotification.Announcement("Added \(said)").post()
                settle(ticked: !seen)
            } catch {
                writing -= 1
                unwritten.append(recording)
                tell(DictationFailure(error, kept: true))
                settle()
            }
        }
    }

    /// Told no sooner than the message before it has gone: told while that is still going, it never comes.
    private func tell(_ failure: DictationFailure) {
        Task {
            try? await Task.sleep(until: answered + .milliseconds(700))
            self.failure = failure
        }
    }

    /// What couldn't be written out, all of it, is tried again.
    func tryAgain() {
        answered = .now
        let recordings = unwritten
        unwritten = []
        for recording in recordings { write { recording } }
        settle()
    }

    /// What couldn't be written out is let go of.
    func giveUp() {
        answered = .now
        unwritten = []
    }

    /// What shows once a hold has ended, or something said has been written out: a ✓ for a moment, or whatever is still
    /// being written out. While held, it goes on showing that.
    private func settle(ticked: Bool = false) {
        guard !isHeld else { return }
        guard ticked else {
            // What went up just before goes on being told for its moment.
            if stage == .added, writing == 0 { return }
            stage = writing > 0 || trailing ? .writing : .away
            return
        }
        stage = .added
        let shown = added
        Task {
            try? await Task.sleep(for: .seconds(1.2))
            if !isHeld, stage == .added, added == shown { stage = writing > 0 ? .writing : .away }
        }
    }
}

/// Feels for Add a Word being held down, and shows in the button what comes of it (`AddWordSign`).
struct AddWordHold: ViewModifier {
    let hold: HoldToSpeak
    /// Where Add a Word stands on the screen when the app draws it itself (`FootCircle`).
    var circle: CGRect?
    /// Whether something covers the tabs, which a message about what was said would come up under.
    var covered: Bool
    /// Adds what was said, as if typed. Whether it is seen going up.
    var add: (String) -> Bool

    func body(content: Content) -> some View {
        content
            .overlay { HoldBubble(hold: hold) }
            .background { HoldFeeler(hold: hold, circle: circle, add: add) }
            .environment(hold)
            .background { HoldTells(hold: hold, covered: covered) }
    }
}

/// Add a Word where the app draws it itself, beside the tabs where they run along the foot of the screen (iPhone Duo's
/// inner screen held upright): a glass circle as tall as the tabs' capsule, as the system's own round button beside its
/// tabs is. Held down, its ＋ is `AddWordSign`, as the system's own is down the side.
struct FootCircle: ButtonStyle {
    let hold: HoldToSpeak

    func makeBody(configuration: Configuration) -> some View {
        // As good as nothing, for the glass to have something in it: with nothing at all it doesn't swell under the finger.
        Circle().fill(.white.opacity(0.001))
            .frame(width: WallMetrics.footCircle, height: WallMetrics.footCircle)
            .contentShape(.circle)
            .glassEffect(.regular.interactive(), in: .circle)
            // On the glass and not in it: drawn anew in it while it was swollen under the finger, the ＋ was left 8 pt off
            // the middle as it sprang back (2026-12-24). It swells as it would in it, and the light that comes on in the
            // glass under a finger falls on it too: black turns grey, and white stays white.
            .overlay {
                Sign(hold: hold)
                    .foregroundStyle(.primary)
                    .scaleEffect(configuration.isPressed ? 1.25 : 1)
                    .brightness(configuration.isPressed ? 0.4 : 0)
                    .animation(.spring(duration: 0.3), value: configuration.isPressed)
                    .allowsHitTesting(false)
            }
            .accessibilityRepresentation { configuration.label }
    }

    private struct Sign: View {
        let hold: HoldToSpeak
        @Environment(\.accessibilityReduceMotion) private var calm

        /// The ＋'s arms, and how thick they are against them, as its symbol is drawn 22 pt large and medium.
        private static let arm: CGFloat = 8.99
        private static let thin: CGFloat = 0.267

        var body: some View {
            TimelineView(.animation(paused: !hold.isSigning)) { timeline in
                let (drawing, share) = at(timeline.date)
                AddWordSignFace(drawing: drawing, arm: Self.arm).opacity(share)
            }
        }

        private func at(_ date: Date) -> (AddWordSign.Drawing, share: Double) {
            hold.sign.move(to: date, calm: calm)
            return (hold.sign.drawing(thin: Self.thin), hold.sign.shareInButton)
        }
    }
}

/// The sign over the finger, which hides the button it holds down: it comes up out of the button in glass of its own, round
/// as the button is, and goes back into it as the finger lets go or slides off, as the keyboard shows over a finger the
/// key under it.
private struct HoldBubble: View {
    let hold: HoldToSpeak
    @Environment(\.accessibilityReduceMotion) private var calm

    private static let size: CGFloat = 56
    /// How far over the button: clear of a fingertip.
    private static let rise: CGFloat = 80

    var body: some View {
        let circle = hold.circle
        ZStack {
            if hold.isSigning {
                TimelineView(.animation) { timeline in
                    let (drawing, share, lift) = at(timeline.date)
                    AddWordSignFace(drawing: drawing, arm: 11)
                        .foregroundStyle(.primary)
                        .frame(width: Self.size, height: Self.size)
                        .glassEffect(.regular, in: .circle)
                        .scaleEffect(calm ? 1 : 0.6 + 0.4 * lift)
                        .opacity(share)
                        .offset(y: calm ? -Self.rise : -Self.rise * lift)
                }
            }
        }
        .position(x: circle.midX, y: circle.midY)
        .ignoresSafeArea()
        .allowsHitTesting(false)
        // Said aloud, that it listens would be listened to as well: only what went up is told (`HoldToSpeak.write`).
        .accessibilityHidden(true)
    }

    private func at(_ date: Date) -> (AddWordSign.Drawing, share: Double, lift: Double) {
        hold.sign.move(to: date, calm: calm)
        return (hold.sign.drawing(thin: 0.234), hold.sign.shareOverFinger, hold.sign.lift)
    }
}

/// The messages and the sheets about it, watched here rather than by the whole wall.
private struct HoldTells: View {
    @Bindable var hold: HoldToSpeak
    var covered: Bool

    var body: some View {
        // Not over the next word being said, whose touch it would take away.
        let waits = covered || hold.isListening
        let failure = Binding(get: { waits ? nil : hold.failure }, set: { hold.failure = $0 })
        Color.clear
            .modifier(TellsFailure(failure: failure, tryAgain: hold.tryAgain, giveUp: hold.giveUp))
            .sheet(item: $hold.gate) { gate in
                AIGateSheet(gate: gate)
            }
            .sensoryFeedback(.impact(weight: .light), trigger: hold.added)
            .sensoryFeedback(.selection, trigger: hold.slides)
    }
}

/// Watched here, for the wall not to be drawn again with it.
private struct HoldFeeler: View {
    let hold: HoldToSpeak
    var circle: CGRect?
    var add: (String) -> Bool

    var body: some View { HoldReader(hold: hold, signs: hold.isSigning, circle: circle, add: add) }
}

/// Felt for on the window: down the side of the screen the system draws Add a Word itself, from its symbol and its
/// action, and drops every gesture, style and identifier put on it. The button keeps its touch, and its glass swells
/// under the finger and springs back from it as under any other; only its ＋ is drawn anew, frame by frame, for as long
/// as it is something else (`AddWordSign`). Changed through SwiftUI, the whole button was put in the old one's place in a
/// single frame, its glass jumping back under the finger (2026-12-24).
private struct HoldReader: UIViewRepresentable {
    let hold: HoldToSpeak
    var signs: Bool
    var circle: CGRect?
    var add: (String) -> Bool

    func makeUIView(context: Context) -> Reader { Reader(hold: hold) }

    func updateUIView(_ reader: Reader, context: Context) {
        reader.circle = circle
        if signs { reader.sign() }
        hold.add = add
    }

    final class Reader: UIView, UIGestureRecognizerDelegate {
        var circle: CGRect?

        private let hold: HoldToSpeak
        private let press = UILongPressGestureRecognizer()
        private let tick = UIImpactFeedbackGenerator(style: .medium)
        /// The system's button, the picture in it, and the ＋ it shows.
        private weak var button: UIButton?
        private weak var picture: UIImageView?
        private var plus: UIImage?
        private var size = CGSize.zero
        /// What it shows now instead, and what sees to it that it does.
        private var shown: UIImage?
        private var isSetting = false
        private var watch: NSKeyValueObservation?
        /// Its ＋'s arms against the room the symbol takes, and how thick they are against them: medium and large, as bars
        /// have their symbols.
        private static let arm = 0.382
        private static let thin: CGFloat = 0.234
        private var link: CADisplayLink?

        init(hold: HoldToSpeak) {
            self.hold = hold
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            // Sooner than the system's half a second: whoever holds it down is waiting to speak.
            press.minimumPressDuration = 0.3
            press.delegate = self
            press.addTarget(self, action: #selector(pressed))
        }

        required init?(coder: NSCoder) { fatalError("Not from a coder.") }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            press.view?.removeGestureRecognizer(press)
            window?.addGestureRecognizer(press)
        }

        /// Whether the touch is on Add a Word, and not on a page or a sheet over it: every other one is left alone.
        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard let view = touch.view, window?.rootViewController.map({ view.isDescendant(of: $0.view) }) == true
            else { return false }
            if let circle, circle.contains(touch.location(in: window)) {
                hold.touch(at: circle)
                button = nil
                picture = nil
            } else if link != nil, let button, button.isDescendant(of: view) {
                // Its ＋ is something else for now.
                hold.touch(at: hold.circle)
            } else if let picture = Self.plus(in: view) {
                button = sequence(first: picture as UIView, next: \.superview).first { $0 is UIButton } as? UIButton
                self.picture = picture
                plus = picture.image
                size = picture.bounds.size
                // In the middle of its glass, which is as large as our own bar's buttons (`BarCircle`).
                let middle = view.convert(CGPoint(x: view.bounds.midX, y: view.bounds.midY), to: window)
                hold.touch(at: CGRect(origin: middle, size: .zero).insetBy(dx: -WallMetrics.barHeight / 2,
                                                                          dy: -WallMetrics.barHeight / 2))
            } else {
                return false
            }
            tick.prepare()
            return true
        }

        /// Along with the button's own tap, which the app's circle feels for from the first touch on: made to choose, the
        /// tap would win.
        func gestureRecognizer(_ recognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

        private static func plus(in view: UIView) -> UIImageView? {
            func images(in view: UIView) -> [UIImageView] { [view as? UIImageView].compactMap(\.self) + view.subviews.flatMap(images) }
            guard view is UIControl, let plus = UIImage(systemName: "plus")?.imageAsset else { return nil }
            return images(in: view).first { $0.image?.imageAsset == plus }
        }

        @objc private func pressed() {
            switch press.state {
            case .began:
                hold.wasHeld = true
                // Before the microphone is on, for it to be felt at once.
                if hold.begin() { tick.impactOccurred() }
            case .changed:
                // In the window: with none named, a gesture tells it as the screen lies when that is on its side.
                hold.move(to: press.location(in: window))
            case .ended:
                hold.end()
                hold.released()
            case .cancelled, .failed:
                hold.cancel()
                hold.released()
            default:
                break
            }
        }

        /// Draws the sign at each frame, until it is the ＋ again.
        func sign() {
            guard link == nil else { return }
            let link = CADisplayLink(target: self, selector: #selector(drawSign))
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
            link.add(to: .main, forMode: .common)
            self.link = link
            // With each change to the page, such as a word going up on the wall, the system gives the button its ＋ again,
            // which was seen for as long as that change held up the next frame: 0.1 s, in the middle of the ✓.
            watch = picture?.observe(\.image) { [weak self] picture, _ in
                MainActor.assumeIsolated {
                    guard let self, let shown = self.shown, !self.isSetting,
                          picture.image?.imageAsset == self.plus?.imageAsset else { return }
                    self.set(shown)
                }
            }
        }

        @objc private func drawSign() {
            let sign = hold.sign
            sign.move(to: .now, calm: UIAccessibility.isReduceMotionEnabled)
            guard hold.stage == .away, sign.isStill else {
                let picture = picture(of: sign)
                shown = picture
                set(picture)
                return
            }
            link?.invalidate()
            link = nil
            watch = nil
            shown = nil
            set(plus)
            hold.signed()
        }

        private func set(_ picture: UIImage?) {
            isSetting = true
            button?.setImage(picture, for: .normal)
            isSetting = false
        }

        /// The sign as the button draws its ＋: as large, in the same place, in the colour it is given.
        private func picture(of sign: AddWordSign) -> UIImage {
            let format = UIGraphicsImageRendererFormat()
            format.scale = traitCollection.displayScale
            return UIGraphicsImageRenderer(size: size, format: format).image { renderer in
                let drawing = sign.drawing(thin: Self.thin)
                let arm = size.width * Self.arm
                // As one, for where the ＋'s strokes cross not to show as it fades.
                renderer.cgContext.setAlpha(sign.shareInButton)
                renderer.cgContext.beginTransparencyLayer(auxiliaryInfo: nil)
                for stroke in drawing.strokes {
                    let line = UIBezierPath(cgPath: AddWordSign.line(stroke, arm: arm, middle: CGPoint(x: size.width / 2,
                                                                                                    y: size.height / 2)).cgPath)
                    line.lineWidth = drawing.width * arm
                    line.lineCapStyle = .round
                    UIColor.black.withAlphaComponent(stroke.light).setStroke()
                    line.stroke()
                }
                renderer.cgContext.endTransparencyLayer()
            }
            .withRenderingMode(.alwaysTemplate)
        }
    }
}
