#if targetEnvironment(macCatalyst)
import SwiftUI
import UIKit

/// The bot's page beside the chat, in a hosting controller of its own, so the
/// bar it hides isn't the window's. A page it opens takes the chat's place,
/// with a way back: beside the chat there is no room for one.
struct QuietMacAgentPanel: UIViewControllerRepresentable {
    static let width: CGFloat = 300

    @EnvironmentObject private var appState: AppState
    @Environment(\.locale) private var locale

    struct Content: View {
        let appState: AppState
        let locale: Locale

        var body: some View {
            QuietAgentPage()
                .environment(\.quietStandsBeside, true)
                .environment(\.quietUsesNavigationTitles, true)
                .quietMacControls()
                .tint(QuietTheme.accent)
                .environmentObject(appState)
                .environment(\.locale, locale)
        }
    }

    func makeUIViewController(context: Context) -> UIHostingController<Content> {
        let controller = UIHostingController(rootView: Content(appState: appState, locale: locale))
        controller.view.backgroundColor = .clear
        return controller
    }

    func updateUIViewController(_ controller: UIHostingController<Content>, context: Context) {
        guard controller.rootView.locale != locale || controller.rootView.appState !== appState else { return }
        controller.rootView = Content(appState: appState, locale: locale)
    }
}
#endif
