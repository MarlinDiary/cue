import Metal
import QuartzCore
import SwiftUI
import simd

/// The day's goal reached: confetti as Messages throws it (user, 2026-11-01: "如果这个就是一天的这个任务完成了…能不能有
/// 彩带的效果呀？…这个效果得是非常高级的哦，就是不要显得廉价哦"; four first tries were "都不足够的好"; then
/// "完全复刻 iMessage 的这个效果", and after a version fitted to their screen recordings, "我希望能完全一样，100%的一样";
/// asked to keep to public API, so Core Animation's emitter isn't used: user, 11-02, "自己写的引擎"). Messages' own
/// Confetti, worked out piece by piece by the same rules: its settings are those of `Confetti.ca` and
/// `CKConfettiEffectView.startAnimation` in iOS 27, and the rules those of Core Animation's emitter (each read from the
/// system and checked against it, rendered offscreen at exact frame times). Two emitters on one burst out of sight
/// above the screen: in each, rectangles and discs are born in a ball, pushed out of it by a spring-like push that dies
/// away in a second, held by the air, swayed, and pulled down by a gravity that keeps growing; the push comes from
/// just behind the burst for the layer in front, so its pieces fly toward the eye and grow, and from just in front of
/// it for the layer behind, so those shrink away. Every piece is a picture on a flat card turning about its own line,
/// seen in perspective; the layer behind has its pictures blurred, as Messages' are (user, 11-02, asked whether the
/// last differences could go: "两处差别能修掉么"). Each piece's flight is worked out before it starts
/// (`ConfettiFlight`), off the main thread, and then only looked up and drawn on the GPU (`ConfettiStage`).
struct Celebration: View {
    /// When it should begin: later if working out the flights takes longer.
    var start: Date
    /// Told once its last piece has gone.
    var onEnd: () -> Void

    /// Long enough for the last piece to have left any screen (Messages gives its effect six seconds).
    static let length: TimeInterval = 6

    @State private var flight: ConfettiFlight?
    @State private var began: Date?

