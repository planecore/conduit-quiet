import XCTest
@testable import Conduit

@MainActor
final class QuietFieldFadeTests: XCTestCase {
    override func setUp() async throws { UserDefaults.standard.set(true, forKey: QuietPreference.key) }
    override func tearDown() async throws { UserDefaults.standard.removeObject(forKey: QuietPreference.key) }

    /// The mask is the field's own and goes along as its lines scroll.
    func testTheFadeStaysAtTheFieldsEdgesAsItScrolls() throws {
        let field = ImagePasteTextView(frame: CGRect(x: 0, y: 0, width: 240, height: 160))
        field.text = (1...30).map { "Line \($0)" }.joined(separator: "\n")
        field.layoutIfNeeded()
        field.contentOffset.y = 200
        field.setNeedsLayout()
        field.layoutIfNeeded()
        let mask = try XCTUnwrap(field.layer.mask as? CAGradientLayer)
        XCTAssertEqual(mask.frame, field.bounds)
        XCTAssertEqual(mask.frame.minY, 200)
        XCTAssertEqual(try XCTUnwrap(mask.locations?[1]).doubleValue, 7.0 / 160, accuracy: 0.001)
    }

    func testUpstreamsFieldHasNone() {
        UserDefaults.standard.set(false, forKey: QuietPreference.key)
        let field = ImagePasteTextView(frame: CGRect(x: 0, y: 0, width: 240, height: 160))
        field.layoutIfNeeded()
        XCTAssertNil(field.layer.mask)
    }
}
