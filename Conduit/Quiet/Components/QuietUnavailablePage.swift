import SwiftUI

/// A page Quiet doesn't have yet. It says so and shows nothing made up.
struct QuietUnavailablePage: View {
    let title: LocalizedStringKey
    let symbol: String

    @Environment(\.quietUsesNavigationTitles) private var usesNavigationTitles

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !usesNavigationTitles {
                Text(title)
                    .font(.largeTitle.bold())
                    .foregroundStyle(QuietTheme.textPrimary)
                    .padding(.horizontal, QuietTheme.pageMargin)
                    .padding(.top, 24)
                    .accessibilityAddTraits(.isHeader)
            }
            ContentUnavailableView {
                Label("Not available yet", systemImage: symbol)
            } description: {
                Text("This page is still being built.")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .quietNavigationTitle(Text(title))
    }
}

private struct QuietUsesNavigationTitlesKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// The page stands in a navigation bar of its own, which shows its title.
    var quietUsesNavigationTitles: Bool {
        get { self[QuietUsesNavigationTitlesKey.self] }
        set { self[QuietUsesNavigationTitlesKey.self] = newValue }
    }
}

private struct QuietNavigationTitle: ViewModifier {
    let title: Text
    @Environment(\.quietUsesNavigationTitles) private var isUsed

    func body(content: Content) -> some View {
        if isUsed {
            content.navigationTitle(title).navigationBarTitleDisplayMode(.large)
        } else {
            content
        }
    }
}

extension View {
    func quietNavigationTitle(_ title: Text) -> some View {
        modifier(QuietNavigationTitle(title: title))
    }
}
