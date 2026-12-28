import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

extension UIWindow {
    /// The window the app is showing in. Never `UIScreen.main`: iPhone Duo has two screens, and the main one may be the
    /// other (Apple: ambiguous on a device with two displays).
    static var shown: UIWindow? {
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
    }

    /// How far in from its sides there is room for more than bars. They can differ: on iPhone Duo's cover screen the status
    /// bar runs down the trailing side, and the system's column of buttons with it. In the left half of its Split View
    /// that column runs down the leading side, with no status bar, and is no part of the window's own safe area, only of
    /// a page's in it (found 2026-12-27).
    var sides: UIEdgeInsets {
        var sides = UIEdgeInsets(top: 0, left: safeAreaInsets.left, bottom: 0, right: safeAreaInsets.right)
        guard #available(iOS 27.1, *), traitCollection.verticalBarEdge == .leading else { return sides }
        if effectiveUserInterfaceLayoutDirection == .leftToRight {
            sides.left = max(sides.left, WallMetrics.column)
        } else {
            sides.right = max(sides.right, WallMetrics.column)
        }
        return sides
    }

    /// The window's width between them.
    var safeWidth: CGFloat { bounds.inset(by: sides).width }

    /// How far up from the window's bottom the keyboard reaches, from a keyboard notification.
    func keyboardHeight(_ note: Notification) -> CGFloat {
        guard let frame = note.keyboardFrame else { return 0 }
        return max(bounds.maxY - convert(frame, from: screen.coordinateSpace).minY, 0)
    }
}

extension Notification {
    /// Where the keyboard a keyboard notification tells of ends up, in the screen's coordinates; none if there is no
    /// keyboard in it. As iPhone Duo unfolds over Ask AI, the system tells of one coming, of no height and at the top of
    /// the screen, and of its going 0.2 s later: taken for a keyboard, it reached from the top of the screen to the
    /// foot, so the bar went up there and back, and the conversation, given room for it, was left short of its end
    /// (measured in the simulator, 2026-12-22).
    var keyboardFrame: CGRect? {
        guard let frame = userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect, !frame.isEmpty else { return nil }
        return frame
    }
}

/// A bar that rides the keyboard exactly: UIKit places it on its keyboard layout guide, which moves in the keyboard's
/// own animation, drawn by the render server frame for frame with the keys, and under a finger dragging the keyboard
/// down. Nothing SwiftUI does for the keyboard matched it (measured in the simulator, 2026-10-08): its own keyboard
/// avoidance moves the safe area on a curve of its own (a bar on it ran 14 pt ahead of the keys), a spring of our own
/// fell 20 pt behind, and following the keyboard from the main thread set off two frames late, the main thread being
/// busiest just as a keyboard comes.
///
/// The bar's bottom stands `raisedGap` above the keys, or `restingGap` above the bottom of the safe area (negative:
/// below it, into the home indicator's room, as the system's own field stands), whichever is higher: so it rests while
/// the keyboard is away, and rides the keys once they come up past its resting place. Where it stands is the guide's
/// alone, laid out for the keyboard's end inside the keyboard's animation, so it goes from the one place to the other
/// with the keys. (Switched from the one gap to the other as the keyboard's notifications came, the bar jumped by the
/// difference, 14.5 pt, as the keyboard set off: UIKit lays the guide out in the keyboard's animation before it tells of
/// the keyboard, and the switch was laid out after it, out of the animation; measured in the simulator, 2026-10-09.)
///
/// `onTouch` is told as a finger comes down on the bar, before anything the touch does: before a keyboard it calls up
/// takes the main thread (~150 ms on the phone), so what scrolls behind can be stopped first rather than stopped dead
/// by it and thrown on after.
///
/// `fillsAbove` centres the content between `top` points below the top of the screen and where the bar's bottom would
/// stand instead, for what stands centred over the bar and the keyboard (an empty conversation's placeholder); it lets
/// every touch through. The content keeps its own size and only moves, in the keyboard's animation: stretched over the
/// space, it was laid out again by SwiftUI for the keyboard's end at once, and jumped there ahead of the keyboard.
struct KeyboardRidingBar<Content: View>: UIViewRepresentable {
    var restingGap: CGFloat
    var raisedGap: CGFloat
    var fillsAbove = false
    /// The side on which the bar reaches past the safe area into the column down the side of the screen (iPhone Duo), if it
    /// does, for a button of its own to stand there.
    var reaches: HorizontalEdge?
    /// The widest the bar runs, in the middle of a wide screen, or along its leading side (`leads`). What is beside it
    /// there takes its own touches: kept narrow by its content instead, the bar took those on the cards and the page to
    /// either side of it (found 2026-12-25).
    var widest = CGFloat.infinity
    var leads = false
    var top: CGFloat = 0
    var onTouch: () -> Void = {}
    @ViewBuilder var content: () -> Content

