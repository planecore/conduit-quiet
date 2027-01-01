import SwiftUI
import WebKit

/// A picture of the top of each app, and the app's own icon, kept on this
/// device. Taken by opening the page as the person would, only while Library
/// shows, and again once the page changed or the picture is a week old.
@MainActor
final class QuietAppCovers: ObservableObject {
    static let shared = QuietAppCovers()
    static let size = CGSize(width: 390, height: 488)
    private nonisolated static let maxAge: TimeInterval = 7 * 86_400

    /// Grows when an app's files change, so its views read them again.
    @Published private(set) var revisions: [String: Int] = [:]
    private let folder: URL
    /// Pages that gave no picture; not asked again until the next launch.
    private var failed: Set<String> = []

    init(folder: URL = URL.cachesDirectory.appending(path: "Quiet/covers")) { self.folder = folder }

    /// Letters and digits only, so a name can't leave the folder.
    nonisolated static func fileName(_ url: URL) -> String {
        url.absoluteString.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "app"
    }

    private func picture(_ url: URL, isDark: Bool) -> URL {
        folder.appending(path: Self.fileName(url) + (isDark ? "-dark.jpg" : "-light.jpg"))
    }

    private func icon(_ url: URL) -> URL { folder.appending(path: Self.fileName(url) + "-icon.png") }

    /// The picture for this appearance, or the other one until it is taken.
    func loadPicture(_ url: URL, isDark: Bool) async -> UIImage? {
        if let image = await Self.read(picture(url, isDark: isDark)) { return image }
        return await Self.read(picture(url, isDark: !isDark))
    }

    func loadIcon(_ url: URL) async -> UIImage? { await Self.read(icon(url)) }

    private nonisolated static func read(_ file: URL) async -> UIImage? {
        guard let image = UIImage(contentsOfFile: file.path) else { return nil }
        return await image.byPreparingForDisplay()
    }

    nonisolated static func isStale(taken: Date?, updated: Date?, now: Date = Date()) -> Bool {
        guard let taken else { return true }
        return now.timeIntervalSince(taken) > maxAge || updated.map { $0 > taken } ?? false
    }

    func paint(_ apps: [QuietSiteApp], isDark: Bool, with painter: QuietCoverPainter) async {
        removeOthers(than: apps)
        for app in apps where !failed.contains(app.url.absoluteString) {
            guard !Task.isCancelled else { return }
            let file = picture(app.url, isDark: isDark)
            let taken = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            guard Self.isStale(taken: taken, updated: app.updated) else { continue }
            let result = await painter.paint(app.url, isDark: isDark)
            guard !Task.isCancelled else { return }
            switch result {
            case .signedOut: return
            case .failed: failed.insert(app.url.absoluteString)
            case .painted(let image, let mark):
                await save(image.jpegData(compressionQuality: 0.85), to: file)
                if let mark { await save(mark, to: icon(app.url)) }
                revisions[app.url.absoluteString, default: 0] += 1
            }
        }
    }

    /// The icon of an app the person opened, where none is kept yet. Until
    /// Library had been looked at for a while, a pinned app showed a globe
    /// however often it was opened.
    func keepIcon(from page: WKWebView, of app: URL) async {
        let file = icon(app)
        guard !FileManager.default.fileExists(atPath: file.path), let mark = await QuietAppIcon.read(from: page) else { return }
        await save(mark, to: file)
        revisions[app.absoluteString, default: 0] += 1
    }

    /// Those pinned in the sidebar come first: their icons show on every page.
    nonisolated static func order(_ apps: [QuietSiteApp], pinned: [URL]) -> [QuietSiteApp] {
        apps.filter { pinned.contains($0.url) } + apps.filter { !pinned.contains($0.url) }
    }

    private func save(_ data: Data?, to file: URL) async {
        guard let data else { return }
        let folder = folder
        await Task.detached(priority: .utility) {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }.value
    }

    /// An app that left the list takes its pictures with it.
    func removeOthers(than apps: [QuietSiteApp]) {
        let kept = Set(apps.flatMap { [picture($0.url, isDark: true), picture($0.url, isDark: false), icon($0.url)] }
            .map(\.lastPathComponent))
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for file in files where !kept.contains(file.lastPathComponent) { try? FileManager.default.removeItem(at: file) }
    }
}

/// An app's icon, asked of its own page.
@MainActor
enum QuietAppIcon {
    /// The page's own icon, drawn at one size whatever it is made of.
    static func read(from view: WKWebView) async -> Data? {
        let script = """
        const pick = s => [...document.querySelectorAll(s)].pop()?.href;
        const href = pick('link[rel~="apple-touch-icon"]') || pick('link[rel~="icon"]');
        if (!href) return null;
        const image = new Image();
        image.src = href;
        await Promise.race([image.decode(), new Promise((_, no) => setTimeout(no, 3000))]);
        const canvas = document.createElement('canvas');
        canvas.width = canvas.height = 144;
        const w = image.naturalWidth || 144, h = image.naturalHeight || 144, k = 144 / Math.max(w, h);
        canvas.getContext('2d').drawImage(image, (144 - w * k) / 2, (144 - h * k) / 2, w * k, h * k);
        return canvas.toDataURL('image/png');
        """
        let answer = try? await view.callAsyncJavaScript(script, contentWorld: .defaultClient) as? String
        guard let text = answer, let comma = text.firstIndex(of: ","), text.hasPrefix("data:image/png;base64") else { return nil }
        return Data(base64Encoded: String(text[text.index(after: comma)...]))
    }
}

