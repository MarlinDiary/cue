import OSLog
import StoreKit

/// The points packs, bought with Apple's in-app purchase and credited by Cue's server, which checks Apple's signature
/// and credits each purchase once. A purchase is finished only once the server has credited it, so one cut off on its
/// way is sent again (`deliverUnfinished`).
///
/// Points are priced a little above what OpenAI charges, after Apple's 15% and the local tax (user, 2026-10-10: "我希望
/// 微微赚钱，这样安全点"): about US$0.042 a point, a new word taking about one. The US$0.99 pack gives 20 rather than
/// 24: at Apple's lowest price in Canada, Singapore, the Philippines, Sweden, Korea and Norway, 24 brought in less than
/// they cost (proceeds at that day's exchange rates; every other pack and storefront made 9% or more).
@Observable
final class PointStore {
    static let shared = PointStore()
    static let products = ["com.chenye.cue.points.20", "com.chenye.cue.points.48",
                           "com.chenye.cue.points.120", "com.chenye.cue.points.240"]

    /// What the server says once it has given out a day's free points, for the points' part of Settings to say.
    private(set) var notice: String?
    /// Why the points of a pack just bought aren't there yet, to be told.
    var delay: String?

    private let log = Logger(subsystem: "com.chenye.cue", category: "points")
    private var updates: Task<Void, Never>?
    private var claimed = false

    /// Listens for purchases completed outside the app's own flow: approved by a parent, interrupted, made on another
    /// device.
    func start() {
        guard updates == nil else { return }
        updates = Task {
            for await result in Transaction.updates { try? await deliver(result) }
        }
    }

    /// Has the server give the account its free points, by the App Store's record of this install, signed by Apple: 5, or
    /// 50 in TestFlight, once for each Apple Account (server/src/routes.ts, `freePoints`). DEBUG builds only ask when
    /// told to (`-freePoints YES`), as StoreKit asks for an Apple Account where the app came from Xcode.
    func claimFreePoints() async {
        #if DEBUG
        guard UserDefaults.standard.bool(forKey: "freePoints") else { return }
        #endif
        guard !claimed, let install = try? await AppTransaction.shared, case .verified = install else { return }
        do {
            _ = try await CueServer.reply("POST", "v1/free-points", json: ["appTransaction": install.jwsRepresentation])
            claimed = true
            notice = nil
        } catch {
            if let refusal = error as? CueServer.Refusal, refusal.code == "given_out" { notice = refusal.message }
            log.error("The free points didn’t come: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Sends on the purchases the server hasn't credited yet: cut off on their way, or put off by it.
    func deliverUnfinished() async {
        for await result in Transaction.unfinished { try? await deliver(result) }
    }

    /// A pack just bought here: its points come at once, or it is told when they will.
    func bought(_ result: VerificationResult<Transaction>) async {
        do {
            try await deliver(result)
        } catch let refusal as CueServer.Refusal where refusal.code == "given_out" {
            delay = refusal.message
        } catch {
            delay = String(localized: "Your purchase went through. Its points will be added as soon as Cue’s server can be reached.")
        }
    }

    /// Has the server credit a purchase, and finishes it once it has. One made for an account deleted since waits until
    /// there is another.
    private func deliver(_ result: VerificationResult<Transaction>) async throws {
        guard case .verified(let transaction) = result else {
            log.error("A purchase StoreKit couldn’t verify was left unfinished.")
            return
        }
        guard CueAccount.exists else { return }
        do {
            _ = try await CueServer.reply("POST", "v1/purchase", json: ["transaction": result.jwsRepresentation], timeout: 30)
            await transaction.finish()
        } catch {
            log.error("A purchase wasn’t credited: \(error.localizedDescription, privacy: .public)")
            // Sent again in a while, unless the server turned it down.
            if (error as? CueServer.Refusal)?.status ?? 500 >= 500 { Reconnection.shared.failed() }
            throw error
        }
    }
}
