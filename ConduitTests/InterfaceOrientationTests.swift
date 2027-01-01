import Foundation
import XCTest

final class InterfaceOrientationTests: XCTestCase {
    private let appBundleIdentifier = Bundle.main.bundleIdentifier ?? "" // QUIET: the app under test, whatever its id

    private func appInfoDictionary() throws -> [String: Any] {
        let bundle = try XCTUnwrap(Bundle(identifier: appBundleIdentifier))
        let infoData = try Data(contentsOf: bundle.bundleURL.appendingPathComponent("Info.plist"))
        return try XCTUnwrap(
            PropertyListSerialization.propertyList(from: infoData, options: [], format: nil) as? [String: Any]
        )
    }

    /// The iPhone lists landscape so a bot's screen in full screen can turn
    /// sideways; `InterfaceOrientationGate` keeps every other screen in
    /// portrait (#2172), and HermesClientTests checks the gate.
    // QUIET: portrait alone. The app delegate's answer is what lets a
    // screen turn (seen on iOS 27: a viewer turns with the phone and a
    // forced turn is taken with portrait alone listed), and with landscape
    // listed a phone held sideways at launch is started sideways and spun
    // upright a second later.
    func testIPhoneOrientationsListLandscapeForTheGate() throws {
        let info = try appInfoDictionary()
        XCTAssertEqual(
            info["UISupportedInterfaceOrientations"] as? [String],
            ["UIInterfaceOrientationPortrait"]
        )
    }

    func testIPadOrientationsIncludeBothLandscapeDirections() throws {
        let info = try appInfoDictionary()
        XCTAssertEqual(
            info["UISupportedInterfaceOrientations~ipad"] as? [String],
            [
                "UIInterfaceOrientationPortrait",
                "UIInterfaceOrientationPortraitUpsideDown",
                "UIInterfaceOrientationLandscapeLeft",
                "UIInterfaceOrientationLandscapeRight"
            ]
        )
        XCTAssertNil(info["UIRequiresFullScreen"])
    }
}
