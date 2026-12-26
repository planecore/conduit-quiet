#if DEBUG
import UIKit

/// `-QUIET_UI_TEST_STREAM 1`: a long turn comes in as Hermes sends one, with a
/// thought, words between tools and a reply longer than the screen, and each
/// time a row on screen moved is logged with what moved it.
@MainActor
final class QuietStreamSample: NSObject {
    static let shared = QuietStreamSample()
    static var isOn: Bool { UserDefaults.standard.integer(forKey: "QUIET_UI_TEST_STREAM") > 0 }

    private var link: CADisplayLink?
    private var places: [String: CGFloat] = [:]
    private weak var list: UICollectionView?

    func run(_ appState: AppState) async {
        guard Self.isOn, link == nil else { return }
        try? await Task.sleep(for: .seconds(5))
        let link = CADisplayLink(target: self, selector: #selector(tick))
        link.add(to: .main, forMode: .common)
        self.link = link
        for turn in 1...max(1, UserDefaults.standard.integer(forKey: "QUIET_UI_TEST_STREAM")) {
            await play(turn, in: appState)
            try? await Task.sleep(for: .seconds(4))
        }
        NSLog("QUIET-STREAM done")
    }

    private func play(_ turn: Int, in appState: AppState) async {
        guard let id = appState.activeSessionId else { return }
        func say(_ name: String) { NSLog("QUIET-STREAM == \(name)") }
        func stream(_ text: String) async {
            var rest = Substring(text)
            while !rest.isEmpty {
                let piece = rest.prefix(24)
                rest = rest.dropFirst(24)
                appState.handleStreamEvent(.messageDelta(sessionId: id, text: String(piece)))
                try? await Task.sleep(for: .milliseconds(40))
            }
        }
        func tool(_ name: String, _ key: String) async {
            say("tool \(name)")
            appState.handleStreamEvent(.toolStart(sessionId: id, toolName: name, toolInput: "{\"query\":\"ferries\"}", toolID: key))
            try? await Task.sleep(for: .milliseconds(1_500))
            appState.handleStreamEvent(.toolComplete(sessionId: id, toolName: name, toolOutput: "Found 3", toolID: key))
        }
        say("turn \(turn)")
        _ = await appState.submitComposer(text: "Plan Orkney, day \(turn), in detail")
        appState.handleStreamEvent(.messageStart(sessionId: id))
        for _ in 0..<12 {
            appState.handleStreamEvent(.reasoningDelta(sessionId: id, text: "They want the long one. "))
            try? await Task.sleep(for: .milliseconds(80))
        }
        say("note")
        await stream(Self.note)
        await tool("web_search", "x\(turn)-1")
        await tool("terminal", "x\(turn)-2")
        say("second note")
        await stream(Self.note)
        await tool("calendar", "x\(turn)-3")
        say("reply")
        let reply = (1...9).map { Self.section($0, turn: turn) }.joined(separator: "\n\n")
        await stream(reply)
        say("complete")
        appState.handleStreamEvent(.messageComplete(sessionId: id, messageId: nil, content: reply, reasoning: nil))
        appState.handleStreamEvent(.sessionBusy(sessionId: id, busy: false))
        try? await Task.sleep(for: .seconds(2))
        say("review")
        appState.handleStreamEvent(.reviewSummary(sessionId: id, activity: ReviewActivity(summary: "Remembered that you never want seafoam")))
    }

    private static let note = (1...7).map {
        "Looking at part \($0) first, because it decides which ferry is worth catching, and whether the bike comes along."
    }.joined(separator: "\n\n")

    private static func section(_ part: Int, turn: Int) -> String {
        """
        ## Part \(part) of \(turn)

        Take the early ferry and sit on the left, where the cliffs are. It's a slow crossing with plenty to look at, so bring the flask, a second jumper and an opinion about puffins.

        | Stop | Where |
        |---|---|
        | \(part) | The pier |
        | \(part + 1) | The standing stones |

        1. Fill the big flask
        2. Be at the pier by **8:15**
        """
    }

    @objc private func tick(_ link: CADisplayLink) {
        for entry in ChatViewportTrace.shared.entries.suffix(40) where entry.time > last {
            last = entry.time
            if entry.text.hasPrefix("write") || entry.text.contains("mode") || entry.text.contains("ropped") {
                NSLog("QUIET-STREAM    %@", entry.text)
            }
        }
        if list?.window == nil { list = Self.transcript() }
        guard let list else { return }
        var now: [String: CGFloat] = [:]
        for case let cell as TranscriptCell in list.visibleCells {
            if let id = cell.hostedRowID { now[id] = cell.frame.minY - list.contentOffset.y }
        }
        let moves = now.compactMap { id, y in places[id].map { (id, y - $0) } }
        let isTouched = list.isTracking || list.isDragging || list.isDecelerating
        if let move = moves.max(by: { abs($0.1) < abs($1.1) }), abs(move.1) > (isTouched ? 250 : 60) {
            NSLog("QUIET-STREAM MOVED %.0f row %@ touched %d offset %.0f of %.0f", move.1, String(move.0.suffix(14)),
                  isTouched ? 1 : 0, list.contentOffset.y, list.contentSize.height)
        } else if moves.isEmpty, !places.isEmpty, !now.isEmpty {
            NSLog("QUIET-STREAM NO ROW LEFT touched %d offset %.0f of %.0f", isTouched ? 1 : 0, list.contentOffset.y, list.contentSize.height)
        }
        places = now
    }

    private var last: CFAbsoluteTime = CFAbsoluteTimeGetCurrent()

    private static func transcript() -> UICollectionView? {
        func look(_ view: UIView) -> UICollectionView? {
            if let list = view as? TranscriptCollectionView { return list }
            for child in view.subviews { if let found = look(child) { return found } }
            return nil
        }
        return UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.compactMap(look).first
    }
}
#endif