/// Opens one page at a time in a web view nobody sees and takes its picture.
@MainActor
final class QuietCoverPainter: NSObject, WKNavigationDelegate {
    enum Result { case painted(UIImage, icon: Data?), signedOut, failed }
    private enum Load { case loaded, signedOut, failed }

    let view: WKWebView
    private var host: String?
    private var visit = 0
    private var waiting: CheckedContinuation<Load, Never>?

    override init() {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = QuietArtifactSite.webStore
        configuration.mediaTypesRequiringUserActionForPlayback = .all
        view = WKWebView(frame: CGRect(origin: .zero, size: QuietAppCovers.size), configuration: configuration)
        super.init()
        view.navigationDelegate = self
        view.isUserInteractionEnabled = false
        view.accessibilityElementsHidden = true
        view.scrollView.contentInsetAdjustmentBehavior = .never
        view.scrollView.showsVerticalScrollIndicator = false
        view.scrollView.showsHorizontalScrollIndicator = false
    }

    func paint(_ url: URL, isDark: Bool) async -> Result {
        view.overrideUserInterfaceStyle = isDark ? .dark : .light
        switch await load(url) {
        case .signedOut: return .signedOut
        case .failed: return .failed
        case .loaded: break
        }
        // Time for what the page draws itself, and its opening animation.
        try? await Task.sleep(for: .seconds(1.5))
        guard !Task.isCancelled else { return .failed }
        let configuration = WKSnapshotConfiguration()
        configuration.snapshotWidth = 320
        guard let image = try? await view.takeSnapshot(configuration: configuration) else { return .failed }
        return .painted(image, icon: await QuietAppIcon.read(from: view))
    }

    private func load(_ url: URL) async -> Load {
        host = url.host
        visit += 1
        let current = visit
        let limit = Task {
            try? await Task.sleep(for: .seconds(20))
            if current == visit { finish(.failed) }
        }
        defer { limit.cancel() }
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                // One a cancelled load left waiting ends here, failed: its
                // own task is gone, and nothing else would ever answer it.
                finish(.failed)
                waiting = continuation
                loading = view.load(URLRequest(url: url))
            }
        } onCancel: {
            Task { @MainActor in
                guard current == self.visit else { return }
                self.view.stopLoading()
                self.finish(.failed)
            }
        }
    }

    /// The page being loaded, to tell its callbacks from an earlier one's.
    private var loading: WKNavigation?

    private func finish(_ result: Load) {
        waiting?.resume(returning: result)
        waiting = nil
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard action.targetFrame?.isMainFrame != false else { return .allow }
        guard let target = action.request.url, target.scheme == "https", target.host == host,
              !QuietArtifactSite.isSignIn(target, on: host) else {
            finish(action.request.url.map { QuietArtifactSite.isSignIn($0, on: host) } == true ? .signedOut : .failed)
            return .cancel
        }
        return .allow
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        guard response.isForMainFrame else { return .allow }
        let status = (response.response as? HTTPURLResponse)?.statusCode ?? 200
        guard response.canShowMIMEType, status < 400 else {
            finish(.failed)
            return .cancel
        }
        return .allow
    }

    // Each answers for the page being loaded now only: the page before it,
    // stopped for this one, reported its failure late and had this one
    // marked as unreadable until the next launch.
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if navigation === loading { finish(.loaded) }
    }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        if navigation === loading { finish(.failed) }
    }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        // Replaced by the next page: that one answers for itself.
        if navigation === loading, (error as NSError).code != NSURLErrorCancelled { finish(.failed) }
    }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { finish(.failed) }
}

private struct QuietPaintsCovers: ViewModifier {
    let apps: [QuietSiteApp]
    let isReady: Bool
    @State private var painter: QuietCoverPainter?
    @Environment(\.colorScheme) private var colorScheme

    private struct Key: Equatable {
        let apps: [QuietSiteApp]
        let isReady: Bool
        let isDark: Bool
    }

    func body(content: Content) -> some View {
        content
            .background(alignment: .topLeading) {
                // A web view draws only while it is on screen: it stands
                // behind the page's own background.
                ZStack(alignment: .topLeading) {
                    if let painter {
                        Canvas(view: painter.view)
                            .frame(width: QuietAppCovers.size.width, height: QuietAppCovers.size.height)
                            .fixedSize()
                    }
                    QuietTheme.background
                }
                .clipped()
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            .task(id: Key(apps: apps, isReady: isReady, isDark: colorScheme == .dark)) {
                guard isReady else { return }
                #if DEBUG
                if QuietUITestFixture.siteApps != nil { return }
                #endif
                let painter = painter ?? QuietCoverPainter()
                self.painter = painter
                await QuietAppCovers.shared.paint(apps, isDark: colorScheme == .dark, with: painter)
                if !Task.isCancelled { self.painter = nil }
            }
    }

    private struct Canvas: UIViewRepresentable {
        let view: WKWebView
        func makeUIView(context: Context) -> WKWebView { view }
        func updateUIView(_ view: WKWebView, context: Context) {}
    }
}

extension View {
    /// Takes the missing pictures while this page shows.
    func quietPaintsCovers(of apps: [QuietSiteApp], isReady: Bool) -> some View {
        modifier(QuietPaintsCovers(apps: apps, isReady: isReady))
    }
}
