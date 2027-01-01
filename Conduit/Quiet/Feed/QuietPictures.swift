import SwiftUI

/// Pictures from the web, for the Feed and the chat's links: the one an item
/// came with, else the one the page it links shows for itself.
@MainActor
enum QuietPictures {
    /// What is known of an item's picture before anything is asked.
    enum Known {
        case picture(UIImage), none, unknown
    }

    /// Only https on the open web: an item's words come from wherever the
    /// agent read, and mustn't have the phone call its own network.
    nonisolated static func address(_ text: String) -> URL? {
        guard let url = URL(string: text), url.scheme?.lowercased() == "https", url.user == nil,
              let host = url.host()?.lowercased(), host.contains("."), !host.contains(":"),
              host.split(separator: ".").last?.allSatisfy(\.isNumber) == false,
              ![".local", ".internal", ".lan", ".home.arpa", ".ts.net"].contains(where: host.hasSuffix) else { return nil }
        return url
    }

    static let maxPixelSize: CGFloat = 1_400
    /// Anything smaller is an icon.
    static let smallest: CGFloat = 240
    private static let pictureLimit = 12 * 1024 * 1024
    private static let pageLimit = 768 * 1024

    /// What a page says of itself.
    struct Page: Equatable {
        var title: String?
        var picture: URL?
    }

    private static var pages: [URL: Page] = [:]
    private static var refused: Set<URL> = []
    private static var kept: [URL: UIImage] = [:]

    /// Its own cookies and nothing of the dashboard's.
    private static let session = connection()
    #if DEBUG
    /// The tests answer for the web themselves.
    nonisolated(unsafe) static var testSession: URLSession?
    #endif

    static func connection(_ protocols: [AnyClass]? = nil) -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        if let protocols { configuration.protocolClasses = protocols }
        configuration.httpShouldSetCookies = false
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 40
        return URLSession(configuration: configuration, delegate: QuietPictureRedirects(), delegateQueue: nil)
    }

    static func known(image: URL?, page: URL?) -> Known {
        var isSure = true
        for url in [image, page.flatMap { pages[$0]?.picture }].compactMap({ $0 }) {
            if let picture = kept[url] ?? BoundedRemoteImage.cachedImage(url, maxPixelSize: maxPixelSize) {
                return .picture(picture)
            }
            if !refused.contains(url) { isSure = false }
        }
        if let page, pages[page] == nil { isSure = false }
        return isSure ? .none : .unknown
    }

    static func picture(image: URL?, page: URL?) async -> UIImage? {
        if let image, let picture = await load(image) { return picture }
        guard let page, !Task.isCancelled else { return nil }
        guard let own = await self.page(page)?.picture, own != image else { return nil }
        return await load(own)
    }

    /// Nil when it didn't answer, or isn't on the open web.
    static func page(_ url: URL) async -> Page? {
        if let page = pages[url] { return page }
        guard address(url.absoluteString) != nil else { return nil }
        let page: Page
        switch await fetch(url, limit: pageLimit, isPage: true) {
        // A page behind Cloudflare's sign-in answers with that.
        case .read(_, let end) where QuietArtifactSite.isSignIn(end, on: QuietArtifactSite.base()?.host()): page = Page()
        case .read(let data, let end): page = read(String(decoding: data, as: UTF8.self), at: end)
        case .nothing: page = Page()
        case .unanswered: return nil
        }
        pages[url] = page
        return page
    }

    /// A picture on a card, for where nobody asked for it: by the same
    /// connection as the rest here, which a page can't send into the
    /// phone's own network.
    static func card(_ url: URL, maxPixelSize: CGFloat) async -> BoundedRemoteImage.Outcome {
        await BoundedRemoteImage.load(url, maxPixelSize: maxPixelSize) { url in
            if case .read(let data, _) = await fetch(url, limit: pictureLimit, isPage: false) { .downloaded(data, URLResponse()) } else { .failed }
        }
    }

    private static func load(_ url: URL) async -> UIImage? {
        if let picture = kept[url] { return picture }
        guard !refused.contains(url) else { return nil }
        let answer = await fetch(url, limit: pictureLimit, isPage: false)
        // Asked again another time.
        if case .unanswered = answer { return nil }
        let outcome = await BoundedRemoteImage.load(url, maxPixelSize: maxPixelSize) { _ in
            if case .read(let data, _) = answer { .downloaded(data, URLResponse()) } else { .failed }
        }
        if case .image(let picture) = outcome,
           max(picture.size.width, picture.size.height) * picture.scale >= smallest { return picture }
        refused.insert(url)
        return nil
    }

    private enum Answer {
        case read(Data, URL)
        case nothing
        /// No connection, or let go of.
        case unanswered
    }

    /// A page is read only as far as its head.
    private nonisolated static func fetch(_ url: URL, limit: Int, isPage: Bool) async -> Answer {
        var request = URLRequest(url: url)
        request.setValue(isPage ? "text/html" : "image/*", forHTTPHeaderField: "Accept")
        var session = session
        #if DEBUG
        session = testSession ?? session
        #endif
        guard let (bytes, response) = try? await session.bytes(for: request) else { return .unanswered }
        defer { bytes.task.cancel() }
        guard (response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) == true,
              isPage || response.expectedContentLength <= Int64(limit) else { return .nothing }
        let end = Array("</head".utf8)
        var data = [UInt8]()
        do {
            for try await byte in bytes {
                data.append(byte)
                if data.count >= limit {
                    guard isPage else { return .nothing }
                    break
                }
                if isPage, byte == end.last, data.suffix(end.count).elementsEqual(end) { break }
            }
        } catch {
            return .unanswered
        }
        return data.isEmpty ? .nothing : .read(Data(data), response.url ?? url)
    }

    /// The title and picture a page names for links to it.
    nonisolated static func read(_ html: String, at page: URL) -> Page {
        var found: [String: String] = [:]
        for tag in html.matches(of: /<meta\s[^>]*>/.ignoresCase()) {
            var values: [String: String] = [:]
            for pair in tag.output.matches(of: /([a-zA-Z:_-]+)\s*=\s*(?:"([^"]*)"|'([^']*)')/) {
                values[pair.output.1.lowercased()] = String(pair.output.2 ?? pair.output.3 ?? "")
            }
            guard let name = (values["property"] ?? values["name"])?.lowercased(), found[name] == nil,
                  let content = values["content"]?.trimmingCharacters(in: .whitespacesAndNewlines), !content.isEmpty
            else { continue }
            found[name] = plain(content)
        }
        let title = found["og:title"] ?? found["twitter:title"]
            ?? html.firstMatch(of: /<title[^>]*>([^<]*)</.ignoresCase()).map { plain(String($0.output.1)) }
        return Page(title: title.flatMap { $0.isEmpty ? nil : String($0.prefix(200)) }, picture: picture(in: found, at: page))
    }

    private nonisolated static func picture(in found: [String: String], at page: URL) -> URL? {
        for name in ["og:image:secure_url", "og:image", "og:image:url", "twitter:image", "twitter:image:src"] {
            guard let content = found[name], let url = URL(string: content, relativeTo: page)?.absoluteURL,
                  var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { continue }
            if parts.scheme == "http" { parts.scheme = "https" }
            if let address = parts.string.flatMap(address) { return address }
        }
        return nil
    }

    /// Text as a reader sees it: its character codes read, on one line.
    private nonisolated static func plain(_ html: String) -> String {
        html.replacing(/&(?:#(\d{1,7})|#[xX]([0-9a-fA-F]{1,6})|(quot|apos|lt|gt|nbsp|amp));/) { match in
            if let name = match.output.3 {
                return ["quot": "\"", "apos": "'", "lt": "<", "gt": ">", "nbsp": " ", "amp": "&"][String(name)] ?? ""
            }
            let code = match.output.1.flatMap { UInt32($0) } ?? match.output.2.flatMap { UInt32($0, radix: 16) }
            return code.flatMap(Unicode.Scalar.init).map { String(Character($0)) } ?? ""
        }
        .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    #if DEBUG
    static func keep(_ picture: UIImage, for url: URL) { kept[url] = picture }
    static func keep(_ page: Page, for url: URL) { pages[url] = page }
    #endif
}

/// A page may send the phone on, but only to where it could have gone itself.
private final class QuietPictureRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        request.url.flatMap { QuietPictures.address($0.absoluteString) } == nil ? nil : request
    }
}

