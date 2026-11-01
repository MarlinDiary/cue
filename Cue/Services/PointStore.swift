import OSLog
import StoreKit

/// The points packs, bought with Apple's in-app purchase and credited by Cue's server, which checks Apple's signature
/// and credits each purchase once. A purchase is finished only once the server has credited it, so one cut off on its
/// way is sent again (StoreKit hands unfinished ones back at launch).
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

    private let log = Logger(subsystem: "com.chenye.cue", category: "points")
    private var updates: Task<Void, Never>?

    /// Whether this is TestFlight's install (or StoreKit testing's, in Xcode): there each tester is given their test
    /// points (`Points.testPoints`) and nothing is sold, as each point is OpenAI cost paid for real (user, 2026-11-01:
    /// "每人 50 点"; "能不能发一个…不带付费的？…以后再弄"). A purchase made there costs nothing, so the server gives no
    /// more than the test points from those either.
    private(set) var testFlight = false
    /// TestFlight's record of this install, signed by Apple, which the server checks before giving the test points.
    private var install: String?
    private var testPointsClaimed = false
    /// A pack that gave fewer points than it holds, its test points running out, to be told.
    var shortfall: Shortfall?

    struct Shortfall: Identifiable {
        let id = UUID()
        /// The points it gave, and the most an account gets.
        let credited: Int
        let limit: Int
    }

    /// Listens for purchases completed outside the app's own flow (approved by a parent, interrupted, made on another
    /// device), and sends on any not yet credited.
    func start() {
        guard updates == nil else { return }
        updates = Task {
            for await result in Transaction.updates { await deliver(result) }
        }
        Task {
            for await result in Transaction.unfinished { await deliver(result) }
        }
        Task { _ = await findInstall() }
    }

    /// The App Store's record of this install, when TestFlight (or Xcode) made it rather than the App Store. DEBUG builds
    /// only ask when told to (`-testFlight YES`), as StoreKit asks for an Apple Account where the app came from Xcode.
    private func findInstall() async -> String? {
        if let install { return install }
        #if DEBUG
        guard UserDefaults.standard.bool(forKey: "testFlight") else { return nil }
        #endif
        guard let result = try? await AppTransaction.shared, case .verified(let app) = result,
              app.environment != .production else { return nil }
        install = result.jwsRepresentation
        testFlight = true
        return install
    }

    /// Has the server give the account TestFlight's points, which it does once per App Store account.
    func claimTestPoints() async {
        guard !testPointsClaimed, let install = await findInstall() else { return }
        do {
            let request = try CueServer.request("v1/test-points", json: ["appTransaction": install], timeout: 15)
            let (data, response) = try await URLSession.shared.data(for: request)
            try CueServer.check(response)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                log.error("The server didn’t give TestFlight’s points: \(String(decoding: data, as: UTF8.self), privacy: .public)")
                return
            }
            testPointsClaimed = true
        } catch {
            log.error("TestFlight’s points couldn’t reach the server: \(String(describing: error), privacy: .public)")
        }
    }

    /// Has the server credit a purchase, and finishes it once it has.
    func deliver(_ result: VerificationResult<Transaction>) async {
        guard case .verified(let transaction) = result else {
            log.error("A purchase StoreKit couldn’t verify was left unfinished.")
            return
        }
        do {
            let request = try CueServer.request("v1/purchase", json: ["transaction": result.jwsRepresentation],
                                                timeout: 30)
            let (data, response) = try await URLSession.shared.data(for: request)
            try CueServer.check(response)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                log.error("The server didn’t credit a purchase: \(String(decoding: data, as: UTF8.self), privacy: .public)")
                return
            }
            await transaction.finish()
            let reply = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            let test = Points.TestPoints(reply)
            Points.shared.testPoints = test
            // A pack's id ends in its points.
            if let credited = reply?["credited"] as? Int, let test,
               let pack = transaction.productID.split(separator: ".").last.flatMap({ Int($0) }), credited < pack {
                shortfall = Shortfall(credited: credited, limit: test.limit)
            }
        } catch {
            log.error("A purchase couldn’t reach the server: \(String(describing: error), privacy: .public)")
        }
    }
}
