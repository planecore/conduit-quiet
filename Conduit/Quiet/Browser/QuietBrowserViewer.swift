import SwiftUI
import WebKit

/// Where the agent's browser can be watched: the noVNC page of the Camofox
/// server, at an address the person gives in Settings. Hermes itself only
/// knows it as an address on its own host.
enum QuietBrowserAddress {
    static let key = "quiet.browser.address"

    static func base(_ defaults: UserDefaults = .standard) -> URL? {
        defaults.string(forKey: key).flatMap(url)
    }

    /// Only https: whoever reaches this page drives the browser.
    static func url(_ typed: String) -> URL? {
        #if DEBUG
        // A stand-in on this Mac, for simulator checks.
        if let local = URL(string: typed), local.scheme == "http", local.host == "127.0.0.1" { return local }
        #endif
        return QuietArtifactSite.url(typed)
    }

    /// noVNC's own page and settings. It always opens to look only.
    static func page(_ base: URL) -> URL {
        base.appending(path: "vnc.html").appending(queryItems: [
            .init(name: "autoconnect", value: "true"),
            .init(name: "reconnect", value: "true"),
            .init(name: "reconnect_delay", value: "2000"),
            .init(name: "resize", value: "scale"),
            .init(name: "view_only", value: "true"),
        ])
    }
}

/// The browser's screen as noVNC draws it, and who drives it from here.
@MainActor
final class QuietBrowserViewer: NSObject, ObservableObject, WKNavigationDelegate {
    enum Phase: Equatable {
        case connecting, live
        /// It wants the viewer's password, in its own page.
        case locked
        /// Cloudflare Access wants a sign-in first.
        case signedOut
        /// The page is there and the browser isn't: it closes when idle.
        case closed
        case unreachable
    }

    @Published private(set) var phase = Phase.connecting
    @Published private(set) var hasControl = false

    let base: URL
    let view: WKWebView
    private var watch: Task<Void, Never>?
    private var connectingSince = Date()

    /// How long it may try before it says the browser is closed.
    static let patience: TimeInterval = 10

    init(base: URL) {
        self.base = base
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = QuietArtifactSite.webStore
        configuration.userContentController.addUserScript(WKUserScript(
            source: Self.look, injectionTime: .atDocumentEnd, forMainFrameOnly: true
        ))
        view = WKWebView(frame: .zero, configuration: configuration)
        super.init()
        view.navigationDelegate = self
        view.isOpaque = false
        view.backgroundColor = .clear
        view.scrollView.isScrollEnabled = false
        view.scrollView.contentInsetAdjustmentBehavior = .never
    }

    /// noVNC's bar (its keyboard, keys and clipboard) shows only in control,
    /// and the page shows through around the screen.
    private static let look = """
    const style = document.createElement('style');
    style.textContent = 'html:not(.quiet-control) #noVNC_control_bar_anchor, #noVNC_status { display: none !important; }'
      + '#noVNC_control_bar_anchor { left: var(--quiet-left, 0px) !important; right: auto !important; }'
      + 'html, body, #noVNC_container, #noVNC_container > div { background: transparent !important; }';
    document.head.appendChild(style);
    """

    private static let read = """
    (() => {
      const root = document.documentElement.classList;
      const asks = document.querySelector('#noVNC_credentials_dlg.noVNC_open, #noVNC_password_dlg.noVNC_open');
      const only = document.getElementById('noVNC_setting_view_only');
      return [asks ? 'locked' : root.contains('noVNC_connected') ? 'live' : 'connecting', !!only && !only.checked];
    })()
    """

    /// As if the person had set noVNC's own "View only": it takes effect at
    /// once, without connecting again.
    private static func control(_ on: Bool) -> String {
        """
        (() => {
          const only = document.getElementById('noVNC_setting_view_only');
          if (!only) return false;
          only.checked = \(!on);
          only.dispatchEvent(new Event('change'));
          document.documentElement.classList.toggle('quiet-control', \(on));
          return !only.checked;
        })()
        """
    }

    func open() {
        phase = .connecting
        hasControl = false
        connectingSince = .now
        view.load(URLRequest(url: QuietBrowserAddress.page(base), cachePolicy: .reloadIgnoringLocalCacheData))
        watch?.cancel()
        watch = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                guard let self, !Task.isCancelled else { return }
                await self.look()
            }
        }
    }

    func close() {
        watch?.cancel()
        watch = nil
        hasControl = false
        view.stopLoading()
        view.loadHTMLString("", baseURL: nil)
    }

    func takeControl(_ on: Bool) async {
        guard !on || phase == .live else { return }
        hasControl = (try? await view.evaluateJavaScript(Self.control(on)) as? Bool) ?? false
    }

    /// noVNC's bar sits at the page's edge, which may be out of sight.
    func keepBar(at left: CGFloat) {
        guard hasControl else { return }
        view.evaluateJavaScript("document.documentElement.style.setProperty('--quiet-left', '\(Int(left))px')")
    }

    func picture() async -> UIImage? {
        guard phase == .live, view.bounds.width > 0 else { return nil }
        return try? await view.takeSnapshot(configuration: nil)
    }

    private func look() async {
        guard phase != .signedOut, phase != .unreachable,
              let answer = try? await view.evaluateJavaScript(Self.read) as? [Any], answer.count == 2 else { return }
        let next: Phase
        switch answer[0] as? String {
        case "live": next = .live
        case "locked": next = .locked
        default:
            // A drop shows as connecting again; a long one as closed.
            if phase == .live || phase == .locked { connectingSince = .now }
            next = Date.now.timeIntervalSince(connectingSince) > Self.patience ? .closed : .connecting
        }
        if phase != next { phase = next }
        let controls = next == .live && answer[1] as? Bool == true
        if hasControl != controls { hasControl = controls }
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let target = action.request.url else { return .cancel }
        if target.scheme == "about" { return .allow }
        guard action.targetFrame?.isMainFrame == true, target.host == base.host else {
            if target.host.map(QuietArtifactSite.isSignIn) == true { phase = .signedOut }
            return .cancel
        }
        return .allow
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        let status = (response.response as? HTTPURLResponse)?.statusCode ?? 200
        guard status >= 400 else { return .allow }
        phase = QuietArtifactSite.isSignedOut(status: status, location: nil) ? .signedOut : .unreachable
        return .cancel
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        let error = error as NSError
        guard error.code != NSURLErrorCancelled, !(error.domain == "WebKitErrorDomain" && error.code == 102) else { return }
        phase = .unreachable
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { open() }
}

/// The browser's screen, as large as it is given.
struct QuietBrowserScreen: UIViewRepresentable {
    let viewer: QuietBrowserViewer

    func makeUIView(context: Context) -> WKWebView { viewer.view }
    func updateUIView(_ view: WKWebView, context: Context) {}
}
