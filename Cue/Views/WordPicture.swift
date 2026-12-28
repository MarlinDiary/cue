import ImageIO
import SwiftUI

/// A word's picture, and in its place while it is being drawn, the description it is drawn from, typed out; when the
/// picture arrives the letters gather into its shape and it forms where they land. It fills the room its card or page
/// gives it, the same fixed room on both (the page's is the card's, scaled to the page), so nothing moves when the
/// picture arrives: the trimmed picture is centred in the room at a size set by its area, as on the card.
struct WordPicture: View {
    let word: Word
    var area: CGFloat
    var maxWidth: CGFloat
    var maxHeight: CGFloat
    /// For a new word, the arrival of its headword, meaning and idea in turn: the idea comes in only once the pieces
    /// before it have.
    var schedule: TypingSchedule?

    private var illustrator: Illustrator { .shared }
    private var lexicographer: Lexicographer { .shared }
    /// Where the text and the room are, so the letters know where the picture's edge is.
    @State private var textFrame: CGRect = .zero
    @State private var roomSize: CGSize = .zero

    /// Whether there is a picture to show, or one on its way, so a card or page keeps room for it. `hasPicture`: whether
    /// the word has one, when the caller has already looked (reading the picture reads its file).
    static func isShown(for word: Word, hasPicture: Bool? = nil) -> Bool {
        let has = hasPicture ?? (word.picture != nil)
        return has || isComing(for: word, hasPicture: has)
    }

    /// A picture is on its way while it is being drawn, while the entry that will describe it is being written, and from
    /// then until it is in: one that didn't come is drawn again, its words waiting in its place meanwhile (user,
    /// 2026-10-07: "在图片出来之前，任何情况之下，这个波浪的文字都不能丢").
    static func isComing(for word: Word, hasPicture: Bool? = nil) -> Bool {
        if Illustrator.shared.isDrawing(word) { return true }
        guard !(hasPicture ?? (word.picture != nil)), AIAccess.isAvailable else { return false }
        return Lexicographer.shared.isWriting(word) || Illustrator.shared.idea(for: word) != nil
            || word.entry?.pictureIdea != nil
    }

    /// Whether the finished picture is on show (or coming up), rather than the words standing in for it.
    static func showsPicture(for word: Word) -> Bool {
        word.picture != nil && !Illustrator.shared.isDrawing(word)
    }

    var body: some View {
        // A picture in place with nothing coming in, as almost every card's is: just the picture, decoded away from the
        // main thread at the size it is shown (a wall flung through decoded every one of them whole, on the main thread,
        // inside a mask and a blur that showed nothing by then: 2026-12-16, 53 ms of missed frames a second).
        let data = word.picture
        if let data, !illustrator.isDrawing(word), illustrator.finished(for: word) == nil {
            SettledPicture(id: word.id, data: data, area: area, maxWidth: maxWidth, maxHeight: maxHeight)
        } else {
            forming(picture: data != nil && !illustrator.isDrawing(word) ? PictureCache.image(for: word) : nil)
        }
    }

