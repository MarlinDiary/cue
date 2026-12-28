import StoreKit
import StoreKitTest
import XCTest
@testable import Cue

/// Buying points in the simulator, from Xcode's StoreKit testing (Cue.storekit), through Cue's server running on the Mac
/// (`npm run dev` in server/, which takes Xcode's purchases as TestFlight's: they cost nothing, and give an account 500
/// points a day at most). Before each run, clear the local server's earlier Xcode purchases and installs, or give it a new
/// database (`--persist-to`): StoreKit testing numbers its transactions from 0 again, and the server would take them for
/// ones it has credited.
@MainActor
final class PurchaseTests: XCTestCase {
    private var session: SKTestSession!
    private let server = "http://127.0.0.1:8787"

    override func setUp() async throws {
        // The app's own look at the balance, as it was launched, first: asked for meanwhile, another would be the same one.
        await Points.shared.refresh()
        UserDefaults.standard.set(server, forKey: "serverURL")
        UserDefaults.standard.set(AIAccess.Mode.points.rawValue, forKey: "aiAccess")
        CueAccount.forget()
        agree()
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Cue.storekit")
        session = try SKTestSession(contentsOf: file)
        session.disableDialogs = true
        session.clearTransactions()
    }

    /// Each pack gives all its points; beyond the day's 500, a pack that costs nothing is put off, told, and kept to be
    /// sent again.
    func testPacksGiveTheirPoints() async throws {
        await Points.shared.refresh()
        var balance = try XCTUnwrap(Points.shared.balance)
        for pack in [20, 48, 120, 240] {
            try await buy(pack)
            balance += Double(pack)
            XCTAssertNil(PointStore.shared.delay, "\(pack)")
            await Points.shared.refresh()
            XCTAssertEqual(Points.shared.balance, balance, "\(pack)")
            let left = try await unfinished()
            XCTAssertTrue(left.isEmpty, "\(pack) was left unfinished")
        }
        try await buy(120)
        let delay = try XCTUnwrap(PointStore.shared.delay)
        XCTAssertTrue(delay.contains("tomorrow"), delay)
        await Points.shared.refresh()
        XCTAssertEqual(Points.shared.balance, balance)
        let left = try await unfinished()
        XCTAssertEqual(left.count, 1)
    }

    /// A pack bought while the server can't be reached is told, and comes with the next look at the balance.
    func testPackComesOnceTheServerCanBeReached() async throws {
        await Points.shared.refresh()
        let balance = try XCTUnwrap(Points.shared.balance)
        UserDefaults.standard.set("http://127.0.0.1:9", forKey: "serverURL")
        try await buy(48)
        let delay = try XCTUnwrap(PointStore.shared.delay)
        XCTAssertTrue(delay.contains("went through"), delay)
        UserDefaults.standard.set(server, forKey: "serverURL")
        await Points.shared.refresh()
        XCTAssertEqual(Points.shared.balance, balance + 48)
        let left = try await unfinished()
        XCTAssertTrue(left.isEmpty)
    }

    /// Deleting the account takes it from the device and asks for AI's agreement anew; nothing makes another until then,
    /// and a pack that was still to be credited goes to that one.
    func testDeletedAccountIsMadeAnewOnlyWithAI() async throws {
        await Points.shared.refresh()
        try await buy(20)
        UserDefaults.standard.set("http://127.0.0.1:9", forKey: "serverURL")
        try await buy(48)
        do {
            try await Points.shared.deleteAccount()
            XCTFail("deleted without the server")
        } catch {
            XCTAssertTrue(CueAccount.exists)
            XCTAssertTrue(AIConsent.given)
        }
        UserDefaults.standard.set(server, forKey: "serverURL")
        let old = CueAccount.id
        try await Points.shared.deleteAccount()
        XCTAssertFalse(CueAccount.exists)
        XCTAssertFalse(AIConsent.given)
        XCTAssertNil(Points.shared.balance)
        await Points.shared.refresh()
        XCTAssertFalse(CueAccount.exists)
        XCTAssertNil(Points.shared.balance)

        agree()
        XCTAssertNotEqual(CueAccount.id, old)
        await Points.shared.refresh()
        XCTAssertEqual(Points.shared.balance, 48)
        let left = try await unfinished()
        XCTAssertTrue(left.isEmpty)
    }

