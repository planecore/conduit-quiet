#if DEBUG
import UIKit

/// `-QUIET_UI_TEST_DRAWER 1`: opens and closes the drawer by itself and logs
/// the longest waits between two frames on the main thread.
/// `-QUIET_UI_TEST_SHELL <a second>` has the shell itself drawn again that
/// often, as when its sidebar or the agent's status line changes.
/// `-QUIET_UI_TEST_PUBLISH <a second>` has the app's state announce a change
/// that often meanwhile, as it does while the app wakes and syncs.
@MainActor
final class QuietDrawerMeter: NSObject {
    static let shared = QuietDrawerMeter()
    static var isOn: Bool { UserDefaults.standard.bool(forKey: "QUIET_UI_TEST_DRAWER") }
    /// `-QUIET_UI_TEST_TOUR 1` shows each tab once before the drawer moves.
    static var tours: Bool { isOn && UserDefaults.standard.bool(forKey: "QUIET_UI_TEST_TOUR") }

    private var link: CADisplayLink?
    private var last: CFTimeInterval = 0
    private var gaps: [Double] = []

    func run(publish: @escaping () -> Void = {}, redraw: @escaping () -> Void = {}, _ toggle: @escaping () -> Void) async {
        guard Self.isOn, link == nil else { return }
        try? await Task.sleep(for: .seconds(6))
        let rate = UserDefaults.standard.double(forKey: "QUIET_UI_TEST_PUBLISH")
        let news = rate > 0 ? Timer.scheduledTimer(withTimeInterval: 1 / rate, repeats: true) { _ in
            MainActor.assumeIsolated { publish() }
        } : nil
        defer { news?.invalidate() }
        let shell = UserDefaults.standard.double(forKey: "QUIET_UI_TEST_SHELL")
        let redraws = shell > 0 ? Timer.scheduledTimer(withTimeInterval: 1 / shell, repeats: true) { _ in
            MainActor.assumeIsolated { redraw() }
        } : nil
        defer { redraws?.invalidate() }
        let link = CADisplayLink(target: self, selector: #selector(tick))
        link.add(to: .main, forMode: .common)
        self.link = link
        var worst: [Double] = []
        var late = 0.0
        for _ in 0..<20 {
            gaps = []
            last = 0
            toggle()
            try? await Task.sleep(for: .milliseconds(450))
            worst.append(gaps.max() ?? 0)
            late += gaps.map { max(0, $0 - 17) }.reduce(0, +)
            try? await Task.sleep(for: .milliseconds(500))
        }
        link.invalidate()
        NSLog("QUIET-DRAWER median worst %.0f ms, max %.0f ms, late %.0f ms a move | %@",
              worst.sorted()[worst.count / 2], worst.max() ?? 0, late / 20,
              worst.map { String(format: "%.0f", $0) }.joined(separator: " "))
    }

    @objc private func tick(_ link: CADisplayLink) {
        let now = CACurrentMediaTime()
        if last > 0 { gaps.append((now - last) * 1_000) }
        last = now
    }
}
#endif
