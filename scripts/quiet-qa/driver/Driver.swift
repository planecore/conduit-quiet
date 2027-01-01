import XCTest

/// A UI test that never ends: it does what a file tells it, so a shell can
/// drive an app that is signed in to a real Hermes (qa.sh do).
final class Driver: XCTestCase {
    @MainActor
    func testDrive() throws {
        continueAfterFailure = true
        let folder = NSTemporaryDirectory()
        var app = XCUIApplication(bundleIdentifier: ProcessInfo.processInfo.environment["QA_APP"] ?? "com.matan.quiet")

        func at(_ x: Double, _ y: Double) -> XCUICoordinate {
            // From a button, not from the app: on a folded Duo the app's own corner isn't the screen's.
            let anchor = app.buttons.firstMatch, frame = anchor.frame
            return anchor.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x - frame.minX, dy: y - frame.minY))
        }
        func find(_ label: String) -> XCUIElement? {
            let screen = app.frame
            return app.descendants(matching: .any)
                .matching(NSPredicate(format: "label == %@ OR identifier == %@ OR value == %@", label, label, label))
                .allElementsBoundByIndex.first { screen.contains(CGPoint(x: $0.frame.midX, y: $0.frame.midY)) && $0.frame.width > 0 }
        }
        func move(_ v: [Double], hold: Double, seconds: Double) {
            let length = ((v[2] - v[0]) * (v[2] - v[0]) + (v[3] - v[1]) * (v[3] - v[1])).squareRoot()
            at(v[0], v[1]).press(forDuration: hold, thenDragTo: at(v[2], v[3]),
                                 withVelocity: XCUIGestureVelocity(rawValue: max(50, length / seconds)), thenHoldForDuration: 0)
        }
        func run(_ line: String) -> String {
            let parts = line.split(separator: " ", maxSplits: 1).map(String.init)
            let rest = parts.count > 1 ? parts[1] : "", v = rest.split(separator: " ").compactMap { Double($0) }
            switch parts[0] {
            case "tap" where v.count == 2: at(v[0], v[1]).tap()
            case "press" where v.count == 3: at(v[0], v[1]).press(forDuration: v[2])
            case "drag" where v.count >= 4: move(v, hold: v.count > 5 ? v[5] : 0.05, seconds: v.count > 4 ? v[4] : 0.4)
            case "flick" where v.count >= 4: move(v, hold: 0.02, seconds: 0.15)
            case "tapel": guard let found = find(rest) else { return "not found" }; found.tap(); return "\(found.frame)"
            case "pressel": guard let found = find(rest) else { return "not found" }; found.press(forDuration: 1)
            case "el": return find(rest).map { "\($0.frame) hittable \($0.isHittable)" } ?? "not found"
            // \\n in the words is a line break.
            case "type": app.typeText(rest.replacingOccurrences(of: "\\n", with: "\n"))
            case "sleep" where v.count == 1: Thread.sleep(forTimeInterval: v[0])
            case "state": return "state \(app.state.rawValue) frame \(app.frame)"
            case "tree": return app.debugDescription
            case "app": app = XCUIApplication(bundleIdentifier: rest)
            case "launch": app.launch()
            case "terminate": app.terminate()
            case "home": XCUIDevice.shared.press(.home)
            case "upright": XCUIDevice.shared.orientation = .portrait
            case "sideways": XCUIDevice.shared.orientation = .landscapeLeft
            // A Duo's: 0 is folded, 3.14159 open.
            case "hinge" where v.count == 1: XCUIDevice.shared.hinge?.angle = v[0]
            default: return "unknown: \(line)"
            }
            return "ok"
        }

        while true {
            Thread.sleep(forTimeInterval: 0.03)
            guard let asked = try? String(contentsOfFile: folder + "ask", encoding: .utf8) else { continue }
            try? FileManager.default.removeItem(atPath: folder + "ask")
            if asked.hasPrefix("end") { return }
            let answers = asked.components(separatedBy: "\n").filter { !$0.isEmpty }.map(run)
            try? answers.joined(separator: "\n").write(toFile: folder + "answer", atomically: true, encoding: .utf8)
        }
    }
}
