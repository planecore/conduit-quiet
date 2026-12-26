import XCTest
@testable import Conduit

/// Lists, links and sides in a message.
@MainActor
final class QuietMessageTextTests: XCTestCase {
    private var before: Any?

    override func setUp() async throws {
        before = UserDefaults.standard.object(forKey: QuietPreference.key)
        UserDefaults.standard.set(true, forKey: QuietPreference.key)
    }

    override func tearDown() async throws {
        UserDefaults.standard.set(before, forKey: QuietPreference.key)
    }

    private func outline(_ text: String) -> [String] {
        MarkdownParser.parse(text).map {
            switch $0 {
            case .orderedList(let items, let start, let depth): "\(depth) \(start). \(items.joined(separator: " | "))"
            case .unorderedList(let items, let depth): "\(depth) - \(items.joined(separator: " | "))"
            default: "text"
            }
        }
    }

    func testBulletsWrittenFlushUnderANumberStandInsideIt() {
        XCTAssertEqual(outline("1. **ראשון:**\n- אחד\n- שניים\n2. **שני:** טקסט\n- שלושה"),
                       ["0 1. **ראשון:**", "1 - אחד | שניים", "0 2. **שני:** טקסט", "1 - שלושה"])
        XCTAssertEqual(outline("1. Design\n\n- Colors\n\n2. Settings"), ["0 1. Design", "1 - Colors", "0 2. Settings"])
        XCTAssertEqual(outline("1. Design:\n\n- Colors"), ["0 1. Design:", "1 - Colors"])
        XCTAssertEqual(outline("1. A\n- b\n  - c\n- d\n2. E"), ["0 1. A", "1 - b", "2 - c", "1 - d", "0 2. E"])
    }

    func testIndentedBulletsAndSeparateListsStayAsWritten() {
        XCTAssertEqual(outline("1. A\n   - b\n     - c\n2. D"), ["0 1. A", "1 - b", "2 - c", "0 2. D"])
        XCTAssertEqual(outline("1. A\n2. B\n\n- c\n- d"), ["0 1. A | B", "0 - c | d"])
        XCTAssertEqual(outline("- a\n- b\n\n1. C"), ["0 - a | b", "0 1. C"])
        XCTAssertEqual(outline("1. A\n- b\n\nWords\n\n- c"), ["0 1. A", "1 - b", "text", "0 - c"])
    }

    func testConduitsOwnInterfaceReadsMarkdownAsWritten() {
        UserDefaults.standard.set(false, forKey: QuietPreference.key)
        XCTAssertEqual(outline("1. A\n- b\n2. C"), ["0 1. A", "0 - b", "0 2. C"])
        XCTAssertNil(QuietLinkStyle.attributes(.link))
        XCTAssertEqual(QuietLinkStyle.color(.link), .link)
    }

    func testLinksTakeTheWordsColorOverADottedLine() {
        let link = QuietLinkStyle.attributes(.link)
        XCTAssertEqual(link?[.foregroundColor] as? UIColor, .label)
        XCTAssertEqual(link?[.underlineStyle] as? Int, NSUnderlineStyle([.single, .patternDot]).rawValue)
        XCTAssertEqual(QuietLinkStyle.attributes(.white)?[.foregroundColor] as? UIColor, .white)
    }

    func testTheFeedsLinksLookTheSame() throws {
        let text = QuietLinkStyle.styled(QuietFeedItem.words("[The full schedule](https://example.com) is out"))
        let link = try XCTUnwrap(text.runs.first { $0.link != nil })
        XCTAssertEqual(link.swiftUI.underlineStyle, QuietLinkStyle.line)
        XCTAssertNotNil(link.swiftUI.foregroundColor)
        XCTAssertNil(text.runs.first { $0.link == nil }?.swiftUI.underlineStyle)
    }