    var body: some View {
        GeometryReader { proxy in
            if let flight, let began, flight.size == proxy.size {
                ConfettiStage(flight: flight, began: began)
            }
            Color.clear
                .task(id: proxy.size) {
                    let size = proxy.size, seed = UInt64(start.timeIntervalSinceReferenceDate * 1000)
                    guard size.width > 0, size.height > 0 else { return }
                    let worked = await Task.detached(priority: .userInitiated) {
                        _ = ConfettiPicture.sheets
                        return ConfettiFlight(size: size, seed: seed)
                    }.value
                    let wait = start.timeIntervalSinceNow
                    if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
                    flight = worked
                    began = .now
                    try? await Task.sleep(for: .seconds(Self.length))
                    if !Task.isCancelled { onEnd() }
                }
        }
        .ignoresSafeArea()
        .sensoryFeedback(.success, trigger: began) { _, new in new != nil }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Every piece's flight, worked out once for a screen. Lengths are in the emitter's own units, as Messages sets it up:
/// twice the screen's points, y upward from the bottom, z toward the eye; time in seconds from the burst.
nonisolated struct ConfettiFlight: Sendable {
    let size: CGSize
    let back: Layer
    let front: Layer
    /// The perspective of the layer holding both, and its middle in points.
    let m34: Double
    let middle: SIMD2<Double>

    /// The emitter is worked out 60 times a second, as Core Animation does (`updateInterval`).
    static let rate = 60.0

    init(size: CGSize, seed: UInt64) {
        self.size = size
        var random = SplitMix(seed: seed)
        let w = Double(size.width), h = Double(size.height)
        // CKConfettiEffectView's numbers for this screen.
        let wide = (2 * w - 750) / 1298, tall = (2 * h - 1334) / 714
        let scene = Scene(
            width: 2 * w, height: 2 * h,
            burst: SIMD3(w, 2 * h + 200 + 400 * (2 * w - 750) / 1500, 0),
            push: 400 + 400 * wide, pushFor: 3 * (0.4 + 0.2 * wide),
            gravity: (-(2400 + 1200 * tall), -(4000 + 1800 * tall)),
            rectangles: 1300 + 200 * (4 * w * h - 1_000_500) / 6_117_724)
        m34 = -9.7e-5 - 3e-6 * wide
        middle = SIMD2(w / 2, h / 2)
        back = Layer(scene: scene, inFront: false, random: &random)
        front = Layer(scene: scene, inFront: true, random: &random)
    }

    /// One screen's numbers.
    struct Scene {
        let width: Double, height: Double
        let burst: SIMD3<Double>
        let push: Double, pushFor: Double
        let gravity: (atThree: Double, atSix: Double)
        let rectangles: Double

        /// The push's stiffness at `t`: from its full strength to nothing, easing out; afterwards the package's 10.
        func stiffness(at t: Double) -> Double {
            t >= 3 ? 10 : ConfettiFlight.keyframes(t / 3, times: [0, pushFor / 3], values: [push, 0])
        }

        /// The air's hold: none for a quarter of a second, then 2 by 0.36 seconds.
        func drag(at t: Double) -> Double {
            t >= 6 ? 0 : ConfettiFlight.keyframes(t / 6, times: [0.04, 0.06, 1], values: [0, 2, 2])
        }

        /// Gravity (upward is positive): none for 0.3 seconds, then growing all along.
        func gravity(at t: Double) -> Double {
            guard t < 6 else { return 0 }
            return ConfettiFlight.keyframes(t / 6, times: [0.05, 0.5, 1], values: [0, gravity.atThree, gravity.atSix])
        }
    }

    /// A keyframe animation's value with Core Animation's ease-out on every stretch.
    static func keyframes(_ x: Double, times: [Double], values: [Double]) -> Double {
        guard let last = times.indices.last, x > times[0] else { return values[0] }
        guard x < times[last] else { return values[last] }
        let i = times.lastIndex { $0 <= x } ?? 0
        let progress = easeOut((x - times[i]) / (times[i + 1] - times[i]))
        return values[i] + (values[i + 1] - values[i]) * progress
    }

    /// `kCAMediaTimingFunctionEaseOut`, the cubic Bézier through (0, 0), (0, 0), (0.58, 1), (1, 1).
    static func easeOut(_ x: Double) -> Double {
        var low = 0.0, high = 1.0
        for _ in 0..<30 {
            let s = (low + high) / 2
            if 1.74 * s * s - 0.74 * s * s * s < x { low = s } else { high = s }
        }
        let s = (low + high) / 2
        return 3 * s * s - 2 * s * s * s
    }

    /// Core Animation's wave behaviour: a smooth swing from -1 to 1 and back, `cycles` into it.
    static func wave(_ cycles: Double) -> Double {
        let f = cycles - cycles.rounded(.down), t = min(f, 1 - f)
        return 24 * t * t - 32 * t * t * t - 1
    }

    /// One emitter: its pieces, where each one is at every 60th of a second, and how it looks.
    struct Layer: Sendable {
        let count: Int
        /// Pieces before this one are rectangles, the rest discs (Messages' `cell2` and `cell1`, drawn in that order).
        let cards: Int
        let pictures: (card: ConfettiPicture, disc: ConfettiPicture)
        let born: [Float]
        /// Every piece's place in the holding layer's space (points; z toward the eye) at each 60th of a second,
        /// a moment's pieces together; NaN before it is born and once it has gone.
        let places: [SIMD3<Float>]
        /// The line each piece turns about (in the emitter's space), how far round it is at birth, and how fast.
        let axis: [SIMD3<Float>]
        let turn: [Float]
        let spin: [Float]
        /// Which of its sheet's nine pictures each piece shows.
        let picture: [UInt8]

        /// The two kinds of piece each emitter throws.
        private struct Kind {
            let picture: ConfettiPicture
            let spinRange: Double, tilt: Double
            let waves: [(force: SIMD3<Double>, frequency: Double)]
        }

        init(scene: Scene, inFront: Bool, random: inout SplitMix) {
            // Messages' Confetti.ca: layer 3 is drawn over the conversation, layer 0 under it.
            let kinds: [Kind] = inFront ? [
                Kind(picture: .card, spinRange: 6.283185, tilt: 2.174949,
                     waves: [(SIMD3(-200, 0, 0), 0.8), (SIMD3(0, 500, 0), 3.7)]),
                Kind(picture: .disc, spinRange: 8.726646, tilt: .pi / 2,
                     waves: [(SIMD3(-130, 0, 0), 1.3), (SIMD3(0, -320, 0), 1.9)]),
            ] : [
                Kind(picture: .softCard, spinRange: 6.283185, tilt: 2.174949,
                     waves: [(SIMD3(300, 0, 0), 2.1), (SIMD3(0, 700, 0), 3.6)]),
                Kind(picture: .softDisc, spinRange: 8.726646, tilt: .pi / 2,
                     waves: [(SIMD3(100, 0, 0), 0.882), (SIMD3(0, 350, 0), 2.2)]),
            ]
            pictures = (kinds[0].picture, kinds[1].picture)
            // Births as Core Animation spaces them: each 60th of a second, at the rate it has then (rectangles from
            // `scene.rectangles` a second and discs from 1100, falling evenly to none over the first second), on
            // from the last birth; the one due at the very start is dropped.
            var births = [(time: Double, kind: Int)]()
            for (k, perSecond) in [scene.rectangles, 1100].enumerated() {
                var next = 0.0
                for frame in 1...Int(ConfettiFlight.rate) {
                    let now = Double(frame) / ConfettiFlight.rate, rate = perSecond * (1 - now)
                    guard rate > 0 else { break }
                    while next < now {
                        if next > 0 { births.append((next, k)) }
                        next += 1 / rate
                    }
                }
            }
            count = births.count
            cards = births.filter { $0.kind == 0 }.count
            var born = [Float](), axis = [SIMD3<Float>](), turn = [Float](), spin = [Float]()
            var picture = [UInt8](), inverseMass = [Double](), kindOf = [Int]()
            var place = [SIMD3<Double>](), velocity = [SIMD3<Double>](), age = [Double]()
            for birth in births {
                let kind = kinds[birth.kind]
                born.append(Float(birth.time))
                kindOf.append(birth.kind)
                // Anywhere in a ball of 40 around the burst; at rest.
                place.append(scene.burst + random.direction() * (40 * cbrt(random.unit())))
                velocity.append(.zero)
                age.append(0)
                inverseMass.append(1 / (1 + 0.7 * (random.unit() - 0.5)))
                // Turning about a line across the screen, tilted any way by up to half the package's range.
                let tilt = acos(1 - (1 - cos(kind.tilt / 2)) * random.unit()), around = 2 * .pi * random.unit()
                axis.append(SIMD3<Float>(SIMD3(-cos(tilt), sin(tilt) * cos(around), sin(tilt) * sin(around))))
                turn.append(Float(2.036799 + 18.849556 * (random.unit() - 0.5)))
                spin.append(Float(12.217305 + kind.spinRange * (random.unit() - 0.5)))
                picture.append(UInt8(min(Int(random.unit() * 9), 8)))
            }
            // Each kind's two waves, side by side, for the step below.
            let waveForces = kinds.flatMap { $0.waves.map(\.force) }
            let waveFrequencies = kinds.flatMap { $0.waves.map(\.frequency) }
            // The push comes from 18 below the burst and 70 behind it (layer in front) or in front of it.
            let source = SIMD3(scene.burst.x, scene.burst.y - 18, inFront ? -70 : 70)
            let left = inFront ? 0 : -140.0, right = scene.width + (inFront ? 0 : 140)
            let frames = Int(Celebration.length * ConfettiFlight.rate) + 2
            var places = [SIMD3<Float>](repeating: SIMD3(repeating: .nan), count: frames * count)
            var gone = [Bool](repeating: false, count: count)
            let step = 1 / ConfettiFlight.rate
            for frame in 1..<frames {
                // Core Animation's step: the behaviours at the moment the step ends, each piece's age at its end,
                // the forces over its mass, and the place moved by the mean of the old and new velocity.
                let now = Double(frame) * step
                let stiffness = scene.stiffness(at: now), drag = scene.drag(at: now), gravity = scene.gravity(at: now)
                for i in 0..<count where !gone[i] && Double(born[i]) < now {
                    let dt = min(step, now - Double(born[i]))
                    age[i] += dt
                    var force = SIMD3(0, gravity, 0) - drag * velocity[i]
                    let away = place[i] - source, distance2 = simd_length_squared(away)
                    if distance2 < 290 * 290 {
                        let falloff = 1 - distance2 / (290 * 290)
                        force += stiffness * (300 / max(distance2, 1e-12).squareRoot() - 1) * falloff * away
                    }
                    let first = kindOf[i] * 2
                    force += waveForces[first] * ConfettiFlight.wave(age[i] * waveFrequencies[first])
                        + waveForces[first + 1] * ConfettiFlight.wave(age[i] * waveFrequencies[first + 1])
                    let acceleration = force * inverseMass[i]
                    place[i] += (velocity[i] + acceleration * (dt / 2)) * dt
                    velocity[i] += acceleration * dt
                    let p = place[i]
                    if p.x < left || p.x > right || p.y < -scene.height || p.y > 2 * scene.height {
                        gone[i] = true
                        continue
                    }
                    // Into the holding layer's space: half size, y downward, about the middle.
                    places[frame * count + i] = SIMD3<Float>(Float(p.x / 2), Float(scene.height / 2 - p.y / 2),
                                                             Float(p.z))
                }
            }
            self.born = born
            self.places = places
            self.axis = axis
            self.turn = turn
            self.spin = spin
            self.picture = picture
        }

        /// The layer at `time` seconds from the burst, written to `pieces`: its rectangles, then its discs; how many
        /// of each.
        func pieces(at time: Double, in flight: ConfettiFlight,
                    into pieces: UnsafeMutablePointer<ConfettiPiece>) -> (cards: Int, discs: Int) {
            let at = time * ConfettiFlight.rate
            let frame = Int(at), mix = Float(at - Double(frame))
            guard time > 0, (frame + 1) * count < places.count else { return (0, 0) }
            let m34 = Float(flight.m34), middle = SIMD2<Float>(flight.middle)
            let bounds = CGRect(origin: .zero, size: flight.size).insetBy(dx: -30, dy: -30)
            var written = 0, cardsWritten = 0
            for i in 0..<count {
                let here = places[frame * count + i], next = places[(frame + 1) * count + i]
                guard !here.x.isNaN, !next.x.isNaN else { continue }
                let p = here + (next - here) * mix
                // Its middle in perspective about the middle of the screen, kept if near enough to be seen.
                let w = 1 + m34 * p.z, centre = middle + (SIMD2(p.x, p.y) - middle) / w
                guard bounds.contains(CGPoint(x: Double(centre.x), y: Double(centre.y))) else { continue }
                // The card turned about its line (Rodrigues), its sides taken into the holding layer's space.
                let angle = turn[i] + spin[i] * (Float(time) - born[i]), c = cos(angle), s = sin(angle)
                let a = axis[i]
                func turned(_ v: SIMD3<Float>) -> SIMD3<Float> {
                    let u = v * c + simd_cross(a, v) * s + a * (simd_dot(a, v) * (1 - c))
                    return SIMD3(u.x / 2, -u.y / 2, u.z)
                }
                let look = i < cards ? pictures.card : pictures.disc, half = look.half
                let shown = Int(picture[i])
                pieces[written] = ConfettiPiece(
                    centre: (p.x, p.y, p.z), across: turned(SIMD3(half.x, 0, 0)), down: turned(SIMD3(0, half.y, 0)),
                    shade: look.shade, picture: SIMD2(Float(shown % 3), Float(shown / 3)) * 0.333)
                written += 1
                if i < cards { cardsWritten += 1 }
            }
            return (cardsWritten, written - cardsWritten)
        }
    }
}

/// One piece for the GPU (`Confetti.metal`'s `ConfettiPiece`).
nonisolated struct ConfettiPiece {
    var centre: (Float, Float, Float)
    var across: (Float, Float, Float)
    var down: (Float, Float, Float)
    var shade: Float
    var picture: SIMD2<Float>

    init(centre: (Float, Float, Float), across: SIMD3<Float>, down: SIMD3<Float>, shade: Float,
         picture: SIMD2<Float>) {
        self.centre = centre
        self.across = (across.x, across.y, across.z)
        self.down = (down.x, down.y, down.z)
        self.shade = shade
        self.picture = picture
    }
}

/// The four pictures Messages' cells show, each a sheet of three by three in nine colours: the layer in front has
/// sharp rectangles with rounded corners and discs, the layer behind the same blurred. Drawn here to match its
/// atlases (`Confetti.ca/assets`) pixel for pixel: the shapes, their sizes, corners and blurs measured from them.
nonisolated enum ConfettiPicture: Int, CaseIterable, Sendable {
    case card, disc, softCard, softDisc

    /// Each picture's size in pixels.
    var frame: (width: Int, height: Int) {
        switch self {
        case .card: (30, 20)
        case .disc, .softDisc: (14, 14)
        case .softCard: (23, 18)
        }
    }

    /// The cell's `contentsScale`: pixels per emitter unit.
    var contentsScale: Double {
        switch self {
        case .card: 0.86
        case .disc: 0.64
        case .softCard: 0.96
        case .softDisc: 0.74
        }
    }

    /// Half the card the picture is laid on, in emitter units (a cell shows 0.333 of its sheet each way).
    var half: SIMD2<Float> {
        SIMD2(Float(Double(frame.width * 3) * 0.333), Float(Double(frame.height * 3) * 0.333))
            / Float(contentsScale) / 2
    }

    /// The cell's colour, which the picture is multiplied by.
    var shade: Float { self == .card || self == .softCard ? 0.9986 : 1 }

    /// The nine colours, row by row (sRGB).
    var colors: [(Double, Double, Double)] {
        switch self {
        case .card:
            [(149, 58, 255), (255, 195, 41), (71, 192, 255), (123, 92, 255), (76, 126, 255), (71, 192, 255),
             (255, 47, 39), (255, 91, 134), (233, 122, 208)]
        case .disc:
            [(149, 58, 255), (255, 195, 41), (255, 101, 26), (123, 92, 255), (76, 126, 255), (71, 192, 255),
             (255, 47, 39), (255, 91, 134), (233, 122, 208)]
        case .softCard:
            [(148, 57, 255), (255, 195, 41), (69, 191, 255), (123, 92, 255), (74, 125, 255), (69, 191, 255),
             (255, 46, 39), (255, 90, 132), (231, 123, 208)]
        case .softDisc:
            [(149, 58, 255), (255, 195, 41), (71, 192, 255), (123, 92, 255), (76, 126, 255), (71, 192, 255),
             (255, 47, 39), (255, 91, 134), (233, 122, 208)]
        }
    }

    /// How much of each pixel of picture `index` the shape covers: the shape blurred by a Gaussian of `blur` pixels,
    /// averaged over the pixel (worked out on a grid eight times finer).
    private func coverage(of index: Int) -> [Double] {
        let (width, height) = frame, fine = 8
        let inside: (Double, Double) -> Bool, blur: Double
        switch self {
        case .card:
            // 28 by 16 with its corners rounded by a pixel (two in the last colour's picture), edges softened.
            let corner = index == 8 ? 2.0 : 1.0
            inside = { x, y in
                let dx = max(abs(x - 15) - (14 - corner), 0), dy = max(abs(y - 10) - (8 - corner), 0)
                return dx * dx + dy * dy <= corner * corner
            }
            blur = 0.35
        case .softCard:
            inside = { x, y in x >= 4 && x <= 19 && y >= 5 && y <= 13 }
            blur = 1.53
        case .disc, .softDisc:
            inside = { x, y in (x - 7) * (x - 7) + (y - 7) * (y - 7) <= 36 }
            blur = self == .disc ? 0.5 : 1.1
        }
        let columns = width * fine, rows = height * fine
        var grid = [Double](repeating: 0, count: columns * rows)
        for row in 0..<rows {
            for column in 0..<columns where inside((Double(column) + 0.5) / Double(fine),
                                                   (Double(row) + 0.5) / Double(fine)) {
                grid[row * columns + column] = 1
            }
        }
        // The blur, along rows then columns; nothing outside the picture.
        let sigma = blur * Double(fine), reach = Int((4 * sigma).rounded(.up))
        var kernel = (-reach...reach).map { exp(-0.5 * Double($0 * $0) / (sigma * sigma)) }
        let total = kernel.reduce(0, +)
        kernel = kernel.map { $0 / total }
        func blurred(_ source: [Double], step: Int, length: Int, lines: Int, across: Int) -> [Double] {
            var out = [Double](repeating: 0, count: source.count)
            for line in 0..<lines {
                for i in 0..<length {
                    var sum = 0.0
                    for k in -reach...reach where i + k >= 0 && i + k < length {
                        sum += kernel[k + reach] * source[line * across + (i + k) * step]
                    }
                    out[line * across + i * step] = sum
                }
            }
            return out
        }
        grid = blurred(grid, step: 1, length: columns, lines: rows, across: columns)
        grid = blurred(grid, step: columns, length: rows, lines: columns, across: 1)
        var pixels = [Double](repeating: 0, count: width * height)
        for row in 0..<rows {
            for column in 0..<columns {
                pixels[(row / fine) * width + column / fine] += grid[row * columns + column]
            }
        }
        return pixels.map { $0 / Double(fine * fine) }
    }

    /// The sheet's pixels, premultiplied RGBA.
    var sheet: (width: Int, height: Int, pixels: [UInt8]) {
        let (width, height) = frame, across = width * 3
        var pixels = [UInt8](repeating: 0, count: across * height * 3 * 4)
        let shared = coverage(of: 0)
        for (index, color) in colors.enumerated() {
            let cover = self == .card && index == 8 ? coverage(of: 8) : shared
            for y in 0..<height {
                for x in 0..<width {
                    let alpha = cover[y * width + x]
                    let at = (((index / 3) * height + y) * across + (index % 3) * width + x) * 4
                    pixels[at] = UInt8((color.0 * alpha).rounded())
                    pixels[at + 1] = UInt8((color.1 * alpha).rounded())
                    pixels[at + 2] = UInt8((color.2 * alpha).rounded())
                    pixels[at + 3] = UInt8((255 * alpha).rounded())
                }
            }
        }
        return (across, height * 3, pixels)
    }

    /// All four sheets, worked out once.
    static let sheets: [(width: Int, height: Int, pixels: [UInt8])] = allCases.map(\.sheet)
}

#if os(iOS)
/// A flight drawn as it goes, 60 times a second as Messages runs its effect.
struct ConfettiStage: UIViewRepresentable {
    let flight: ConfettiFlight
    let began: Date

    func makeUIView(context: Context) -> ConfettiStageView { ConfettiStageView(flight: flight, began: began) }

    func updateUIView(_ view: ConfettiStageView, context: Context) {
        view.flight = flight
        view.began = began
    }
}

/// Draws the pieces on the GPU each frame: the layer behind, then the one in front, each its rectangles then its
/// discs, every piece its picture on a card in perspective, read between pixels and laid over what is there.
final class ConfettiStageView: UIView {
    var flight: ConfettiFlight
    var began: Date

    override class var layerClass: AnyClass { CAMetalLayer.self }
    private var metal: CAMetalLayer { layer as! CAMetalLayer }
    private let tools = ConfettiTools.shared
    private var link: CADisplayLink?
    private var buffers = [MTLBuffer]()
    private var nextBuffer = 0
    private let inFlight = DispatchSemaphore(value: 3)

    init(flight: ConfettiFlight, began: Date) {
        self.flight = flight
        self.began = began
        super.init(frame: .zero)
        isOpaque = false
        backgroundColor = .clear
        isUserInteractionEnabled = false
        metal.device = tools?.device
        metal.pixelFormat = .bgra8Unorm
        metal.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        metal.isOpaque = false
        metal.framebufferOnly = true
    }

    required init?(coder: NSCoder) { fatalError() }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        link?.invalidate()
        link = nil
        guard let window else { return }
        contentScaleFactor = window.traitCollection.displayScale
        let link = CADisplayLink(target: self, selector: #selector(advance(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 60, preferred: 60)
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        metal.drawableSize = CGSize(width: bounds.width * contentScaleFactor, height: bounds.height * contentScaleFactor)
    }

    @objc private func advance(_ link: CADisplayLink) {
        guard let tools, bounds.width > 0, inFlight.wait(timeout: .now()) == .success else { return }
        // The moment this frame is seen, from the burst; nothing more to draw once every piece has gone.
        let time = Date.now.addingTimeInterval(link.targetTimestamp - CACurrentMediaTime()).timeIntervalSince(began)
        if time > Celebration.length + 1 / ConfettiFlight.rate { link.isPaused = true }
        let most = flight.back.count + flight.front.count, length = max(most, 1) * MemoryLayout<ConfettiPiece>.stride
        if buffers.count < 3 || buffers[nextBuffer].length < length {
            guard let buffer = tools.device.makeBuffer(length: length, options: .storageModeShared) else {
                inFlight.signal()
                return
            }
            if buffers.count < 3 { buffers.append(buffer) } else { buffers[nextBuffer] = buffer }
        }
        let buffer = buffers[nextBuffer]
        nextBuffer = (nextBuffer + 1) % 3
        let pieces = buffer.contents().bindMemory(to: ConfettiPiece.self, capacity: most)
        let back = flight.back.pieces(at: time, in: flight, into: pieces)
        let backCount = back.cards + back.discs
        let front = flight.front.pieces(at: time, in: flight, into: pieces + backCount)
        guard let drawable = metal.nextDrawable(), let commands = tools.queue.makeCommandBuffer() else {
            inFlight.signal()
            return
        }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .store
        if let encoder = commands.makeRenderCommandEncoder(descriptor: pass) {
            encoder.setRenderPipelineState(tools.pipeline)
            var screen = ConfettiScreen(size: SIMD2(Float(bounds.width), Float(bounds.height)),
                                        middle: SIMD2<Float>(flight.middle), m34: Float(flight.m34))
            encoder.setVertexBytes(&screen, length: MemoryLayout<ConfettiScreen>.stride, index: 1)
            let runs = [(flight.back.pictures.card, 0, back.cards), (flight.back.pictures.disc, back.cards, back.discs),
                        (flight.front.pictures.card, backCount, front.cards),
                        (flight.front.pictures.disc, backCount + front.cards, front.discs)]
            for (picture, first, count) in runs where count > 0 {
                encoder.setVertexBuffer(buffer, offset: first * MemoryLayout<ConfettiPiece>.stride, index: 0)
                encoder.setFragmentTexture(tools.sheets[picture.rawValue], index: 0)
                encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: count)
            }
            encoder.endEncoding()
        }
        commands.present(drawable)
        commands.addCompletedHandler(Self.release(inFlight))
        commands.commit()
    }

    /// Frees a buffer once the GPU is done with it (called on the GPU's thread).
    private nonisolated static func release(_ inFlight: DispatchSemaphore) -> MTLCommandBufferHandler {
        { _ in inFlight.signal() }
    }
}

#elseif os(macOS)
/// A flight drawn as it goes, 60 times a second as Messages runs its effect: on the Mac, in a view backed by a Metal
/// layer, its frames from the view's own display link.
struct ConfettiStage: NSViewRepresentable {
    let flight: ConfettiFlight
    let began: Date

