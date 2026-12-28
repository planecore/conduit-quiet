import SwiftUI
import UIKit

/// Where the software keyboard's top is, kept from launch: a view that
/// appears with the keyboard already up hears no notification of it.
@MainActor
@Observable
final class QuietKeyboard {
    static let shared = QuietKeyboard()

    /// The keyboard's top edge on the screen; nil while it's away.
    private(set) var top: CGFloat?

    @ObservationIgnored private var watches: [NSObjectProtocol] = []

    private init() {
        let center = NotificationCenter.default
        watches.append(center.addObserver(
            forName: UIResponder.keyboardWillChangeFrameNotification, object: nil, queue: .main
        ) { note in
            let frame = (note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue
            let screen = (note.object as? UIScreen)?.bounds.height
            MainActor.assumeIsolated { QuietKeyboard.shared.moved(to: frame, screenHeight: screen) }
        })
        watches.append(center.addObserver(
            forName: UIResponder.keyboardWillHideNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated { QuietKeyboard.shared.moved(to: nil, screenHeight: nil) }
        })
    }

    /// Asked once at launch, so it listens from then on.
    func listen() {}

    private func moved(to frame: CGRect?, screenHeight: CGFloat?) {
        var next: CGFloat?
        // Off the screen's foot, or no height (a hardware keyboard), is away.
        if let frame, frame.height > 0, frame.minY < (screenHeight ?? .infinity) - 1 { next = frame.minY }
        if top != next { top = next }
    }
}
