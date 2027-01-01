import AppKit
import XCTest

/// Quick Chat's real panel: what its field and its answer show, and what it
/// tells the app, with whose words. It stands on a made-up display, clear as
/// air, and never takes the Mac's keys or its pointer.
@MainActor
final class QuickPanelTests: XCTestCase {
    private var told: [QuietKitEvent] = []
    private var displays = [(frame: CGRect(x: 0, y: 0, width: 1600, height: 1000), visible: CGRect(x: 0, y: 60, width: 1600, height: 900))]
    private lazy var panel = QuickPanel(stage: .init(displays: { [unowned self] in self.displays },
                                                     pointer: { CGPoint(x: 800, y: 500) }, isSeen: false)) { [unowned self] in self.told.append($0) }

    private let site = UUID()
    private lazy var juniper = QuietKitOwner(dashboard: site, bot: "default")
    private lazy var atlas = QuietKitOwner(dashboard: site, bot: "research")

    override func tearDown() async throws {
        panel.close()
        XCTAssertFalse(NSApp.isActive)
    }

    private func state(_ owner: QuietKitOwner, draft: String = "", revision: Int = 0) -> QuietKitQuick {
        QuietKitQuick(bots: [.init(id: "default", name: "Juniper"), .init(id: "research", name: "Atlas")], owner: owner,
                      draft: draft, draftRevision: revision)
    }

    private var acts: [QuietKitQuickAct] { told.compactMap { if case .quick(let act, _) = $0 { act } else { nil } } }
    private var lastOwner: QuietKitOwner? { told.reversed().lazy.compactMap { if case .quick(_, let owner) = $0 { owner } else { nil } }.first }

    /// As if typed.
    private func type(_ text: String) {
        panel.field.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
    }