    func makeNSView(context: Context) -> ConfettiStageView { ConfettiStageView(flight: flight, began: began) }

    func updateNSView(_ view: ConfettiStageView, context: Context) {
        view.flight = flight
        view.began = began
    }
}

/// Draws the pieces on the GPU each frame, as the phone's does.
final class ConfettiStageView: NSView {
    var flight: ConfettiFlight
    var began: Date

    private let metal = CAMetalLayer()
    private let tools = ConfettiTools.shared
    private var link: CADisplayLink?
    private var buffers = [MTLBuffer]()
    private var nextBuffer = 0
    private let inFlight = DispatchSemaphore(value: 3)

    init(flight: ConfettiFlight, began: Date) {
        self.flight = flight
        self.began = began
        super.init(frame: .zero)
        metal.device = tools?.device
        metal.pixelFormat = .bgra8Unorm
        metal.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        metal.isOpaque = false
        metal.framebufferOnly = true
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError() }

    override func makeBackingLayer() -> CALayer { metal }

    override var isFlipped: Bool { true }

    /// Clicks go through to what is under the confetti.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        link?.invalidate()
        link = nil
        guard window != nil else { return }
        let link = displayLink(target: self, selector: #selector(advance(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 60, preferred: 60)
        link.add(to: .main, forMode: .common)
        self.link = link
        fitDrawable()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        fitDrawable()
    }

