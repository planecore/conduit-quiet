import SwiftUI

/// Whether this is the Mac app, built with Mac Catalyst for the Mac idiom.
enum QuietMac {
    #if targetEnvironment(macCatalyst)
    static let isMac = true
    #else
    static let isMac = false
    #endif
}

/// Quiet's interface for the device it runs on.
struct QuietShell: View {
    var body: some View {
        #if targetEnvironment(macCatalyst)
        QuietMacRootView()
        #else
        QuietRootView()
        #endif
    }
}

extension View {
    /// Keeps a menu's own look where the Mac's shell doesn't reach, as over it.
    @ViewBuilder
    func quietPlainMenu() -> some View {
        #if targetEnvironment(macCatalyst)
        menuStyle(QuietMacMenuStyle())
        #else
        self
        #endif
    }

    /// A Mac's segmented control is as wide as its words.
    @ViewBuilder
    func quietSegments() -> some View {
        if QuietMac.isMac { fixedSize().frame(maxWidth: .infinity) } else { self }
    }
}

extension EnvironmentValues {
    /// The page stands beside the chat for good, with nothing to close.
    @Entry var quietStandsBeside = false
}
