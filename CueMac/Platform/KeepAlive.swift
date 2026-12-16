import Foundation

/// Keeps a request under way from being put off while it finishes: the phone's asks iOS for time in the background;
/// the Mac keeps the app running anyway, and only needs telling not to nap or let the machine sleep meanwhile.
final class KeepAlive {
    private var activity: NSObjectProtocol?

    init(_ name: String) {
        activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled],
                                                         reason: name)
    }

    func end() {
        guard let activity else { return }
        ProcessInfo.processInfo.endActivity(activity)
        self.activity = nil
    }
}
