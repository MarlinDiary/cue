#if DEBUG
import AppKit
import QuartzCore
import OSLog

/// Drives the window as a user would, for profiling without touching the screen: `-bench scroll` scrolls the wall to
/// its end and back, `-bench pages` picks the wall's cards one after another, `-bench lookup` types into the lookup.
/// Each step's start is written to standard error ("bench: …"), to line the profile up with.
@MainActor
enum Bench {
    /// When the main thread last came round, and the stalls seen since the bench began: a frame is 8 to 16 ms, so a
    /// gap of more than 25 ms is a frame or more missed.
    private static var last = DispatchTime.now().uptimeNanoseconds
    private static var stalls: [(at: Double, ms: Double)] = []
    private static var began: UInt64 = 0
    /// No App Nap or timer coalescing for the bench: the window, pushed aside, would otherwise count as in the
    /// background and its timers be let run late, which would read as stalls.
    private static var activity: NSObjectProtocol?

    static func runIfAsked(window: MacWindow, words: [Word]) {
        guard let mode = UserDefaults.standard.string(forKey: "bench") else { return }
        activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .latencyCritical],
                                                         reason: "Bench")
        let start = DispatchTime.now() + 3
        DispatchQueue.main.asyncAfter(deadline: start) {
            began = DispatchTime.now().uptimeNanoseconds
            last = began
            let heartbeat = Timer(timeInterval: 1 / 120, repeats: true) { _ in
                let now = DispatchTime.now().uptimeNanoseconds
                let gap = Double(now - last) / 1e6
                if gap > 25 { stalls.append((Double(now - began) / 1e9, gap)) }
                last = now
            }
            RunLoop.main.add(heartbeat, forMode: .common)
            note("start \(mode)")
            switch mode {
            case "scroll": scroll()
            // Cards in view, as a click picks them: the first six, in turn, five times over.
            case "pages": pages((0..<30).map { words[$0 % min(6, words.count)].id }, in: window)
            // Cards further down too, which the wall scrolls to, as a word opened from the lookup is.
            case "far": pages(words.prefix(30).map(\.id), in: window)
            case "type": type("the purposes of this study", in: window)
            case "modes": modes(in: window)
            case "shortcut": shortcut(in: window)
            case "lookup": lookup(["l", "le", "lev", "leve", "lever", "levera", "leverag", "leverage", "b", "be", "ben",
                                   "bene", "benev", "benevo", "benevol", "benevole", "benevolen", "benevolent"])
            default: break
            }
        }
    }

    /// The wall scrolled down 24 pt a frame to its end, then back up.
    private static func scroll() {
        guard let view = NSApp.windows.first(where: { $0.isVisible && !($0 is LookupPanel) })?.contentView,
              let scroll = scrollViews(in: view).filter({ $0.frame.minX < 10 })
                  .max(by: { ($0.documentView?.frame.height ?? 0) < ($1.documentView?.frame.height ?? 0) })
        else { return note("no scroll view") }
        let end = min(max((scroll.documentView?.frame.height ?? 0) - scroll.contentView.bounds.height, 0), 8000)
        note("scrolling \(Int(end)) pt")
        var y: CGFloat = 0, step: CGFloat = 24
        Timer.scheduledTimer(withTimeInterval: 1 / 60, repeats: true) { timer in
            MainActor.assumeIsolated {
                y += step
                if y >= end { y = end; step = -step; note("bottom") }
                if y <= 0, step < 0 { timer.invalidate(); note("done"); summary() }
                scroll.contentView.scroll(to: NSPoint(x: 0, y: max(y, 0)))
                scroll.reflectScrolledClipView(scroll.contentView)
            }
        }
    }

    private static func scrollViews(in view: NSView) -> [NSScrollView] {
        (view as? NSScrollView).map { [$0] } ?? [] + view.subviews.flatMap(scrollViews)
    }

    /// Each card picked in turn, a third of a second apart. Each pick's update is forced through at once and timed:
    /// SwiftUI's update and layout, then drawing and handing the layers over.
    private static func pages(_ ids: [UUID], in window: MacWindow) {
        var updates: [Double] = [], draws: [Double] = []
        for (index, id) in ids.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(index) / 3) {
                guard let appWindow = NSApp.windows.first(where: { $0.isVisible && !($0 is LookupPanel) }),
                      let content = appWindow.contentView else { return }
                let t0 = DispatchTime.now().uptimeNanoseconds
                window.picked = id
                content.layoutSubtreeIfNeeded()
                let t1 = DispatchTime.now().uptimeNanoseconds
                appWindow.displayIfNeeded()
                CATransaction.flush()
                let t2 = DispatchTime.now().uptimeNanoseconds
                updates.append(Double(t1 - t0) / 1e6)
                draws.append(Double(t2 - t1) / 1e6)
                if index == ids.count - 1 {
                    let median = { (values: [Double]) in values.sorted()[values.count / 2] }
                    note(String(format: "update+layout median %.1f ms max %.1f; draw+commit median %.1f ms max %.1f",
                                median(updates), updates.max() ?? 0, median(draws), draws.max() ?? 0))
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1) { note("done"); summary() }
                }
            }
        }
    }

    /// Words, Review and Ask AI in turn, half a second each, five times over; nothing answered or asked. Each switch
    /// timed as a pick is.
    private static func modes(in window: MacWindow) {
        let order: [MacWindow.Mode] = [.review, .ai, .words]
        var times: [MacWindow.Mode: [Double]] = [:]
        for step in 0..<15 {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(step) / 2) {
                guard let appWindow = NSApp.windows.first(where: { $0.isVisible && !($0 is LookupPanel) }),
                      let content = appWindow.contentView else { return }
                let mode = order[step % 3]
                let t0 = DispatchTime.now().uptimeNanoseconds
                window.mode = mode
                content.layoutSubtreeIfNeeded()
                appWindow.displayIfNeeded()
                CATransaction.flush()
                times[mode, default: []].append(Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e6)
                if step == 14 {
                    for (mode, values) in times {
                        note(String(format: "%@: median %.1f ms, max %.1f", mode.rawValue,
                                    values.sorted()[values.count / 2], values.max() ?? 0))
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1) { note("done"); summary() }
                }
            }
        }
    }

    /// ⌘⌫ pressed while typing in the wall's field, then in Ask AI's: whether a menu takes it (Delete Word is only
    /// told, `MainView.delete`) rather than the field.
    private static func shortcut(in window: MacWindow) {
        func press(_ label: String) {
            guard let appWindow = NSApp.windows.first(where: { $0.isVisible && !($0 is LookupPanel) }),
                  let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.command],
                                               timestamp: ProcessInfo.processInfo.systemUptime,
                                               windowNumber: appWindow.windowNumber, context: nil,
                                               characters: "\u{7F}", charactersIgnoringModifiers: "\u{7F}",
                                               isARepeat: false, keyCode: 51)
            else { return }
            let responder = appWindow.firstResponder.map { String(describing: Swift.type(of: $0)) } ?? "none"
            let taken = appWindow.performKeyEquivalent(with: event)
            note("⌘⌫ \(label): first responder \(responder), taken as a key equivalent: \(taken)")
        }
        window.benchTyping = "hello"
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { press("in the wall's field") }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { window.mode = .ai }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { press("in Ask AI") }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { window.mode = .review }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.6) { press("in Review") }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            window.mode = .words
            window.benchTyping = ""
            note("done")
        }
    }

    /// Typed into the wall's field a key at a time, as fast typing goes, then cleared, never added.
    private static func type(_ text: String, in window: MacWindow) {
        let keys = text.indices.map { String(text[...$0]) }
        for (index, typed) in keys.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(index) / 12) {
                window.benchTyping = typed
                if index == keys.count - 1 {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                        window.benchTyping = ""
                        note("done")
                        summary()
                    }
                }
            }
        }
    }

    /// The lookup opened and each query typed in turn, a tenth of a second apart, as fast typing goes.
    private static func lookup(_ queries: [String]) {
        Lookup.shared.open()
        let right = NSScreen.screens.map(\.frame.maxX).max() ?? 0
        NSApp.windows.first { $0 is LookupPanel }?.setFrameOrigin(NSPoint(x: right - 4, y: 0))
        for (index, query) in queries.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5 + Double(index) / 10) {
                Lookup.shared.query = query
                if index == queries.count - 1 {
                    // Put away and brought up again, as the next look-up would.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                        Lookup.shared.close()
                        note("reopening")
                        Lookup.shared.open()
                        NSApp.windows.first { $0 is LookupPanel }?.setFrameOrigin(NSPoint(x: right - 4, y: 0))
                        Lookup.shared.query = "dri"
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { note("done"); summary() }
                }
            }
        }
    }

    /// The stalls seen, once the bench is done.
    private static func summary() {
        let worst = stalls.sorted { $0.ms > $1.ms }.prefix(8)
            .map { String(format: "%.0f ms at %.2f s", $0.ms, $0.at) }.joined(separator: ", ")
        note("stalls >25 ms: \(stalls.count), >50 ms: \(stalls.filter { $0.ms > 50 }.count), "
             + ">100 ms: \(stalls.filter { $0.ms > 100 }.count); worst: \(worst)")
    }

    private static func note(_ line: String) {
        let at = began == 0 ? 0 : Double(DispatchTime.now().uptimeNanoseconds - began) / 1e9
        let text = String(format: "bench: %@ (%.2f s)", line, at)
        FileHandle.standardError.write(Data((text + "\n").utf8))
        Logger(subsystem: "com.chenye.cue", category: "bench").notice("\(text, privacy: .public)")
    }
}
#endif
