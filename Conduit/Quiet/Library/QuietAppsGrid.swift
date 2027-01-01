import SwiftUI

/// The apps as covers: the newest large, the rest two or more in a row.
struct QuietAppsGrid: View {
    let apps: [QuietSiteApp]
    @ObservedObject var spaces: QuietSpaces
    let open: (QuietSpace) -> Void
    let manage: () -> Void

    @Environment(\.dynamicTypeSize) private var typeSize
    /// Room for the newest app's words beside its picture.
    @State private var isWide = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                if let first = apps.first { card(first, style: isWide && !typeSize.isAccessibilitySize ? .beside : .large) }
                LazyVGrid(columns: columns, alignment: .leading, spacing: 28) {
                    ForEach(apps.dropFirst()) { card($0, style: .small) }
                }
                if !apps.isEmpty {
                    Button("Manage on the site", systemImage: "slider.horizontal.3", action: manage)
                        .font(.subheadline)
                        .foregroundStyle(QuietTheme.textSecondary)
                        .buttonStyle(.plain)
                        .frame(minHeight: 44)
                }
            }
            .padding(.horizontal, QuietTheme.pageMargin)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .onGeometryChange(for: Bool.self) { $0.size.width >= 520 } action: { isWide = $0 }
    }

    private var columns: [GridItem] {
        typeSize.isAccessibilitySize
            ? [GridItem(.flexible(), alignment: .top)]
            : [GridItem(.adaptive(minimum: 140, maximum: 260), spacing: 16, alignment: .top)]
    }

    private func card(_ app: QuietSiteApp, style: QuietAppCard.Style) -> some View {
        let space = QuietSpace(app)
        let isPinned = spaces.isPinned(space)
        return Button { open(space) } label: {
            QuietAppCard(app: app, space: space, isPinned: isPinned, style: style)
        }
        .buttonStyle(QuietCardButtonStyle())
        .contextMenu {
            QuietMenuItems {
                Button(isPinned ? "Unpin" : "Pin", systemImage: isPinned ? "pin.slash" : "pin") { spaces.toggle(space) }
                QuietShareLink(url: app.url, isPrivate: !app.isPublic)
            }
        }
    }
}

private struct QuietCardButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .opacity(configuration.isPressed && reduceMotion ? 0.7 : 1)
            .animation(QuietTheme.motion(reduceMotion: reduceMotion), value: configuration.isPressed)
    }
}

private struct QuietAppCard: View {
    let app: QuietSiteApp
    let space: QuietSpace
    let isPinned: Bool
    let style: Style

    enum Style { case small, large, beside }

    @Environment(\.layoutDirection) private var layoutDirection

    private var isLarge: Bool { style != .small }

    var body: some View {
        let layout = style == .beside
            ? AnyLayout(HStackLayout(alignment: .center, spacing: 24))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
        layout {
            QuietAppCover(app: app, space: space)
                .aspectRatio(isLarge ? 5 / 4 : 4 / 5, contentMode: .fit)
                .frame(maxWidth: .infinity)
            HStack(alignment: .top, spacing: isLarge ? 12 : 10) {
                QuietAppMark(app: app, space: space, side: isLarge ? 44 : 34)
                VStack(alignment: .leading, spacing: 3) { words }
            }
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity)
            // The icon stands where the name starts.
            .environment(\.layoutDirection, side)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityValue(isPinned ? Text("Pinned") : Text(verbatim: ""))
    }

    private var side: LayoutDirection {
        QuietTextDirection.isRightToLeft(space.name).map { $0 ? .rightToLeft : .leftToRight } ?? layoutDirection
    }

    @ViewBuilder
    private var words: some View {
        Text(verbatim: space.name)
            .font(isLarge ? .title3.bold() : .headline)
            .foregroundStyle(QuietTheme.textPrimary)
            .lineLimit(2)
            .quietNaturalSide(of: space.name)
        if isLarge, !app.detail.isEmpty {
            Text(verbatim: app.detail)
                .font(.subheadline)
                .foregroundStyle(QuietTheme.textSecondary)
                .lineLimit(style == .beside ? 5 : 2)
                .quietNaturalSide(of: app.detail, under: space.name)
        }
        HStack(spacing: 5) {
            if isPinned { Image(systemName: "pin.fill").imageScale(.small).accessibilityHidden(true) }
            if let updated = app.updated { Text(verbatim: QuietRelativeTime.text(updated)) }
        }
        .font(.footnote)
        .foregroundStyle(QuietTheme.textSecondary)
    }
}