    func makeUIView(context: Context) -> Container {
        let container = Container(restingGap: restingGap, raisedGap: raisedGap, fillsAbove: fillsAbove)
        container.reaches = reaches
        container.widest = widest
        container.leads = leads
        container.onTouch = onTouch
        let hosting = UIHostingController(rootView: content())
        hosting.view.backgroundColor = .clear
        // The bar reaches into the home indicator's safe area on purpose, and the keyboard is its own affair: left
        // to itself, the hosted view kept its content out of both (the bar stood 6.5 pt too high at rest).
        hosting.safeAreaRegions = []
        container.mount(hosting)
        return container
    }

    /// The window's width from the first frame, as the conversation's column has: the page comes up widening from
    /// nothing (iOS 27), and offered the width it had, the container stood 44 pt wide (the scroll view's margins) until
    /// the keyboard came, so an empty conversation's bar and placeholder came up in a 44 pt column, the title broken over
    /// five lines, and spread out to the screen's width in the keyboard's animation, sliding in from the right (measured
    /// in the simulator, 2026-10-09).
    ///
    /// As wide as offered once that is more than a sliver: on iPhone Duo's inner screen the wall's bar spans the wall's
    /// side only, the word's page standing beside it.
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: Container, context: Context) -> CGSize? {
        let window = (uiView.window ?? UIWindow.shown)?.bounds.size ?? .zero
        let width = proposal.width.flatMap { $0 >= 200 ? $0 : nil } ?? window.width
        return CGSize(width: width, height: proposal.height ?? window.height)
    }

    func updateUIView(_ container: Container, context: Context) {
        container.onTouch = onTouch
        container.reaches = reaches
        container.widest = widest
        container.leads = leads
        container.top?.constant = top
        container.setGaps(resting: restingGap, raised: raisedGap)
        container.hosting?.rootView = content()
        container.fitHeight()
    }

    /// The whole screen, letting touches through everywhere but the bar.
    final class Container: UIView {
        var hosting: UIHostingController<Content>?
        var onTouch: () -> Void = {}
        var reaches: HorizontalEdge? { didSet { if reaches != oldValue { setNeedsLayout() } } }
        var widest = CGFloat.infinity { didSet { if widest != oldValue { setNeedsLayout() } } }
        var leads = false { didSet { if leads != oldValue { setNeedsLayout() } } }
        /// Where filled content begins, below the top of the screen.
        var top: NSLayoutConstraint?
        private var restingGap: CGFloat
        private var raisedGap: CGFloat
        private let fillsAbove: Bool
        /// The keyboard as its notices give it while it is up, in the screen's space: what the bar stands on when the
        /// guide has lost it (`notedBound`). On iPhone Duo, the first keyboard after the app came to the front, a moment
        /// after it had come up, the guide dropped to a point at the foot of the screen with the keyboard still there,
        /// and the bar went down behind the keys: Add a Word showed the keyboard and no field, the first time only (on
        /// the phone, 2026-10-31: "只有第一次的时候会消失"; the simulator never does).
        private var noted: CGRect?
        /// The bar's bottom on the noted keyboard's top, held only while the guide has lost the keyboard.
        private var notedBound: NSLayoutConstraint?
        /// Whether the guide has been helped to find the keyboard since it lost it, and was then found without one
        /// (`findKeyboard`).
        private var lookedForKeyboard = false
        private var foundNone = false
        private var observers: [NSObjectProtocol] = []

        init(restingGap: CGFloat, raisedGap: CGFloat, fillsAbove: Bool) {
            self.restingGap = restingGap
            self.raisedGap = raisedGap
            self.fillsAbove = fillsAbove
            super.init(frame: .zero)
            backgroundColor = .clear
            let touch = TouchDown()
            touch.action = { [weak self] in self?.onTouch() }
            addGestureRecognizer(touch)
            let center = NotificationCenter.default
            observers = [
                center.addObserver(forName: UIResponder.keyboardWillShowNotification, object: nil, queue: .main) { [weak self] note in
                    MainActor.assumeIsolated {
                        self?.noted = note.keyboardFrame
                        self?.lookedForKeyboard = false
                        self?.foundNone = false
                        self?.goWithKeyboard()
                    }
                },
                center.addObserver(forName: UIResponder.keyboardWillHideNotification, object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated {
                        self?.noted = nil
                        self?.goWithKeyboard()
                    }
                },
            ]
        }

        deinit {
            observers.forEach(NotificationCenter.default.removeObserver)
        }

        required init?(coder: NSCoder) { fatalError() }

        /// The hosted view's height: what the content takes at the screen's width. Sized by its intrinsic size, the
        /// content was measured as if the screen were endlessly wide, and a field of several lines stayed one line tall.
        private var height: NSLayoutConstraint?
        /// The bar's sides, across the window's safe area (`placeAcrossSafeArea`).
        private var leading: NSLayoutConstraint?
        private var trailing: NSLayoutConstraint?
        /// The bar's bounds over the keys and over the foot of the safe area.
        private var raisedBound: NSLayoutConstraint?
        private var restingBound: NSLayoutConstraint?

        /// The gaps as they are now: on iPhone Duo they change as it folds and unfolds, the tabs running along the foot
        /// on one screen and down the side on the other. Kept as they were made, the bar rested 16 pt high over the
        /// cover screen's foot after the inner screen, its gap over the tab bar kept (simulator, 2026-12-16).
        func setGaps(resting: CGFloat, raised: CGFloat) {
            guard resting != restingGap || raised != raisedGap else { return }
            restingGap = resting
            raisedGap = raised
            restingBound?.constant = -resting
            raisedBound?.constant = gone - raised
            setNeedsLayout()
        }

        /// How far down the screen the page this is on has gone, closing with the keyboard up. The bar goes with it, as the
        /// keys do: left to the guide, which stays where the keyboard was on the screen, it went up out of the page as
        /// that set off, and an empty conversation's placeholder jumped to the top and came down again (found 2026-12-25).
        private var gone: CGFloat = 0

        private func goWithPage() {
            let closing = sequence(first: self as UIResponder, next: \.next)
                .contains { ($0 as? UIViewController)?.isBeingDismissed == true }
            let gone = closing ? max(convert(CGPoint.zero, to: nil).y, 0) : 0
            guard gone != self.gone else { return }
            self.gone = gone
            raisedBound?.constant = gone - raisedGap
        }

        func mount(_ hosting: UIHostingController<Content>) {
            self.hosting = hosting
            let view = hosting.view!
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
            // Its height from the first: at no height, the field in it couldn't take the keyboard as the page opened.
            let fitting = hosting.sizeThatFits(in: CGSize(width: UIWindow.shown?.safeWidth ?? 0,
                                                          height: .greatestFiniteMagnitude)).height
            let height = view.heightAnchor.constraint(equalToConstant: fitting)
            height.isActive = true
            self.height = height
            let leading = view.leadingAnchor.constraint(equalTo: leadingAnchor)
            let trailing = view.trailingAnchor.constraint(equalTo: trailingAnchor)
            NSLayoutConstraint.activate([leading, trailing])
            self.leading = leading
            self.trailing = trailing
            // The bottom of what is placed: the bar's own, or that of the space its content is centred in.
            let edge: NSLayoutYAxisAnchor
            if fillsAbove {
                let space = UILayoutGuide()
                addLayoutGuide(space)
                let top = space.topAnchor.constraint(equalTo: topAnchor)
                NSLayoutConstraint.activate([top, view.centerYAnchor.constraint(equalTo: space.centerYAnchor)])
                self.top = top
                edge = space.bottomAnchor
            } else {
                edge = view.bottomAnchor
            }
            // The keys' top, or the screen's bottom with the keyboard away, not the safe area's: the resting place is
            // the second bound below.
            keyboardLayoutGuide.usesBottomSafeArea = false
            // As low as both bounds let it be.
            let low = edge.constraint(equalTo: bottomAnchor)
            low.priority = .defaultLow
            let raised = edge.constraint(lessThanOrEqualTo: keyboardLayoutGuide.topAnchor, constant: -raisedGap)
            let resting = edge.constraint(lessThanOrEqualTo: safeAreaLayoutGuide.bottomAnchor, constant: -restingGap)
            NSLayoutConstraint.activate([raised, resting, low])
            raisedBound = raised
            restingBound = resting
            notedBound = edge.constraint(lessThanOrEqualTo: bottomAnchor)
        }

        /// Has UIKit find the keyboard again for the guide that has lost it: a view new to the window with a guide of its
        /// own has every guide there worked out afresh. As iPhone Duo is opened, closed or turned over a keyboard, the
        /// guide falls to nothing for as long as that keyboard stays up, and the bar, only held where the keyboard was
        /// noted (`holdOnNotedKeyboard`), stood still under a finger dragging the keyboard down, and dropped behind the
        /// keys in one frame as they went (found 2026-12-25). Once each time it is lost.
        private func findKeyboard() {
            guard keyboardLayoutGuide.layoutFrame.width == 0 else {
                lookedForKeyboard = false
                return
            }
            guard noted != nil, !lookedForKeyboard else { return }
            lookedForKeyboard = true
            let view = UIView(frame: bounds)
            insertSubview(view, at: 0)
            view.keyboardLayoutGuide.usesBottomSafeArea = false
            super.layoutSubviews()
            view.removeFromSuperview()
            foundNone = keyboardLayoutGuide.layoutFrame.height == 0
        }

        /// Laid out again as a keyboard sets off: at once if the guide is lost, inside the keyboard's own animation, in
        /// which its notices come. Ask AI's guide was lost before its first keyboard, as its tab was opened: UIKit then
        /// moves nothing with the keys, and laid out only after the notice, the field stood over the keyboard's place in
        /// one frame, the keys still to come (found 2026-12-25).
        private func goWithKeyboard() {
            setNeedsLayout()
            guard window != nil else { return }
            if keyboardLayoutGuide.layoutFrame.width == 0 || notedBound?.isActive == true { layoutIfNeeded() }
        }

        /// The bar held on the noted keyboard while the guide, with the keyboard up, has fallen to nothing (`noted`), or
        /// has been found again at the foot of the screen without it. Otherwise the guide alone, which follows the
        /// keyboard frame by frame as a finger drags it down. Whether anything changed, for laying out again with it.
        private func holdOnNotedKeyboard() -> Bool {
            guard let notedBound else { return false }
            let guide = keyboardLayoutGuide.layoutFrame
            if let noted, let window, guide.width == 0 || foundNone && guide.height == 0 {
                let top = convert(noted, from: window.screen.coordinateSpace).minY
                let constant = top - bounds.height + gone - raisedGap
                let changed = !notedBound.isActive || abs(notedBound.constant - constant) > 0.5
                notedBound.constant = constant
                notedBound.isActive = true
                return changed
            } else if notedBound.isActive {
                notedBound.isActive = false
                return true
            }
            return false
        }

        override func layoutSubviews() {
            placeAcrossSafeArea()
            fitHeight()
            goWithPage()
            super.layoutSubviews()
            findKeyboard()
            // The guide's frame as this layout left it: the bar laid out again at once if it has lost the keyboard.
            if holdOnNotedKeyboard() { super.layoutSubviews() }
        }

        /// The bar across this view as far as it lies in the window's safe area, wherever SwiftUI has put it. Sides can
        /// differ: on iPhone Duo's cover screen the status bar runs down the trailing side, and across the window's
        /// whole width the bar ran under it, set off to the leading side by as much, its Review button cut in half
        /// (iOS 27.1 simulator, 2026-10-31). No wider than it is to run (`widest`).
        private func placeAcrossSafeArea() {
            guard let window else { return }
            var insets = window.sides
            if let reaches {
                if (reaches == .leading) == (effectiveUserInterfaceLayoutDirection == .leftToRight) {
                    insets.left = 0
                } else {
                    insets.right = 0
                }
            }
            let safe = convert(window.bounds.inset(by: insets), from: window)
            var leadingInset = max(safe.minX, 0), trailingInset = min(safe.maxX - bounds.width, 0)
            let spare = max(bounds.width - leadingInset + trailingInset - widest, 0)
            leadingInset += leads ? 0 : spare / 2
            trailingInset -= leads ? spare : spare / 2
            if abs((leading?.constant ?? 0) - leadingInset) > 0.5 { leading?.constant = leadingInset }
            if abs((trailing?.constant ?? 0) - trailingInset) > 0.5 { trailing?.constant = trailingInset }
        }

        func fitHeight() {
            guard let hosting, bounds.width > 0 else { return }
            let width = bounds.width - (leading?.constant ?? 0) + (trailing?.constant ?? 0)
            let fitting = hosting.sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude)).height
            if abs((height?.constant ?? 0) - fitting) > 0.5 { height?.constant = fitting }
        }

        override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
            guard !fillsAbove, let view = hosting?.view, view.frame.contains(point) else { return nil }
            return super.hitTest(point, with: event)
        }
    }
}

/// Tells of a finger coming down, and stands aside at once: it never recognizes, so every other gesture and control
/// under the finger goes on as if it weren't there.
private final class TouchDown: UIGestureRecognizer {
    var action: () -> Void = {}

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        action()
        state = .failed
    }
}
