#if DEBUG && os(iOS)
import QuartzCore
import UIKit

/// Frame pacing while a scripted action runs (`-perfScroll <seconds>`): the display link's gaps tell how often the main
/// thread made the screen miss a frame, and by how much; and the main thread's own time in each frame, which whatever
/// else the Mac is doing under a simulator leaves alone. Printed as `PERF …` lines and written to Documents/perf.txt.
@MainActor
final class FrameMeter: NSObject {
    private var link: CADisplayLink?
    private var last: CFTimeInterval = 0
    private var gaps: [CFTimeInterval] = []
    /// The main thread's own time in each frame, and as the last one began.
    private var work: [Double] = []
    private var worked: UInt64 = 0
    private var started: CFTimeInterval = 0
    /// The long frames, by when they came after the start.
    private var long: [(at: CFTimeInterval, gap: CFTimeInterval)] = []
    private var frame: CFTimeInterval = 1.0 / 60
    private var onFrame: ((CFTimeInterval) -> Void)?
    /// The meter running, for what is done by hand meanwhile (`-perfWatch <seconds>`) to be marked in it: a tab gone to, a
    /// card tapped. What the second after each cost is said at the end.
    private(set) static weak var running: FrameMeter?
    private var marks: [(at: CFTimeInterval, name: String)] = []
    private var ends: [CFTimeInterval] = []

    func mark(_ name: String) { marks.append((CACurrentMediaTime(), name)) }