    override func layout() {
        super.layout()
        fitDrawable()
    }

    private func fitDrawable() {
        let scale = window?.backingScaleFactor ?? 2
        metal.contentsScale = scale
        metal.drawableSize = CGSize(width: bounds.width * scale, height: bounds.height * scale)
    }

    @objc private func advance(_ link: CADisplayLink) {
        guard let tools, bounds.width > 0, inFlight.wait(timeout: .now()) == .success else { return }
        // The moment this frame is seen, from the burst; nothing more to draw once every piece has gone.
        let time = Date.now.addingTimeInterval(link.targetTimestamp - CACurrentMediaTime()).timeIntervalSince(began)
        if time > Celebration.length + 1 / ConfettiFlight.rate { link.isPaused = true }
        let most = flight.back.count + flight.front.count, length = max(most, 1) * MemoryLayout<ConfettiPiece>.stride
        if buffers.count < 3 || buffers[nextBuffer].length < length {
            guard let buffer = tools.device.makeBuffer(length: length, options: .storageModeShared) else {
                inFlight.signal()
                return
            }
            if buffers.count < 3 { buffers.append(buffer) } else { buffers[nextBuffer] = buffer }
        }
        let buffer = buffers[nextBuffer]
        nextBuffer = (nextBuffer + 1) % 3
        let pieces = buffer.contents().bindMemory(to: ConfettiPiece.self, capacity: most)
        let back = flight.back.pieces(at: time, in: flight, into: pieces)
        let backCount = back.cards + back.discs
        let front = flight.front.pieces(at: time, in: flight, into: pieces + backCount)
        guard let drawable = metal.nextDrawable(), let commands = tools.queue.makeCommandBuffer() else {
            inFlight.signal()
            return
        }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .store
        if let encoder = commands.makeRenderCommandEncoder(descriptor: pass) {
            encoder.setRenderPipelineState(tools.pipeline)
            var screen = ConfettiScreen(size: SIMD2(Float(bounds.width), Float(bounds.height)),
                                        middle: SIMD2<Float>(flight.middle), m34: Float(flight.m34))
            encoder.setVertexBytes(&screen, length: MemoryLayout<ConfettiScreen>.stride, index: 1)
            let runs = [(flight.back.pictures.card, 0, back.cards), (flight.back.pictures.disc, back.cards, back.discs),
                        (flight.front.pictures.card, backCount, front.cards),
                        (flight.front.pictures.disc, backCount + front.cards, front.discs)]
            for (picture, first, count) in runs where count > 0 {
                encoder.setVertexBuffer(buffer, offset: first * MemoryLayout<ConfettiPiece>.stride, index: 0)
                encoder.setFragmentTexture(tools.sheets[picture.rawValue], index: 0)
                encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: count)
            }
            encoder.endEncoding()
        }
        commands.present(drawable)
        commands.addCompletedHandler(Self.release(inFlight))
        commands.commit()
    }

