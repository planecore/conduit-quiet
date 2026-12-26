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
        Button { openURL(url) } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Label { Text(verbatim: host).lineLimit(1) } icon: { Image(systemName: "globe") }
                        .labelStyle(QuietLinkHost())
                        .font(.footnote)
                        .foregroundStyle(QuietTheme.textSecondary)
                    Text(verbatim: title ?? address)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(title == nil ? QuietTheme.textSecondary : QuietTheme.textPrimary)
                        .lineLimit(title == nil ? 1 : 2)
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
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
        .accessibilityLabel(Text(verbatim: title.map { "\($0), \(host)" } ?? host))
        .accessibilityAddTraits(.isLink)
        .accessibilityRemoveTraits(.isButton)
        .task(id: url) { await load() }
    }

    private func load() async {
        // The person's own apps are known here, also those only they can open.
        let app = QuietAppsModel.kept(at: url)
        if let app { title = app.title }
        var found = if let app { await QuietAppCovers.shared.loadPicture(app.url, isDark: colorScheme == .dark) } else { UIImage?.none }
        if found == nil || title == nil {
            let page = await QuietPictures.page(url)
            guard !Task.isCancelled else { return }
            if title == nil { title = page?.title }
            if found == nil { found = await QuietPictures.picture(image: nil, page: url) }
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