extension EnvironmentValues {
    /// Cards load their pictures by `QuietPictures.card`: the Feed's, which
    /// do it as they are scrolled to.
    @Entry var quietGuardsPictures = false
}

/// A small picture on a card, where upstream has an `AsyncImage`.
struct QuietCardPicture: View {
    let url: URL

    @Environment(\.quietGuardsPictures) private var isGuarded
    @State private var picture: UIImage?

    var body: some View {
        if isGuarded {
            Group {
                if let picture { Image(uiImage: picture).resizable().scaledToFill() } else { Color.primary.opacity(0.06) }
            }
            .task(id: url) {
                if case .image(let loaded) = await QuietPictures.card(url, maxPixelSize: 300) { picture = loaded }
            }
        } else {
            AsyncImage(url: url) { $0.resizable().scaledToFill() } placeholder: { Color.primary.opacity(0.06) }
        }
    }
}

/// An item's picture, as wide as its words. Its room is kept while it loads
/// and given up when there is none.
struct QuietFeedPicture: View {
    let image: URL?
    let page: URL?

    @State private var loaded: UIImage?
    @State private var isDone = false
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let known = QuietPictures.known(image: image, page: page)
        let picture: UIImage? = if case .picture(let kept) = known { kept } else { loaded }
        let isMissing = if case .none = known { true } else { isDone }
        // Something is always there, for the task to belong to.
        VStack(spacing: 0) {
            if let picture {
                if let page {
                    Button { openURL(page) } label: { frame(picture) }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text("Open page"))
                } else {
                    frame(picture).accessibilityHidden(true)
                }
            } else if !isMissing {
                frame(nil).accessibilityHidden(true)
            }
        }
        .task {
            guard case .unknown = known else { return }
            let picture = await QuietPictures.picture(image: image, page: page)
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) {
                loaded = picture
                isDone = true
            }
        }
    }

    private func frame(_ picture: UIImage?) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return QuietTheme.agentBubble
            .aspectRatio(16 / 10, contentMode: .fit)
            .overlay { if let picture { Image(uiImage: picture).resizable().scaledToFill() } }
            .clipShape(shape)
            .overlay { shape.strokeBorder(QuietTheme.separator, lineWidth: 1) }
            .contentShape(shape)
            // As tall as its width says, whatever else the item has.
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, 6)
    }
}