    /// The picture as it comes: the words it is drawn from typed out in its place, then gathering into it.
    @ViewBuilder
    private func forming(picture: UIImage?) -> some View {
        // What the picture was first drawn from, from then until it is in, whatever brief a later try draws it from;
        // before that, the idea as soon as the entry has it.
        let idea = illustrator.idea(for: word) ?? word.entry?.pictureIdea ?? lexicographer.draft(for: word)?.pictureIdea
        let started = illustrator.started(for: word)
        let finished = illustrator.finished(for: word)
        let trace = illustrator.trace(for: word)
        // The picture's size, and where it will sit in the room, in the text's own coordinates.
        let pictureSize = picture.map {
            Illustration.displaySize(aspect: $0.size.width / max($0.size.height, 1), area: area, maxWidth: maxWidth,
                                     maxHeight: maxHeight)
        } ?? .zero
        let pictureRect = CGRect(x: (roomSize.width - pictureSize.width) / 2 - textFrame.minX,
                                 y: (roomSize.height - pictureSize.height) / 2 - textFrame.minY,
                                 width: pictureSize.width, height: pictureSize.height)
        let side = area.squareRoot()
        // 1 on a card; the page is about twice that, and its blurs grow less than that.
        let s = side / 10_700.squareRoot()
        let k = min(s, 1.6)
        // Nothing moves once the picture is in and settled, or before there is anything to show; the words waiting for
        // it float on their swell all the while, between one try and the next too.
        let still = picture != nil ? finished == nil : idea == nil
        TimelineView(.animation(minimumInterval: 1 / 30, paused: still)) { context in
            let now = context.date
            // Seconds since the words began coming in: a new word's by its schedule, a redrawn picture's since the
            // drawing began. Words already in place when the app started, for a picture still owed, came in long ago.
            let shown = schedule?.shown(2, at: now) ?? started.map { now.timeIntervalSince($0) }
                ?? now.timeIntervalSince(.distantPast)
            let gone: TimeInterval = finished.map { now.timeIntervalSince($0) } ?? (picture != nil ? 1000 : -1)
            // The picture forms where the letters land (`WordsRenderer` flies them, on `Gather`'s timing).
            let went = Easing.smooth((gone - 0.9) / 0.4)
            ZStack {
                if let picture, gone > 0 {
                    FormingPicture(image: picture, area: area, maxWidth: maxWidth, maxHeight: maxHeight, trace: trace,
                                   gone: gone, softness: k)
                }
                if let idea, went < 1 {
                    // The words are only here while their picture is on its way, so they always show the wait.
                    // Set as on a card at any size, the page's only larger, in the same lines (user, 2026-10-07: "应该
                    // 跟卡片的布局一模一样，但是可能就是字体大一点…不应该是本来在卡片上显示是五六行的，然后点进去之后一看
                    // 显示只剩三行了"): the page used to cap the size and widen the measure, and fitted the words in half
                    // as many lines. A card's measure is its picture's room, less a little.
                    TypedIdea(text: idea, shown: shown, fontSize: 12.5 * s,
                              width: 0.94 * (CardMetrics.baseWidth - 40) * s,
                              gone: gone, trace: trace, pictureRect: pictureRect, waiting: true)
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("room")) } action: { textFrame = $0 }
                        .frame(maxWidth: .infinity)
                        .opacity(1 - went)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .coordinateSpace(.named("room"))
            .onGeometryChange(for: CGSize.self) { $0.size } action: { roomSize = $0 }
        }
    }
}

/// A picture forming where the letters of its words land as they gather into it (`Gather`), `gone` seconds after they
/// set off: revealed in a soft patch at each landing point, whole once the last has landed, and sharp by then. Run
/// with `gone` going back, it comes apart the same way, as review's cards turn it into their example.
struct FormingPicture: View {
    let image: UIImage
    var area: CGFloat
    var maxWidth: CGFloat
    var maxHeight: CGFloat
    /// Its subject, where the letters land; without it the picture is simply there.
    var trace: Silhouette.Trace?
    var gone: TimeInterval
    /// How soft its edges and blur are: 1 on a card.
    var softness: CGFloat

    var body: some View {
        let size = Illustration.displaySize(aspect: image.size.width / max(image.size.height, 1), area: area,
                                            maxWidth: maxWidth, maxHeight: maxHeight)
        let sharp = Easing.smooth(gone / 1.2)
        let whole = Easing.smooth((gone - Gather.start - Gather.stagger - Gather.flight + 0.1) / 0.3)
        Illustration(image: image, area: area, maxWidth: maxWidth, maxHeight: maxHeight)
            .scaleEffect(0.98 + 0.02 * sharp)
            .blur(radius: 3 * softness * (1 - sharp))
            .mask {
                Canvas { canvas, canvasSize in
                    guard let trace else {
                        return canvas.fill(Path(CGRect(origin: .zero, size: canvasSize)), with: .color(.black))
                    }
                    let n = trace.interior.count
                    let frame = CGRect(x: (canvasSize.width - size.width) / 2, y: 0, width: size.width, height: size.height)
                    let radius = 1.7 * (frame.width * frame.height * trace.coverage / CGFloat(max(n, 1))).squareRoot()
                    for (j, u) in trace.interior.enumerated() {
                        let r = radius * Gather.patch(gone, fraction: Double(j) / Double(max(n - 1, 1)))
                        guard r > 0 else { continue }
                        let c = CGPoint(x: frame.minX + u.x * frame.width, y: frame.minY + u.y * frame.height)
                        canvas.fill(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)),
                                    with: .color(.black))
                    }
                    canvas.fill(Path(CGRect(origin: .zero, size: canvasSize)), with: .color(.black.opacity(whole)))
                }
                .blur(radius: 3 * softness)
            }
    }
}

/// Decoded pictures, kept so a card that is redrawn several times a second while a word streams in doesn't decode its
/// picture again each time. Whole pictures, for pictures forming and review's cards: the last few dozen only, as each
/// is a few megabytes once drawn (kept for good, a wall looked through held every one).
enum PictureCache {
    private static var images: [UUID: (data: Data, image: UIImage)] = [:]
    private static var order: [UUID] = []

    static func image(for word: Word) -> UIImage? {
        guard let data = word.picture else { return nil }
        if let cached = images[word.id], cached.data == data { return cached.image }
        guard let image = UIImage(data: data) else { return nil }
        keep(image, data: data, for: word.id)
        return image
    }

