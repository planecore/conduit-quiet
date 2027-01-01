import SwiftUI

/// A picture Hermes didn't give ("Image unavailable") can be asked for
/// again with a tap. Upstream asks once a visit: a picture that failed over
/// a slow connection stayed unavailable until the chat was opened again.
struct QuietPictureRetry: ViewModifier {
    let isOn: Bool
    let retry: () -> Void

    func body(content: Content) -> some View {
        if isOn, QuietPreference.isOn {
            content
                .contentShape(Capsule())
                .onTapGesture(perform: retry)
                .accessibilityAddTraits(.isButton)
                .accessibilityAction(named: Text("Try again"), retry)
        } else {
            content
        }
    }
}