    func start(onFrame: ((CFTimeInterval) -> Void)? = nil) {
        self.onFrame = onFrame
        let link = CADisplayLink(target: self, selector: #selector(step(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        self.link = link
        last = 0
        gaps = []
        work = []
        ends = []
        marks = []
        Self.running = self
    }

    @objc private func step(_ link: CADisplayLink) {
        frame = link.targetTimestamp - link.timestamp
        let now = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
        if last > 0 { work.append(Double(now - worked) / 1_000_000) }
        worked = now
        if last > 0 {
            gaps.append(link.timestamp - last)
            ends.append(CACurrentMediaTime())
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
        let sorted = work.sorted(), most = sorted.isEmpty ? 0 : sorted[Int(Double(sorted.count - 1) * 0.95)]
        let line = String(format: "PERF %@: %d frames at %.0f Hz over %.1f s, %d late, %.0f ms over (%.1f ms/s), longest %.1f ms; "
                              + "main thread %.2f ms a frame, 95 %% under %.1f, %d over 8 ms, longest %.1f",
                          label, gaps.count, 1 / frame, seconds, late.count, over * 1000, over * 1000 / seconds,
                          (gaps.max() ?? 0) * 1000, work.reduce(0, +) / Double(max(work.count, 1)), most,
                          work.count { $0 > 8 }, sorted.last ?? 0)
        print(line)
        for item in long { print(String(format: "PERF   long frame at +%.2f s: %.1f ms", item.at, item.gap * 1000)) }
        var lines = [line]
        for mark in marks {
            let after = ends.indices.filter { ends[$0] > mark.at && ends[$0] < mark.at + 1 }
            let gone = after.map { gaps[$0] }.filter { $0 > frame * 1.5 }
            lines.append(String(format: "  %@ at +%.2f s: longest %.0f ms, %d late, %.0f ms over; main thread %.0f ms in all, "
                                    + "%.0f at once", mark.name, mark.at - started, (after.map { gaps[$0] }.max() ?? 0) * 1000,
                                gone.count, gone.reduce(0) { $0 + $1 - frame } * 1000,
                                after.reduce(0) { $0 + work[$1] }, after.map { work[$0] }.max() ?? 0))
        }
        let file = URL.documentsDirectory.appending(path: "perf.txt")
        let text = ((try? String(contentsOf: file, encoding: .utf8)) ?? "") + lines.joined(separator: "\n") + "\n"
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
        StallCatcher.start()
        let meter = FrameMeter()
        meter.start()
        try? await Task.sleep(for: .seconds(seconds))
        _ = meter.stop(label)
    }
}

/// Where the main thread stands whenever it has kept still for a third of a second (`-perfWatch`): the calls it is in,
/// taken from a thread of its own at the start of each such halt and every second of it, and written to
/// Documents/stalls.txt. A display link tells that the app halted, and for how long, but not what it was waiting for.
final class StallCatcher: @unchecked Sendable {
    nonisolated(unsafe) private static var catcher: StallCatcher?

    private let main: thread_t
    private let lock = NSLock()
    nonisolated(unsafe) private var beat = CACurrentMediaTime()
    nonisolated(unsafe) private var running = true
    /// The return addresses, in memory of their own: nothing may be asked for while the main thread is held, which may
    /// have been in the middle of asking for some.
    private let stack = UnsafeMutablePointer<UInt>.allocate(capacity: 96)

    @MainActor static func start() {
        guard catcher == nil else { return }
        let catcher = StallCatcher(main: mach_thread_self())
        Self.catcher = catcher
        let timer = Timer(timeInterval: 0.05, repeats: true) { _ in catcher.tick() }
        RunLoop.main.add(timer, forMode: .common)
        Thread.detachNewThread { catcher.watch() }
    }

    private init(main: thread_t) { self.main = main }

    nonisolated private func tick() {
        lock.lock()
        beat = CACurrentMediaTime()
        lock.unlock()
    }

    nonisolated private func watch() {
        var caught = 0
        while running {
            usleep(50_000)
            lock.lock()
            let still = CACurrentMediaTime() - beat
            lock.unlock()
            guard still > 0.3 else { caught = 0; continue }
            guard still > 0.3 + Double(caught) else { continue }
            caught += 1
            note(still)
        }
    }

    nonisolated private func note(_ still: Double) {
        let count = calls()
        var lines = String(format: "== still for %.2f s at %.2f\n", still, CACurrentMediaTime())
        for i in 0..<count {
            var info = Dl_info()
            guard let address = UnsafeRawPointer(bitPattern: stack[i]), dladdr(address, &info) != 0 else { continue }
            let image = info.dli_fname.map { String(cString: $0).split(separator: "/").last.map(String.init) ?? "" } ?? "?"
            let symbol = info.dli_sname.map { String(cString: $0) } ?? "?"
            lines += "  \(image)  \(symbol.prefix(150))\n"
        }
        guard let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        let file = folder.appending(path: "stalls.txt")
        if let handle = try? FileHandle(forWritingTo: file) {
            handle.seekToEndOfFile()
            handle.write(Data(lines.utf8))
            try? handle.close()
        } else {
            try? Data(lines.utf8).write(to: file)
        }
    }

    /// The main thread's calls, the innermost first, by the chain of frames on its stack.
    nonisolated private func calls() -> Int {
        #if arch(arm64)
        guard thread_suspend(main) == KERN_SUCCESS else { return 0 }
        defer { thread_resume(main) }
        var state = arm_thread_state64_t()
        var size = mach_msg_type_number_t(MemoryLayout<arm_thread_state64_t>.size / MemoryLayout<UInt32>.size)
        let read = withUnsafeMutablePointer(to: &state) {
            $0.withMemoryRebound(to: natural_t.self, capacity: Int(size)) {
                thread_get_state(main, thread_state_flavor_t(ARM_THREAD_STATE64), $0, &size)
            }
        }
        guard read == KERN_SUCCESS else { return 0 }
        stack[0] = UInt(state.__pc)
        stack[1] = UInt(state.__lr)
        var count = 2
        var frame = UInt(state.__fp)
        while count < 96, frame != 0, frame % 8 == 0, let pointer = UnsafePointer<UInt>(bitPattern: frame) {
            let next = pointer[0]
            stack[count] = pointer[1] & 0x0000_7FFF_FFFF_FFFF
            count += 1
            guard next > frame, next - frame < 1 << 20 else { break }
            frame = next
        }
        return count
        #else
        return 0
        #endif
    }
}
#endif