    /// An account made on another of the user's devices before the two had heard of each other, as iCloud Keychain brings
    /// it: what is in it goes to the one that is kept, the same on both devices, and it goes from the keychain.
    func testAnotherDevicesAccountIsJoined() async throws {
        await Points.shared.refresh()
        try await buy(20)
        let here = CueAccount.id
        let there = try await otherDevicesAccount(points: 48)
        XCTAssertEqual(CueAccount.others.count, 1)

        // Out of reach, neither goes.
        UserDefaults.standard.set("http://127.0.0.1:9", forKey: "serverURL")
        await Points.shared.refresh()
        XCTAssertEqual(CueAccount.others.count, 1)

        UserDefaults.standard.set(server, forKey: "serverURL")
        await Points.shared.refresh()
        XCTAssertEqual(Points.shared.balance, 68)
        XCTAssertTrue(CueAccount.others.isEmpty)
        XCTAssertEqual(CueAccount.id.uuidString, min(here.uuidString, there.uuidString))
        await Points.shared.refresh()
        XCTAssertEqual(Points.shared.balance, 68, "joined twice")

        // Deleting the account leaves none of them behind.
        let late = try await otherDevicesAccount(points: 20)
        try await Points.shared.deleteAccount()
        XCTAssertFalse(CueAccount.exists)
        let left = try await ask("GET", "v1/account", as: late)
        XCTAssertEqual(left["points"] as? Double, 0)
    }

    /// An install gives its free points once (StoreKit testing's as many as TestFlight's: 50), and to no other account.
    func testInstallGivesItsPointsOnce() async throws {
        UserDefaults.standard.set(true, forKey: "freePoints")
        defer { UserDefaults.standard.removeObject(forKey: "freePoints") }
        _ = try await product(20)
        await Points.shared.refresh()
        XCTAssertEqual(Points.shared.balance, 50)
        await PointStore.shared.claimFreePoints()
        await Points.shared.refresh()
        XCTAssertEqual(Points.shared.balance, 50, "the points were given twice")
    }

    /// Keeps the store open to buy from by hand in the simulator: run alone, with TEST_RUNNER_STOREKIT_HOLD=<minutes>.
    func testHoldTheStoreOpen() async throws {
        guard let minutes = ProcessInfo.processInfo.environment["STOREKIT_HOLD"].flatMap(Double.init) else {
            throw XCTSkip("Only by hand, with TEST_RUNNER_STOREKIT_HOLD=<minutes>.")
        }
        session.disableDialogs = false
        try await Task.sleep(for: .seconds(minutes * 60))
    }

    /// An account of the user's made on another device, with points in it, as iCloud Keychain brings it to this one.
    private func otherDevicesAccount(points: Int) async throws -> UUID {
        let id = UUID()
        _ = try await ask("POST", "v1/dev/grant", as: id, ["points": points])
        XCTAssertEqual(SecItemAdd([
            kSecClass: kSecClassGenericPassword, kSecAttrService: "com.chenye.cue.account",
            kSecAttrAccount: id.uuidString, kSecAttrSynchronizable: true, kSecValueData: Data(secret.utf8),
        ] as CFDictionary, nil), errSecSuccess)
        return id
    }

    /// Asks the server as the other device would.
    private func ask(_ method: String, _ path: String, as id: UUID, _ body: [String: Any]? = nil) async throws -> [String: Any] {
        var request = URLRequest(url: URL(string: "\(server)/\(path)")!)
        request.httpMethod = method
        request.setValue("Bearer \(id.uuidString.lowercased()).\(secret)", forHTTPHeaderField: "Authorization")
        request.httpBody = try body.map { try JSONSerialization.data(withJSONObject: $0) }
        let (data, response) = try await URLSession.shared.data(for: request)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200, path)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private let secret = String(repeating: "s", count: 43)

    /// AI agreed to, as in `AIConsentView`.
    private func agree() {
        AIConsent.give()
        CueAccount.open()
    }

    /// Buys a pack as its button does.
    private func buy(_ pack: Int) async throws {
        PointStore.shared.delay = nil
        let result = try await product(pack).purchase(options: [.appAccountToken(CueAccount.id)])
        guard case .success(let verification) = result else { return XCTFail("\(pack): \(result)") }
        await PointStore.shared.bought(verification)
    }

    /// A pack, once the test session's store has it: the session takes some seconds to set it up, and until then
    /// StoreKit asks the App Store, which has none for this app.
    private func product(_ pack: Int) async throws -> Product {
        let id = "com.chenye.cue.points.\(pack)"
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
