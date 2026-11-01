import StoreKit
import StoreKitTest
import XCTest
@testable import Cue

/// Buying points in the simulator, from Xcode's StoreKit testing (Cue.storekit), through Cue's server running on the Mac
/// (`npm run dev` in server/, which takes Xcode's purchases as TestFlight's: free, and no more than the account's test
/// points). Before a run, clear the local server's earlier Xcode purchases and installs: StoreKit testing numbers its
/// transactions from 0 again, and the server would take them for ones it has credited.
@MainActor
final class PurchaseTests: XCTestCase {
    private var session: SKTestSession!

    override func setUp() async throws {
        UserDefaults.standard.set("http://127.0.0.1:8787", forKey: "serverURL")
        UserDefaults.standard.set(AIAccess.Mode.points.rawValue, forKey: "aiAccess")
        AIConsent.give()
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Cue.storekit")
        session = try SKTestSession(contentsOf: file)
        session.disableDialogs = true
        session.clearTransactions()
    }

    /// Each pack gives its points while the account's test points last, and tells when it gave fewer.
    func testPacksGiveNoMoreThanTheTestPoints() async throws {
        await Points.shared.refresh()
        var balance = try XCTUnwrap(Points.shared.balance)
        var left = try XCTUnwrap(Points.shared.testPoints).left
        for (id, pack) in [("com.chenye.cue.points.20", 20), ("com.chenye.cue.points.48", 48), ("com.chenye.cue.points.20", 20)] {
            PointStore.shared.shortfall = nil
            let product = try await product(id)
            let result = try await product.purchase(options: [.appAccountToken(CueAccount.id)])
            guard case .success(let verification) = result else { return XCTFail("\(id): \(result)") }
            await PointStore.shared.deliver(verification)
            let credited = min(pack, left)
            left -= credited
            balance += Double(credited)
            XCTAssertEqual(PointStore.shared.shortfall?.credited, credited < pack ? credited : nil, id)
            XCTAssertEqual(Points.shared.testPoints?.left, left, id)
            await Points.shared.refresh()
            XCTAssertEqual(Points.shared.balance, balance, id)
            let unfinished = try await unfinished()
            XCTAssertTrue(unfinished.isEmpty, "\(id) was left unfinished")
        }
    }

    /// TestFlight's install (here, StoreKit testing's) gets the account its test points once, with nothing bought.
    func testTestFlightInstallGetsItsPointsOnce() async throws {
        UserDefaults.standard.set(true, forKey: "testFlight")
        _ = try await product("com.chenye.cue.points.20")
        await PointStore.shared.claimTestPoints()
        XCTAssertTrue(PointStore.shared.testFlight)
        await Points.shared.refresh()
        let balance = try XCTUnwrap(Points.shared.balance)
        XCTAssertEqual(Points.shared.testPoints?.left, 0)
        await PointStore.shared.claimTestPoints()
        await Points.shared.refresh()
        XCTAssertEqual(Points.shared.balance, balance, "the points were given twice")
    }

    /// Keeps the store open to buy from by hand in the simulator: run alone, with TEST_RUNNER_STOREKIT_HOLD=<minutes>.
    func testHoldTheStoreOpen() async throws {
        guard let minutes = ProcessInfo.processInfo.environment["STOREKIT_HOLD"].flatMap(Double.init) else {
            throw XCTSkip("Only by hand, with TEST_RUNNER_STOREKIT_HOLD=<minutes>.")
        }
        session.disableDialogs = false
        try await Task.sleep(for: .seconds(minutes * 60))
    }

    /// A pack, once the test session's store has it: the session takes some seconds to set it up, and until then
    /// StoreKit asks the App Store, which has none for this app.
    private func product(_ id: String) async throws -> Product {
        for _ in 0..<30 {
            if let product = try await Product.products(for: [id]).first { return product }
            try await Task.sleep(for: .seconds(1))
        }
        throw XCTSkip("The test session’s store never had \(id).")
    }

    private func unfinished() async throws -> [Transaction] {
        var transactions: [Transaction] = []
        for await result in Transaction.unfinished { transactions.append(try result.payloadValue) }
        return transactions
    }
}
