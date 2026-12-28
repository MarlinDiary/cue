import XCTest
@testable import Cue

/// Every icon the picker offers is in the app, with its picture: a name left out of the target's list of alternate icons
/// builds all the same, and only fails once it is picked.
@MainActor
final class AppIconTests: XCTestCase {
    func testEveryChoiceIsInTheApp() throws {
        let icons = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "CFBundleIcons") as? [String: Any])
        let alternates = try XCTUnwrap(icons["CFBundleAlternateIcons"] as? [String: Any])
        for choice in AppIconChoice.allCases {
            if let name = choice.alternateName { XCTAssertNotNil(alternates[name], name) }
            XCTAssertNotNil(UIImage(named: choice.previewName), choice.previewName)
        }
        XCTAssertEqual(alternates.count, AppIconChoice.allCases.count - 1)
    }
}
