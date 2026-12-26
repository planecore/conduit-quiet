#if targetEnvironment(macCatalyst)
import SwiftUI

/// The system's Back, before the window's title. A Mac puts every item of a
/// toolbar after the title, the leading ones too.
struct QuietMacBack: UIViewRepresentable {
    let action: (() -> Void)?

    func makeUIView(context: Context) -> Mark { Mark() }
    func updateUIView(_ mark: Mark, context: Context) { mark.action = action }

    final class Mark: UIView {
        var action: (() -> Void)? { didSet { show() } }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            show()
        }

        private func show() {
            guard window != nil, let item = page?.navigationItem, (item.backAction != nil) != (action != nil) else { return }
            item.backAction = action == nil ? nil : UIAction { [weak self] _ in self?.action?() }
        }

        /// The page the window's toolbar belongs to.
        private var page: UIViewController? {
            sequence(first: self as UIResponder) { $0.next }
                .compactMap { $0 as? UIViewController }
                .first { $0.parent is UINavigationController }
        }
    }
}
#endif
