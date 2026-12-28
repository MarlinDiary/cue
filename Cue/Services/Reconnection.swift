import Foundation
import Network
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// Says when what didn't come for want of a connection may be worth asking for again: as the network comes back, as the
/// app comes back to the front, and, since a poor network getting better says nothing, a while after something failed:
/// two seconds at first, then longer each time, up to five minutes.
final class Reconnection {
    static let shared = Reconnection()

    /// Whether there is a network at all, as far as is known.
    private var isOnline = true
    private let monitor = NWPathMonitor()
    private var observer: NSObjectProtocol?
    /// Asks again for what is still to come.
    private var ask: () -> Void = {}
    private var waiting: Task<Void, Never>?
    /// How many times it was asked for in vain since anything last came, or since the network or the app came back.
    private var tries = 0

    private static let waits: [Double] = [2, 10, 30, 60, 120, 300, 300, 300]

    /// Starts listening, `ask` asking again for what is still to come.
    func start(asking ask: @escaping () -> Void) {
        self.ask = ask
        guard observer == nil else { return }
        #if canImport(UIKit)
        let front = UIApplication.didBecomeActiveNotification
        #else
        let front = NSApplication.didBecomeActiveNotification
        #endif
        observer = NotificationCenter.default.addObserver(forName: front, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { Reconnection.shared.askNow() }
        }
        monitor.pathUpdateHandler = { path in
            let online = path.status != .unsatisfied
            Task { @MainActor in Reconnection.shared.heard(online: online) }
        }
        monitor.start(queue: .global(qos: .utility))
    }

    /// The network came or went, or changed: a VPN switched on, which may be what was wanting, changes one that was
    /// there all along. Asked for a moment later, once it has settled.
    private func heard(online: Bool) {
        let came = online && !isOnline
        isOnline = online
        guard came || (online && tries > 0) else { return }
        tries = 0
        wait(1)
    }

    private func askNow() {
        waiting?.cancel()
        waiting = nil
        tries = 0
        ask()
    }

    private func wait(_ seconds: Double) {
        waiting?.cancel()
        waiting = Task {
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            waiting = nil
            if isOnline { ask() }
        }
    }

    /// Something didn't come for want of a connection: asked for again in a while, unless there is no network then, when
    /// it waits for one.
    func failed() {
        guard waiting == nil, tries < Self.waits.count else { return }
        tries += 1
        wait(Self.waits[tries - 1])
    }

    /// Something came: whatever fails from now on is asked for again soon.
    func worked() { tries = 0 }

    /// What stops AI from being reached, if anything does: any answer at all will do. Asked before a wall of cards is
    /// taken up again, so that they go on saying what they wait for until there is a connection.
    static func obstacle() async -> Error? {
        let url = AIAccess.mode == .points ? CueServer.base : URL(string: "https://api.openai.com")!
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        request.httpMethod = "HEAD"
        do {
            _ = try await URLSession.shared.data(for: request)
            return nil
        } catch {
            return error
        }
    }
}

extension Error {
    /// Whether a request failed for want of a connection (the app was left, the network dropped) or because the service
    /// was busy for a moment, rather than being turned down: worth asking again.
    nonisolated var isPassing: Bool {
        if let error = self as? OpenAIError, case .busy = error { return true }
        guard let error = self as? URLError else { return false }
        return [.networkConnectionLost, .notConnectedToInternet, .timedOut, .cannotConnectToHost, .cannotFindHost,
                .dnsLookupFailed, .dataNotAllowed, .internationalRoamingOff, .secureConnectionFailed,
                .backgroundSessionWasDisconnected].contains(error.code)
    }
}
