import SwiftData
import XCTest
@testable import Cue

/// What sets the App Store's version apart (`AIAccess.takesOwnKey`), and what is sent when something is reported.
@MainActor
final class StoreVersionTests: XCTestCase {
    private let defaults = UserDefaults.standard
    private var before: (access: String?, consent: Bool)!

    override func setUp() async throws { before = (defaults.string(forKey: "aiAccess"), AIConsent.given) }

    override func tearDown() async throws {
        defaults.removeObject(forKey: "storeBuild")
        defaults.set(before.access, forKey: "aiAccess")
        before.consent ? AIConsent.give() : AIConsent.withdraw()
    }

    /// Set to the user's own key by an earlier version, the App Store's goes by points all the same; the setting is left
    /// as it was.
    func testStoreVersionGoesByPoints() {
        AIAccess.mode = .ownKey
        XCTAssertTrue(AIAccess.takesOwnKey)
        XCTAssertEqual(AIAccess.mode, .ownKey)
        defaults.set(true, forKey: "storeBuild")
        XCTAssertFalse(AIAccess.takesOwnKey)
        XCTAssertEqual(AIAccess.mode, .points)
        XCTAssertEqual(AIAccess.current, .points)
        defaults.removeObject(forKey: "storeBuild")
        XCTAssertEqual(AIAccess.mode, .ownKey)
    }

    /// With the points account deleted, nothing goes to AI before it is agreed to again.
    func testNothingIsSentOnceAgreementIsWithdrawn() {
        defaults.set(true, forKey: "storeBuild")
        AIConsent.give()
        XCTAssertNoThrow(try AIAccess.require())
        AIConsent.withdraw()
        XCTAssertEqual(AIGate.check(needing: Points.newWord), .consent)
        XCTAssertThrowsError(try AIAccess.require()) { error in
            guard case AIError.needsConsent = error else { return XCTFail("\(error)") }
        }
    }

    /// With too few points left, what is typed waits in the field, with the points to be bought over it: known, so that it
    /// goes on once they are, and nothing else in the field does (`AIGateSheet.goOn`).
    func testWordWaitsForPoints() throws {
        defaults.set(true, forKey: "storeBuild")
        AIConsent.give()
        let balance = Points.shared.balance
        defer { Points.shared.balance = balance }
        Points.shared.balance = 0.1
        let schema = Schema([Word.self, Conversation.self, Voice.self, ReviewDay.self])
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(
            schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        let adding = WallAdding()
        XCTAssertFalse(adding.waitsInField)
        XCTAssertFalse(adding.submit("petrichor", words: [], in: container.mainContext))
        XCTAssertEqual(adding.gate, .points)
        XCTAssertTrue(adding.waitsInField)
        XCTAssertEqual(try container.mainContext.fetchCount(FetchDescriptor<Word>()), 0)
    }

    /// Every sample picture reported fits in what the server takes (240 KB, in base64 and with its word and idea).
    func testReportedPicturesAreSmall() async throws {
        let pictures = try XCTUnwrap(Bundle.main.urls(forResourcesWithExtension: "png", subdirectory: nil))
            .filter { $0.lastPathComponent.hasPrefix("sample-") }
        XCTAssertGreaterThan(pictures.count, 5)
        for url in pictures {
            let picture = try Data(contentsOf: url)
            let small = await Reports.small(picture)
            let count = try XCTUnwrap(small).base64EncodedString().count
            XCTAssertLessThan(count, 150_000, url.lastPathComponent)
            XCTAssertGreaterThan(count, 5_000, url.lastPathComponent)
        }
    }
}
