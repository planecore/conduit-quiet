import SwiftUI

/// A page Quiet doesn't have yet. It says so and shows nothing made up.
struct QuietUnavailablePage: View {
    let title: LocalizedStringKey
    let symbol: String

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(.largeTitle.bold())
                .foregroundStyle(QuietTheme.textPrimary)
                .padding(.horizontal, QuietTheme.pageMargin)
                .padding(.top, 24)
                .accessibilityAddTraits(.isHeader)
            ContentUnavailableView {
                Label("Not available yet", systemImage: symbol)
            } description: {
                Text("This page is still being built.")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