    /// Frees a buffer once the GPU is done with it (called on the GPU's thread).
    private nonisolated static func release(_ inFlight: DispatchSemaphore) -> MTLCommandBufferHandler {
        { _ in inFlight.signal() }
    }
}
#endif

/// `Confetti.metal`'s `ConfettiScreen`.
private struct ConfettiScreen {
    var size: SIMD2<Float>
    var middle: SIMD2<Float>
    var m34: Float
}

/// The GPU's side, made once: the device, the drawing steps and the four pictures' sheets.
final class ConfettiTools {
    static let shared = ConfettiTools()

    let device: MTLDevice
    let queue: MTLCommandQueue
    let pipeline: MTLRenderPipelineState
    let sheets: [MTLTexture]

    private init?() {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(),
              let library = device.makeDefaultLibrary() else { return nil }
        let steps = MTLRenderPipelineDescriptor()
        steps.vertexFunction = library.makeFunction(name: "confettiVertex")
        steps.fragmentFunction = library.makeFunction(name: "confettiFragment")
        let color = steps.colorAttachments[0]!
        color.pixelFormat = .bgra8Unorm
        // Premultiplied pictures laid over what is there.
        color.isBlendingEnabled = true
        color.sourceRGBBlendFactor = .one
        color.sourceAlphaBlendFactor = .one
        color.destinationRGBBlendFactor = .oneMinusSourceAlpha
        color.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        guard let pipeline = try? device.makeRenderPipelineState(descriptor: steps) else { return nil }
        var sheets = [MTLTexture]()
        for sheet in ConfettiPicture.sheets {
            let description = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .rgba8Unorm, width: sheet.width, height: sheet.height, mipmapped: false)
            description.usage = .shaderRead
            guard let texture = device.makeTexture(descriptor: description) else { return nil }
            sheet.pixels.withUnsafeBytes {
                texture.replace(region: MTLRegionMake2D(0, 0, sheet.width, sheet.height), mipmapLevel: 0,
                                withBytes: $0.baseAddress!, bytesPerRow: sheet.width * 4)
            }
            sheets.append(texture)
        }
        self.device = device
        self.queue = queue
        self.pipeline = pipeline
        self.sheets = sheets
    }
}

/// Random numbers that come out the same from the same seed (SplitMix64).
nonisolated struct SplitMix: Sendable {
    var seed: UInt64

    mutating func next() -> UInt64 {
        seed &+= 0x9E37_79B9_7F4A_7C15
        var z = seed
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    /// 0 up to 1.
    mutating func unit() -> Double { Double(next() >> 11) / Double(1 << 53) }

    mutating func `in`(_ range: ClosedRange<Double>) -> Double {
        range.lowerBound + (range.upperBound - range.lowerBound) * unit()
    }

    /// From a standard normal distribution (Box–Muller).
    mutating func normal() -> Double {
        (-2 * log(max(unit(), 1e-12))).squareRoot() * cos(2 * .pi * unit())
    }

    /// A direction in space, every one as likely.
    mutating func direction() -> SIMD3<Double> {
        simd_normalize(SIMD3(normal(), normal(), normal()))
    }
}
