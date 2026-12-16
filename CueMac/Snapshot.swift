#if DEBUG
import AppKit
import SwiftData
import ScreenCaptureKit

/// For checking the window's layout without looking at the screen: `-snapshot <name>` draws the window and writes it to
/// standard error as a line `snapshot-png <name> <base64>` (the app's own container can't be read from outside it),
/// `-snapshotDelay <s>` after it opens (4 s unless said), and `-snapshotQuit YES` quits after. `-macMode review|ai`
/// opens that beside the wall; `-macWord <word>` picks the word; `-lookup <text>` draws the lookup with that typed
/// instead of the window; `-snapshotSettings YES` draws Settings.
enum Snapshot {
    static func takeIfAsked() {
        let defaults = UserDefaults.standard
        guard let name = defaults.string(forKey: "snapshot") else { return }
        let delay = defaults.double(forKey: "snapshotDelay")
        note("scheduled; AI consent \(AIConsent.given), mode \(AIAccess.mode.rawValue), available \(AIAccess.isAvailable)")
        // Out of sight and out of Stage Manager's hands, so the capture is the window itself and the screen is left
        // alone: floating, past the right edge of every screen.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            for window in NSApp.windows where window.isVisible && window.contentView != nil && !(window is LookupPanel) {
                window.level = .floating
                window.collectionBehavior.insert([.stationary, .ignoresCycle, .fullScreenAuxiliary])
                let right = NSScreen.screens.map(\.frame.maxX).max() ?? 0
                window.setFrameOrigin(NSPoint(x: right + 400, y: 0))
            }
        }
        let lookup = defaults.string(forKey: "lookup")
        if let lookup {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                Lookup.shared.query = lookup
                Lookup.shared.open()
                // ScreenCaptureKit can't capture a window wholly off every screen (-3811), and AppKit keeps a sliver of
                // a titled window on the screen anyway: the panel's clear edge alone is left on it.
                let right = NSScreen.screens.map(\.frame.maxX).max() ?? 0
                NSApp.windows.first { $0 is LookupPanel }?.setFrameOrigin(NSPoint(x: right - 4, y: 0))
                // `-lookupRehearse YES`: the card typed, played as if just added from the lookup, written for free.
                if defaults.bool(forKey: "lookupRehearse"), let container = Lookup.shared.container,
                   let word = try? container.mainContext.fetch(FetchDescriptor<Word>()).first(where: { $0.text == lookup }) {
                    DispatchQueue.main.async {
                        Lookup.shared.result = word.id
                        Lexicographer.shared.rehearse(word)
                    }
                }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + (delay > 0 ? delay : 4)) {
            note("windows: \(NSApp.windows.map { "\($0.className) visible=\($0.isVisible) \($0.frame)" })")
            let settings = defaults.bool(forKey: "snapshotSettings")
            let target = lookup != nil ? NSApp.windows.first { $0 is LookupPanel }
                : settings ? NSApp.windows.first { $0.isVisible && $0.identifier?.rawValue.contains("Settings") == true }
                : NSApp.windows.first { $0.isVisible && $0.contentView != nil && !($0 is LookupPanel) }
            guard let window = target, let view = window.contentView?.superview ?? window.contentView else { return }
            if let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: rep)
                if let png = rep.representation(using: .png, properties: [:]) { emit(png, as: name) }
            }
            if let layer = view.layer {
                let scale = window.backingScaleFactor, size = view.bounds.size
                if let context = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale),
                                           bitsPerComponent: 8, bytesPerRow: 0,
                                           space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                           bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
                                               | CGBitmapInfo.byteOrder32Little.rawValue) {
                    context.scaleBy(x: scale, y: scale)
                    layer.render(in: context)
                    if let image = context.makeImage() {
                        let rep = NSBitmapImageRep(cgImage: image)
                        if let png = rep.representation(using: .png, properties: [:]) { emit(png, as: "\(name)-layers") }
                    }
                }
            }
            // The window as the screen shows it, glass and all: the app's own windows need no permission to capture.
            let number = CGWindowID(window.windowNumber)
            Task {
                do {
                    let content = try await SCShareableContent.currentProcess
                    if let shared = content.windows.first(where: { $0.windowID == number }) {
                        let filter = SCContentFilter(desktopIndependentWindow: shared)
                        let configuration = SCStreamConfiguration()
                        configuration.width = Int(filter.contentRect.width * CGFloat(filter.pointPixelScale))
                        configuration.height = Int(filter.contentRect.height * CGFloat(filter.pointPixelScale))
                        configuration.showsCursor = false
                        let image = try await SCScreenshotManager.captureImage(contentFilter: filter,
                                                                              configuration: configuration)
                        if let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) {
                            emit(png, as: "\(name)-real")
                        }
                    } else {
                        note("window \(number) not among \(content.windows.map(\.windowID))")
                    }
                } catch {
                    note("capture failed: \(error)")
                }
                if defaults.bool(forKey: "snapshotQuit") { NSApp.terminate(nil) }
            }
        }
    }

    private static func emit(_ png: Data, as name: String) {
        note("png \(name) \(png.count) bytes")
        FileHandle.standardError.write(Data("snapshot-png \(name) \(png.base64EncodedString())\n".utf8))
    }

    private static func note(_ line: String) {
        FileHandle.standardError.write(Data("snapshot: \(line)\n".utf8))
    }
}
#endif