/// The app's own icon or emoji; a letter on the app's color without one.
struct QuietAppMark: View {
    let app: QuietSiteApp
    let space: QuietSpace
    let side: CGFloat

    @ObservedObject private var covers = QuietAppCovers.shared
    @State private var icon: UIImage?

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: side * 0.26, style: .continuous)
        QuietAppCover.tint(app)
            .overlay {
                if let icon, space.emoji == nil {
                    QuietTheme.background
                    Image(uiImage: icon).resizable().scaledToFit()
                } else {
                    Text(verbatim: space.initial)
                        .font(.system(size: side * 0.52, weight: .bold, design: .rounded))
                        .foregroundStyle(QuietTheme.textPrimary.opacity(space.emoji == nil ? 0.7 : 1))
                }
            }
            .frame(width: side, height: side)
            .clipShape(shape)
            .overlay { shape.strokeBorder(QuietTheme.separator, lineWidth: 1) }
            .accessibilityHidden(true)
            .task(id: covers.revisions[app.url.absoluteString]) { icon = await covers.loadIcon(app.url) }
    }
}

private extension QuietSpace {
    var initial: String { emoji ?? String(name.prefix(1)).uppercased() }
}

/// The top of the page itself; its emoji or first letter on a color of its
/// own until there is a picture.
private struct QuietAppCover: View {
    let app: QuietSiteApp
    let space: QuietSpace

    @ObservedObject private var covers = QuietAppCovers.shared
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var picture: UIImage?

    private struct Key: Equatable {
        let url: URL
        let revision: Int
        let isDark: Bool
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: QuietTheme.coverRadius, style: .continuous)
        Self.tint(app)
            .overlay {
                if let picture {
                    Color.clear.overlay(alignment: .top) {
                        Image(uiImage: picture).resizable().scaledToFill()
                    }
                    .transition(.opacity)
                } else {
                    Text(verbatim: space.initial)
                        .font(.system(size: 64, weight: .bold, design: .rounded))
                        .foregroundStyle(QuietTheme.textPrimary.opacity(space.emoji == nil ? 0.55 : 1))
                }
            }
            .clipShape(shape)
            .overlay { shape.strokeBorder(QuietTheme.separator, lineWidth: 1) }
            .contentShape(.contextMenuPreview, shape)
            .accessibilityHidden(true)
            .task(id: Key(url: app.url, revision: covers.revisions[app.url.absoluteString] ?? 0, isDark: colorScheme == .dark)) {
                let found = await covers.loadPicture(app.url, isDark: colorScheme == .dark)
                guard !Task.isCancelled else { return }
                withAnimation(picture == nil ? QuietTheme.motion(reduceMotion: reduceMotion) : nil) { picture = found }
            }
    }

    /// The same app has the same color at every launch.
    static func tint(_ app: QuietSiteApp) -> Color { QuietTheme.cover(for: app.name) }
}

/// A space beside its name in the sidebar: its emoji, the page's own icon,
/// or a plain symbol.
struct QuietSpaceIcon: View {
    let space: QuietSpace

    @ObservedObject private var covers = QuietAppCovers.shared
    @State private var icon: UIImage?
    @ScaledMetric(relativeTo: .body) private var iconSize = QuietSidebarIcon.usual
    private var width: CGFloat { QuietSidebarIcon.width(scaled: iconSize) }

    private var revision: Int { space.url.flatMap { covers.revisions[$0.absoluteString] } ?? 0 }

    var body: some View {
        Group {
            if let emoji = space.emoji {
                Text(verbatim: emoji).font(.system(size: QuietSidebarIcon.size(scaled: iconSize)))
            } else if let icon {
                Image(uiImage: icon).resizable().scaledToFit()
                    .frame(width: width, height: width)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            } else {
                Image(systemName: space.symbol).font(.system(size: QuietSidebarIcon.size(scaled: iconSize), weight: .medium))
            }
        }
        .frame(width: width)
        .accessibilityHidden(true)
        .task(id: revision) {
            guard space.kind == .app, space.emoji == nil, let url = space.url else { return }
            icon = await covers.loadIcon(url)
        }
    }
}