    func testEachParagraphStandsOnTheSideItReadsFrom() {
        let indented = NSMutableParagraphStyle()
        indented.headIndent = 20
        let text = NSMutableAttributedString(string: "1.\tאחד ועוד\nPlain words\nעוד", attributes: [.paragraphStyle: indented])
        QuietTextSide.settle(text)
        func style(_ at: Int) -> NSParagraphStyle? { text.attribute(.paragraphStyle, at: at, effectiveRange: nil) as? NSParagraphStyle }
        XCTAssertEqual(style(0)?.alignment, .right)
        XCTAssertEqual(style(0)?.baseWritingDirection, .rightToLeft)
        XCTAssertEqual(style(0)?.headIndent, 20)
        XCTAssertEqual(style(14)?.alignment, .natural)
        XCTAssertEqual(style(text.length - 1)?.alignment, .right)
    }

    func testANestedMarkerStartsUnderItsParentsFirstLetter() {
        let text = NSMutableAttributedString()
        for (marker, depth) in [("1.", 0), ("•", 1), ("9.", 2), ("10.", 2), ("•", 1), ("2.", 0)] {
            let (prefix, style) = MarkdownProseRun.listItemLayout(
                marker: marker, ordered: marker != "•", depth: depth, markerFont: .systemFont(ofSize: 17), markerColor: .label,
                lineSpacing: 0, chatTextSize: .default
            )
            let item = NSMutableAttributedString(attributedString: prefix)
            item.append(NSAttributedString(string: "words\n"))
            item.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: item.length))
            text.append(item)
        }
        QuietListIndent.align(text)
        var styles: [NSParagraphStyle] = []
        text.enumerateAttribute(QuietListIndent.depth, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            if value != nil, let style = text.attribute(.paragraphStyle, at: range.location, effectiveRange: nil) as? NSParagraphStyle { styles.append(style) }
        }
        XCTAssertEqual(styles.count, 6)
        XCTAssertEqual(styles[1].firstLineHeadIndent, styles[0].headIndent)
        XCTAssertEqual(styles[2].firstLineHeadIndent, styles[1].headIndent)
        XCTAssertEqual(styles[3].firstLineHeadIndent, styles[1].headIndent)
        XCTAssertEqual(styles[2].headIndent, styles[3].headIndent, "9. and 10. keep their words in line")
        XCTAssertEqual(styles[4], styles[1])
        XCTAssertEqual(styles[5].headIndent, styles[0].headIndent)
    }

    func testATabFromTheRightCountsFromTheLinesStart() {
        let style = NSMutableParagraphStyle()
        style.firstLineHeadIndent = 9
        style.tabStops = [NSTextTab(textAlignment: .natural, location: 33)]
        let text = NSMutableAttributedString(string: "1.\tאחד", attributes: [.paragraphStyle: style])
        QuietTextSide.settle(text)
        let sided = text.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle
        XCTAssertEqual(sided?.tabStops.map(\.location), [24])
    }

    /// A selection dragged across blocks asks where it is on every move.
    func testAskingWhereASelectionStandsKeepsTheLayout() throws {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 400))
        let view = UITextView(frame: CGRect(x: 0, y: 0, width: 300, height: 300))
        view.isEditable = false
        view.isScrollEnabled = false
        view.textContainerInset = .zero
        view.font = .systemFont(ofSize: 17)
        view.text = "Hello there\nטקסט לדוגמה"
        window.addSubview(view)
        window.isHidden = false
        view.layoutIfNeeded()
        XCTAssertNotNil(view.textLayoutManager)
        for offset in [0, 5, 11, 12, 17, 22] {
            let caret = try XCTUnwrap(QuietSelectionGeometry.caret(at: offset, in: view))
            XCTAssertEqual(QuietSelectionGeometry.offset(at: CGPoint(x: caret.minX, y: caret.midY), in: view), offset)
        }
        XCTAssertNotNil(view.textLayoutManager, "still the layout it was drawn with")
        window.isHidden = true
    }
}
