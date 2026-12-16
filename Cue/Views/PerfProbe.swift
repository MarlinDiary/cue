#if DEBUG && os(iOS)
import QuartzCore
import UIKit

/// Frame pacing while a scripted action runs (`-perfScroll <seconds>`): the display link's gaps tell how often the main
/// thread made the screen miss a frame, and by how much. Printed as `PERF …` lines and written to Documents/perf.txt.
@MainActor
final class FrameMeter: NSObject {
    private var link: CADisplayLink?
    private var last: CFTimeInterval = 0
    private var gaps: [CFTimeInterval] = []
    private var started: CFTimeInterval = 0
    /// The long frames, by when they came after the start.
    private var long: [(at: CFTimeInterval, gap: CFTimeInterval)] = []
    private var frame: CFTimeInterval = 1.0 / 60
    private var onFrame: ((CFTimeInterval) -> Void)?

    func start(onFrame: ((CFTimeInterval) -> Void)? = nil) {
        self.onFrame = onFrame
        let link = CADisplayLink(target: self, selector: #selector(step(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        self.link = link
        last = 0
        gaps = []
    }

    @objc private func step(_ link: CADisplayLink) {
        frame = link.targetTimestamp - link.timestamp
        if last > 0 {
            gaps.append(link.timestamp - last)
            if link.timestamp - last > frame * 2.5 { long.append((last - started, link.timestamp - last)) }
        } else {
            started = link.timestamp
        }
        last = link.timestamp
        onFrame?(link.targetTimestamp - link.timestamp)
    }

    /// Stops, and says how it went: frames, the ones late (more than half a frame over), their time over, the longest.
    func stop(_ label: String) -> String {
        link?.invalidate()
        link = nil
        let late = gaps.filter { $0 > frame * 1.5 }
        let over = late.reduce(0) { $0 + ($1 - frame) }
        let seconds = max(gaps.reduce(0, +), 0.001)
        let line = String(format: "PERF %@: %d frames at %.0f Hz over %.1f s, %d late, %.0f ms over (%.1f ms/s), longest %.1f ms",
                          label, gaps.count, 1 / frame, seconds, late.count, over * 1000, over * 1000 / seconds,
                          (gaps.max() ?? 0) * 1000)
        print(line)
        for item in long { print(String(format: "PERF   long frame at +%.2f s: %.1f ms", item.at, item.gap * 1000)) }
        let file = URL.documentsDirectory.appending(path: "perf.txt")
        let text = ((try? String(contentsOf: file, encoding: .utf8)) ?? "") + line + "\n"
        try? text.write(to: file, atomically: true, encoding: .utf8)
        return line
    }
}

enum PerfScript {
    /// Scrolls `scrollView` down to its end and back up at `speed` points a second, again and again, for `seconds`,
    /// as a finger flinging through the wall would bring cards in.
    @MainActor
    static func scroll(_ scrollView: UIScrollView, seconds: Double, speed: CGFloat = 2400, label: String) async {
        let meter = FrameMeter()
        var direction: CGFloat = 1
        meter.start { frame in
            let top = -scrollView.adjustedContentInset.top
            let bottom = max(scrollView.contentSize.height + scrollView.adjustedContentInset.bottom
                             - scrollView.bounds.height, top)
            var y = scrollView.contentOffset.y + direction * speed * frame
            if y >= bottom { y = bottom; direction = -1 }
            if y <= top { y = top; direction = 1 }
            scrollView.contentOffset.y = y
        }
        try? await Task.sleep(for: .seconds(seconds))
        _ = meter.stop(label)
    }

    /// Frame pacing for `seconds` with nothing scripted: for actions that run by themselves (a word being written).
    @MainActor
    static func watch(seconds: Double, label: String) async {
        let meter = FrameMeter()
        meter.start()
        try? await Task.sleep(for: .seconds(seconds))
        _ = meter.stop(label)
    }
}
#endif
