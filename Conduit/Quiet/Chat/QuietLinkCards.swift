import SwiftUI

/// The pages a message links, for the cards under its words.
enum QuietMessageLinks {
    static let limit = 3
    private static let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

    /// In the order they're read, each once. What is inside code stays code,
    /// and a picture is already drawn.
    static func pages(in source: String) -> [URL] {
        guard source.range(of: "https://", options: .caseInsensitive) != nil else { return [] }
        var text = source
            .replacing(/(?s)```.*?(?:```|$)/, with: " ")
            .replacing(/`[^`\n]*`/, with: " ")
            .replacing(/!\[[^\]]*\]\([^)]*\)/, with: " ")
        // A Markdown link's address alone, away from its brackets.
        text = text.replacing(/\]\(\s*<?(https:\/\/(?:[^\s()<>]|\([^\s()]*\))+)>?[^)\n]*\)/.ignoresCase()) { "] \($0.output.1) " }
        var pages: [URL] = []
        detector?.enumerateMatches(in: text, range: NSRange(text.startIndex..., in: text)) { match, _, stop in
            guard let range = match.flatMap({ Range($0.range, in: text) }),
                  // The detector reads "example.com" as http; only what was written counts.
                  text[range].lowercased().hasPrefix("https://"),
                  let url = match?.url, isShown(url), !pages.contains(url) else { return }
            pages.append(url)
            stop.pointee = ObjCBool(pages.count == limit)
        }
        return pages
    }

    /// The open web, or the person's own artifacts site wherever it is.
    private static func isShown(_ url: URL) -> Bool {
        QuietPictures.address(url.absoluteString) != nil
            || (url.scheme?.lowercased() == "https" && url.host() != nil && url.host() == QuietArtifactSite.base()?.host())
    }
}

/// Each page a message links: where it is, what it's called, its picture.
struct QuietLinkCards: View {
    let source: String

    var body: some View {
        let pages = QuietMessageLinks.pages(in: source)
        if !pages.isEmpty {
            VStack(spacing: 8) {
                ForEach(pages, id: \.self) { QuietLinkCard(url: $0) }
            }
        }
    }
}

private struct QuietLinkCard: View {
    let url: URL

    @ObservedObject private var links = QuietAppLinks.shared
    @Environment(\.openURL) private var openURL
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var title: String?
    @State private var picture: UIImage?
    @ScaledMetric(relativeTo: .subheadline) private var height: CGFloat = 64

    private var host: String {
        let host = url.host() ?? ""
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    /// Until the page says what it is called, or when it doesn't.
    private var address: String {
        let path = url.path().removingPercentEncoding ?? url.path()
        return path.count > 1 ? path : host
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        let app = links.app(at: url)
        Button { openURL(url) } label: {
            HStack(spacing: 12) {
                if let app { QuietAppMark(app: app, space: QuietSpace(app), side: 44) }
                words(app)
                if let picture {
                    Image(uiImage: picture)
                        .resizable()
                        .scaledToFill()
                        .frame(width: height, height: height, alignment: .top)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .transition(.opacity)
                }
            }
            // As tall before the page answers as after: the chat stays put.
            .frame(minHeight: height)
            .padding(.leading, 14)
            .padding(.trailing, 10)
            .padding(.vertical, 10)
            .background(QuietTheme.background.opacity(0.72), in: shape)
            .overlay { shape.strokeBorder(QuietTheme.separator, lineWidth: 1) }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .frame(maxWidth: 560)
        .accessibilityLabel(Text(verbatim: (app?.title ?? title).map { "\($0), \(host)" } ?? host))
        .accessibilityAddTraits(.isLink)
        .accessibilityRemoveTraits(.isButton)
        .task(id: app) { await load(app) }
    }

    /// One of the person's apps by its name; any other page by its site and title.
    private func words(_ app: QuietSiteApp?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            if let app {
                let name = QuietSpace(app).name
                Text(verbatim: name)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(QuietTheme.textPrimary)
                    .lineLimit(2)
                    .quietNaturalSide(of: name)
                Text(app.detail.isEmpty ? String(localized: "App") : app.detail)
                    .font(.footnote)
                    .foregroundStyle(QuietTheme.textSecondary)
                    .lineLimit(1)
                    .quietNaturalSide(of: app.detail, under: name)
            } else {
                Label { Text(verbatim: host).lineLimit(1) } icon: { Image(systemName: "globe") }
                    .labelStyle(QuietLinkHost())
                    .font(.footnote)
                    .foregroundStyle(QuietTheme.textSecondary)
                Text(verbatim: title ?? address)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(title == nil ? QuietTheme.textSecondary : QuietTheme.textPrimary)
                    .lineLimit(title == nil ? 1 : 2)
            }
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func load(_ app: QuietSiteApp?) async {
        var found: UIImage?
        if let app {
            found = await QuietAppCovers.shared.loadPicture(app.url, isDark: colorScheme == .dark)
        } else {
            await links.look(for: url)
            // Listed after all: this starts again with the app.
            guard !Task.isCancelled, links.app(at: url) == nil else { return }
            let page = await QuietPictures.page(url)
            guard !Task.isCancelled else { return }
            title = page?.title
            found = await QuietPictures.picture(image: nil, page: url)
        }
        guard !Task.isCancelled, let found else { return }
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { picture = found }
    }
}

private struct QuietLinkHost: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) {
            configuration.icon
            configuration.title
        }
    }
}
