import UIKit

/// Keeps the app's window standing as its scene does. With iPhone Duo opened while a page was still coming up, the
/// system turned the scene and left the window behind: the app lay on its side, its lines running down the screen, and
/// so did everything opened after it, until the phone was closed. Taken out of the scene and put back, the window
/// stands as the scene does (2026-12-22, in the simulator).
@MainActor enum UprightWindow {
    private static var watch: NSKeyValueObservation?
    private static var looking: Task<Void, Never>?

    static func keep() {
        guard watch == nil,
              let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return }
        watch = scene.observe(\.effectiveGeometry) { scene, _ in
            MainActor.assumeIsolated { look(at: scene) }
        }
    }

    /// Looks for two seconds from when the scene changed. A window is left alone while something in it is coming up or
    /// going, and until it has lain on its side for half a second: it may still be on its way round.
    private static func look(at scene: UIWindowScene) {
        looking?.cancel()
        looking = Task {
            var lain = 0
            for _ in 0..<20 {
                guard (try? await Task.sleep(for: .milliseconds(100))) != nil else { return }
                guard let window = scene.windows.first(where: { lies($0, in: scene) }) else {
                    lain = 0
                    continue
                }
                lain += 1
                guard lain > 5 else { continue }
                window.windowScene = nil
                window.windowScene = scene
                window.makeKeyAndVisible()
                return
            }
        }
    }

    /// Whether the window is at rest with its sides the other way round from the scene's.
    private static func lies(_ window: UIWindow, in scene: UIWindowScene) -> Bool {
        let size = scene.effectiveGeometry.coordinateSpace.bounds.size
        guard window.windowLevel == .normal, size.width != size.height,
              window.bounds.size == CGSize(width: size.height, height: size.width) else { return false }
        var controller = window.rootViewController
        while let shown = controller {
            if shown.transitionCoordinator != nil { return false }
            controller = shown.presentedViewController
        }
        return true
    }
}
