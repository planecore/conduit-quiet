import SwiftUI

/// A menu's rows in the system's text color: the app's tint would color
/// their icons.
struct QuietMenuItems<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        content.tint(QuietPreference.isOn ? QuietTheme.textPrimary : nil)
    }
}
