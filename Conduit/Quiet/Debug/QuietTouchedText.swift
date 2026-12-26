#if DEBUG
import UIKit

/// `-QUIET_UI_TEST_TOUCHED 1`: every text on screen as a touch or a click
/// leaves it, with the real text view in place of its drawing. With 2, also
/// as anything that asks for its layoutManager would.
@MainActor
enum QuietTouchedText {
    static func run() async {
        guard UserDefaults.standard.integer(forKey: "QUIET_UI_TEST_TOUCHED") > 0 else { return }
        try? await Task.sleep(for: .seconds(4))
        func look(_ view: UIView) {
            if let host = view as? SelectableTextViewHostView {
                let text = host.mountTextViewForTouch()
                if UserDefaults.standard.integer(forKey: "QUIET_UI_TEST_TOUCHED") == 2 { _ = text.layoutManager }
            } else { view.subviews.forEach(look) }
        }
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes { scene.windows.forEach(look) }
    }
}
#endif
