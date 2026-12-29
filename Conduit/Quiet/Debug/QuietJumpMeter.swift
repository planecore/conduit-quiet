#if DEBUG
import UIKit

/// `-QUIET_UI_TEST_JUMPS 1`: opens a long chat, the main one and the long one
/// again, and logs each time the transcript moved in the seconds after.
@MainActor
final class QuietJumpMeter: NSObject {
    static let shared = QuietJumpMeter()
    static var isOn: Bool { UserDefaults.standard.bool(forKey: "QUIET_UI_TEST_JUMPS") }

    private var link: CADisplayLink?
    private var began: CFTimeInterval = 0
    private var last: CFTimeInterval = 0
    private var gaps: [Double] = []
    /// The main thread's own waits: a frame can be late with it free.
    private var clock: Timer?
    private var beat: CFTimeInterval = 0
    private var stalls: [Double] = []
    private var seen = ""
    private weak var list: UICollectionView?

    func run(_ appState: AppState) async {
        guard Self.isOn, link == nil else { return }
        try? await Task.sleep(for: .seconds(6))
        // The first few of these write down their callers, which takes longer
        // than drawing the rows.
        for _ in 0..<8 { TranscriptPerf.note(.settledMarkdownBody, context: "") }
        for id in [QuietUITestFixture.longChat, "quiet-side-2", QuietUITestFixture.longChat] {
            guard let chat = appState.sessions.first(where: { $0.id == id }) else { continue }
            NSLog("QUIET-JUMP open %@", id)
            watch()
            appState.openListedSession(chat)
            try? await Task.sleep(for: .seconds(4))
            link?.invalidate()
            link = nil
            clock?.invalidate()
            for (name, waits) in [("frames", gaps), ("main thread", stalls)] {
                let long = waits.filter { $0 > 34 }.map { String(format: "%.0f", $0) }
                NSLog("QUIET-JUMP %@ waits over 34 ms: %@", name, long.joined(separator: " "))
            }
        }
        NSLog("QUIET-JUMP done")
    }

    private func watch() {
        (began, last, gaps, seen) = (CACurrentMediaTime(), 0, [], "")
        let link = CADisplayLink(target: self, selector: #selector(tick))
        link.add(to: .main, forMode: .common)
        self.link = link
        (beat, stalls) = (CACurrentMediaTime(), [])
        let clock = Timer(timeInterval: 0.005, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let now = CACurrentMediaTime()
                self.stalls.append((now - self.beat) * 1_000)
                self.beat = now
            }
        }
        RunLoop.main.add(clock, forMode: .common)
        self.clock = clock
    }

    @objc private func tick(_ link: CADisplayLink) {
        let now = CACurrentMediaTime()
        if last > 0 { gaps.append((now - last) * 1_000) }
        last = now
        if list?.window == nil { list = Self.transcript() }
        guard let list else { return }
        let state = String(format: "offset %.0f of %.0f, top %.0f, bottom %.0f, rows %d", list.contentOffset.y, list.contentSize.height,
                           list.adjustedContentInset.top, list.adjustedContentInset.bottom,
                           list.numberOfSections > 0 ? list.numberOfItems(inSection: 0) : 0)
        guard state != seen else { return }
        seen = state
        NSLog("QUIET-JUMP %4.0f ms %@", (now - began) * 1_000, state)
    }

    private static func transcript() -> UICollectionView? {
        func look(_ view: UIView) -> UICollectionView? {
            if let list = view as? UICollectionView, String(describing: type(of: view)).contains("Transcript") { return list }
            for child in view.subviews { if let found = look(child) { return found } }
            return nil
        }
        return UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.compactMap(look).first
    }
}

/// `-QUIET_UI_TEST_PROBE`: each scrolled frame of the transcript, the flick
/// UIKit read from a swipe and where it aims the glide, and each late frame,
/// in the viewport trace.
@MainActor
final class QuietScrollProbe: NSObject {
    static let shared = QuietScrollProbe()
    static let isOn = ProcessInfo.processInfo.arguments.contains("-QUIET_UI_TEST_PROBE")
    private var last: CFTimeInterval = 0
    private var link: CADisplayLink?
    private var frame: CFTimeInterval = 0

    func scrolled(_ view: UIScrollView) {
        if link == nil {
            let link = CADisplayLink(target: self, selector: #selector(tick))
            link.add(to: .main, forMode: .common)
            self.link = link
        }
        let now = CACurrentMediaTime()
        let gap = last == 0 ? 0 : (now - last) * 1_000
        last = now
        ChatViewportTrace.shared.log(String(
            format: "y %.0f +%.0f ms %@%@%@", view.contentOffset.y, gap,
            view.isTracking ? "T" : "-", view.isDragging ? "D" : "-", view.isDecelerating ? "d" : "-"
        ))
    }

    func willEnd(_ view: UIScrollView, velocity: CGPoint, target: CGPoint) {
        ChatViewportTrace.shared.log(String(
            format: "flick at y %.0f: velocity %.2f pt/ms, aims at %.0f", view.contentOffset.y, velocity.y, target.y
        ))
    }

    @objc private func tick(_ link: CADisplayLink) {
        let gap = frame == 0 ? 0 : (link.timestamp - frame) * 1_000
        frame = link.timestamp
        if gap > 30 { ChatViewportTrace.shared.log(String(format: "late frame %.0f ms", gap)) }
    }
}
#endif
