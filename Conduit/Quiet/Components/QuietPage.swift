import SwiftUI

/// A page's list: flat, its title the first row unless a navigation bar
/// shows it.
struct QuietPageList<Content: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder let content: Content

    @Environment(\.quietUsesNavigationTitles) private var usesNavigationTitles

    var body: some View {
        List {
            Group {
                if !usesNavigationTitles {
                    Text(title)
                        .font(.largeTitle.bold())
                        .accessibilityAddTraits(.isHeader)
                        .quietRow(top: 24, bottom: 8)
                }
                content
            }
            .listRowBackground(Color.clear)
        }
        .listStyle(.plain)
        .environment(\.defaultMinListRowHeight, 1)
        .scrollContentBackground(.hidden)
        .foregroundStyle(QuietTheme.textPrimary)
        .quietNavigationTitle(Text(title))
        .readableChatColumn()
    }
}

extension View {
    /// A page's row, without a hairline unless asked for one above it.
    func quietRow(top: CGFloat = 0, bottom: CGFloat = 0) -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .listRowInsets(EdgeInsets(
                top: top, leading: QuietTheme.pageMargin, bottom: bottom, trailing: QuietTheme.pageMargin
            ))
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
    }

    /// One of a plain list's lines, level with the page's cards.
    func quietListRow() -> some View {
        listRowInsets(EdgeInsets(top: 4, leading: QuietTheme.pageMargin, bottom: 4, trailing: QuietTheme.pageMargin))
            .listRowBackground(Color.clear)
            .listRowSeparatorTint(QuietTheme.separator)
    }

    func quietListHeader() -> some View {
        listRowInsets(EdgeInsets(top: 10, leading: QuietTheme.pageMargin, bottom: 4, trailing: QuietTheme.pageMargin))
    }
}

/// The line between a page's items.
struct QuietHairline: View {
    var body: some View {
        QuietTheme.separator.frame(height: 1).accessibilityHidden(true)
    }
}

/// The big emoji an item starts with, in a column of its own.
struct QuietLeadingEmoji: View {
    let emoji: String?
    let symbol: String

    @ScaledMetric(relativeTo: .title) private var size: CGFloat = 36
    @ScaledMetric(relativeTo: .title) private var width: CGFloat = 42

    var body: some View {
        Group {
            if let emoji {
                Text(verbatim: emoji).font(.system(size: size))
            } else {
                Image(systemName: symbol)
                    .font(.system(size: size * 0.62, weight: .medium))
                    .foregroundStyle(QuietTheme.textSecondary)
                    .frame(height: size * 1.1)
            }
        }
        .frame(width: width)
        .accessibilityHidden(true)
    }
}

/// An emoji beside its words, or above them once the text is very large.
struct QuietItemLayout<Content: View>: View {
    let emoji: String?
    let symbol: String
    @ViewBuilder let content: Content

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
        layout {
            QuietLeadingEmoji(emoji: emoji, symbol: symbol)
            VStack(alignment: .leading, spacing: 6) { content }
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