    /// The word's whole picture, if it is still here from forming or from review.
    static func kept(id: UUID, size: Int) -> UIImage? {
        guard let kept = images[id], kept.data.count == size else { return nil }
        return kept.image
    }

    /// A picture already decoded elsewhere (`Illustrator`, as it arrives), so drawing it costs the main thread nothing.
    static func keep(_ image: UIImage, data: Data, for id: UUID) {
        images[id] = (data, image)
        order.removeAll { $0 == id }
        order.append(id)
        while order.count > 24 { images[order.removeFirst()] = nil }
    }
}

/// A word's picture once it is in and settled: made away from the main thread at the size it is shown (at most), and
/// kept for when the card comes back. Until it is ready, the room stays empty; nothing around it moves when it comes,
/// as the picture is centred in a room that is there either way.
struct SettledPicture: View {
    let id: UUID
    let data: Data
    var area: CGFloat
    var maxWidth: CGFloat
    var maxHeight: CGFloat
    @Environment(\.displayScale) private var displayScale
    @State private var shown: UIImage?

    var body: some View {
        let key = Thumbnails.Key(id: id, size: data.count, pixels: Thumbnails.pixels(for: max(maxWidth, maxHeight) * displayScale))
        // Until this size is made, a smaller one already made stands in: the page zooming out of its card starts
        // with the card's picture, rather than an empty room for the first frames of the zoom. Of a picture that has only
        // just formed none is made yet, and the one that formed stays till then: new pictures blinked out for a frame,
        // a second and a half after they had come in (seen 2026-12-25).
        let image = Thumbnails.cached(key) ?? shown ?? Thumbnails.largestCached(id: id, size: data.count)
            ?? PictureCache.kept(id: id, size: data.count)
        ZStack {
            // No fade: cards are made a little before they scroll into sight, and a fade kept SwiftUI animating every
            // frame of a fling (150 ms of the main thread a second, measured).
            if let image {
                Illustration(image: image, area: area, maxWidth: maxWidth, maxHeight: maxHeight)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: key) {
            guard Thumbnails.cached(key) == nil else { return }
            let data = data
            let made = await Task.detached(priority: .userInitiated) {
                Thumbnails.make(from: data, pixels: key.pixels)
            }.value
            guard let made, !Task.isCancelled else { return }
            Thumbnails.keep(made, for: key)
            shown = made
        }
    }
}

/// Pictures made at the size a card or page shows them, decoded, kept while memory allows.
enum Thumbnails {
    struct Key: Hashable {
        let id: UUID
        /// The picture's length in bytes, which a new picture for the word changes.
        let size: Int
        let pixels: Int
    }

    private static let cache: NSCache<KeyBox, UIImage> = {
        let cache = NSCache<KeyBox, UIImage>()
        cache.totalCostLimit = 96 * 1024 * 1024
        return cache
    }()

    /// Sizes in steps, so a card laid out a point wider finds the picture it had.
    static func pixels(for length: CGFloat) -> Int {
        max(Int((length / 64).rounded(.up)) * 64, 64)
    }

    /// The sizes made of each word's picture, for the largest to stand in for one not made yet.
    private static var made: [UUID: (size: Int, pixels: Set<Int>)] = [:]

    static func cached(_ key: Key) -> UIImage? { cache.object(forKey: KeyBox(key)) }

    /// The largest size made of the word's present picture, if any is still kept.
    static func largestCached(id: UUID, size: Int) -> UIImage? {
        guard let made = made[id], made.size == size else { return nil }
        for pixels in made.pixels.sorted(by: >) {
            if let image = cached(Key(id: id, size: size, pixels: pixels)) { return image }
        }
        return nil
    }

    static func keep(_ image: UIImage, for key: Key) {
        let cost = (image.cgImage?.bytesPerRow ?? 0) * (image.cgImage?.height ?? 0)
        cache.setObject(image, forKey: KeyBox(key), cost: cost)
        var sizes = made[key.id].flatMap { $0.size == key.size ? $0.pixels : nil } ?? []
        sizes.insert(key.pixels)
        made[key.id] = (key.size, sizes)
    }

    /// The picture with its longest side at most `pixels`, decoded now.
    nonisolated static func make(from data: Data, pixels: Int) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceThumbnailMaxPixelSize: pixels,
                  kCGImageSourceShouldCacheImmediately: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
              ] as CFDictionary)
        else { return nil }
        return UIImage(cgImage: image)
    }

    private final class KeyBox: NSObject {
        let key: Key
        init(_ key: Key) { self.key = key }
        override var hash: Int { key.hashValue }
        override func isEqual(_ object: Any?) -> Bool { (object as? KeyBox)?.key == key }
    }
}
