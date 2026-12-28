#if DEBUG
import SwiftUI

/// Review's own ring (`TodayRing`) put through changes that come on top of each other faster than a person swipes in
/// the simulator: a word forgotten and others answered while the check is on its way back to the ring, the day done and
/// undone while the line is still running, and the ring going round again. Launch with `-ringOverlap YES`; enlarged, to
/// be recorded.
struct RingOverlapScript: View {
    @State private var progress = 0.67
    @State private var rounds = 0

    /// Seconds into the loop, the progress then, and how often the ring has been round before.
    private static let script: [(TimeInterval, Double, Int)] = [
        (0.0, 0.67, 0), (0.9, 1.0, 0),
        (3.2, 0.9, 0), (3.6, 0.91, 0), (3.9, 0.85, 0),
        (6.0, 1.0, 0), (6.5, 0.9, 0), (6.8, 1.0, 0),
        (9.0, 1 / 30, 1), (11.0, 2 / 30, 1), (11.6, 3 / 30, 1), (12.2, 0.97, 0), (13.5, 0.6, 1), (15.0, 1.0, 1),
        (17.5, 1 / 30, 2),
    ]

    var body: some View {
        TodayRing(progress: progress, rounds: rounds)
            .scaleEffect(4)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(.systemGroupedBackground).ignoresSafeArea())
            .task {
                while !Task.isCancelled {
                    let start = Date.now
                    for (at, value, before) in Self.script {
                        try? await Task.sleep(for: .seconds(max(at - Date.now.timeIntervalSince(start), 0)))
                        progress = value
                        rounds = before
                    }
                    try? await Task.sleep(for: .seconds(2.5))
                }
            }
    }
}

#endif