    private func pressReturn() { _ = panel.textView(panel.field, doCommandBy: #selector(NSResponder.insertNewline(_:))) }

    private func press(_ key: Int, _ characters: String) {
        guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: 0, context: nil,
                                           characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: UInt16(key))
        else { return XCTFail("no event") }
        XCTAssertTrue(panel.took(event))
    }

    func testTheFieldTurnsToTheWordsOfWhomThePanelIsWith() {
        panel.show(state(juniper, draft: "Kept for Juniper"))
        panel.open()
        XCTAssertEqual(panel.field.string, "Kept for Juniper")
        type(", more")
        XCTAssertEqual(acts.last, .draft("Kept for Juniper, more"))
        // The app echoes an older draft: the typist's stands.
        panel.show(state(juniper, draft: "Kept for Juniper"))
        XCTAssertEqual(panel.field.string, "Kept for Juniper, more")
        // The bot went, or the Hermes changed, with no new revision.
        panel.show(state(atlas))
        XCTAssertEqual(panel.field.string, "")
        panel.field.undoManager?.undo()
        XCTAssertEqual(panel.field.string, "", "undo doesn't bring them back either")
        let elsewhere = QuietKitOwner(dashboard: UUID(), bot: "research")
        type("For Atlas")
        panel.show(state(elsewhere))
        XCTAssertEqual(panel.field.string, "")
    }

    func testWhatIsHalfWrittenWithAnInputMethodDoesntCrossEither() {
        panel.show(state(juniper))
        panel.open()
        panel.field.setMarkedText("にほ", selectedRange: NSRange(location: 2, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertTrue(panel.field.hasMarkedText())
        panel.show(state(atlas, draft: "For Atlas"))
        XCTAssertFalse(panel.field.hasMarkedText())
        XCTAssertEqual(panel.field.string, "For Atlas")
    }

    func testReturnSaysWhoseTheWordsAre() {
        panel.show(state(juniper))
        panel.open()
        type("Hello")
        pressReturn()
        XCTAssertEqual(acts.last, .send("Hello"))
        XCTAssertEqual(lastOwner, juniper)
    }

    /// The app answers the opening at once, and the panel is drawn after it.
    func testItOpensWithTheWordsOfWhomItIsWithNow() {
        let answering = Answering(state(atlas, draft: "For Atlas"))
        let panel = QuickPanel(stage: .init(displays: { self.displays }, pointer: { .zero }, isSeen: false)) { answering.hear($0) }
        answering.panel = panel
        panel.show(state(juniper, draft: "For Juniper"))
        panel.open()
        XCTAssertEqual(panel.field.string, "For Atlas")
        XCTAssertEqual(answering.wasVisible, false, "before it is on screen")
        panel.close()
    }

    @MainActor
    private final class Answering {
        let next: QuietKitQuick
        weak var panel: QuickPanel?
        private(set) var wasVisible: Bool?
        init(_ next: QuietKitQuick) { self.next = next }
        func hear(_ event: QuietKitEvent) {
            guard case .quickOpened = event else { return }
            wasVisible = panel?.isOpen
            panel?.show(next)
        }
    }

    func testCommandNIsAlwaysANewChat() {
        for isSide in [false, true] {
            var next = state(juniper)
            next.isSide = isSide
            next.isSideMade = isSide
            panel.show(next)
            panel.open()
            press(45, "n")
            XCTAssertEqual(acts.last, .pickSide(true))
        }
    }

    /// The panel steps aside while a picture is taken, and the answer goes
    /// on meanwhile.
    func testTheWholeAnswerIsThereWhenThePanelComesBack() {
        var next = state(juniper)
        next.question = "How long?"
        next.answer = "The kiln needs"
        next.isWorking = true
        panel.show(next)
        panel.open()
        XCTAssertEqual(panel.answer.string, "The kiln needs")
        let height = panel.window?.frame.height ?? 0
        panel.window?.orderOut(nil)
        next.answer = "The kiln needs eleven hours.\n\nThen crack the lid and wait a while longer."
        next.isWorking = false
        panel.show(next)
        panel.comeBack()
        XCTAssertTrue(panel.answer.string.contains("wait a while longer"), panel.answer.string)
        XCTAssertGreaterThan(panel.window?.frame.height ?? 0, height)
    }

    func testItStaysWholeWhenItsDisplayChanges() throws {
        panel.show(state(juniper))
        panel.open()
        let window = try XCTUnwrap(panel.window)
        XCTAssertEqual(window.frame.midX, 800, accuracy: 1)
        displays = [(CGRect(x: 0, y: 0, width: 1000, height: 600), CGRect(x: 0, y: 40, width: 1000, height: 530))]
        NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: nil)
        XCTAssertEqual(window.frame.midX, 500, accuracy: 1)
        XCTAssertTrue(displays[0].visible.contains(window.frame), "\(window.frame)")
    }

    // MARK: Files on their way

    func testAFileStillBeingWrittenIsCountedUntilItIsHere() {
        var heard: [QuietKitQuickAct] = []
        let arrivals = PastedFiles.Arrivals { heard.append($0) }
        arrivals.expect(2)
        arrivals.came(URL(fileURLWithPath: "/tmp/one.jpg"))
        XCTAssertEqual(heard, [.reading(2), .attach([.init(path: "/tmp/one.jpg", name: "one.jpg", isCopy: true)]), .reading(-1)])
        arrivals.came(nil)
        XCTAssertEqual(Array(heard.suffix(2)), [.unreadable, .reading(-1)])
        let count = heard.count
        arrivals.giveUp()
        XCTAssertEqual(heard.count, count, "both were settled")
    }

    func testAFileThatNeverComesIsGivenUp() {
        var heard: [QuietKitQuickAct] = []
        let arrivals = PastedFiles.Arrivals { heard.append($0) }
        arrivals.expect(2)
        arrivals.came(URL(fileURLWithPath: "/tmp/one.jpg"))
        arrivals.giveUp()
        XCTAssertEqual(Array(heard.suffix(2)), [.unreadable, .reading(-1)])
        arrivals.came(URL(fileURLWithPath: "/tmp/two.jpg"))
        XCTAssertEqual(heard.last, .attach([.init(path: "/tmp/two.jpg", name: "two.jpg", isCopy: true)]), "late, and still wanted")
    }
}
