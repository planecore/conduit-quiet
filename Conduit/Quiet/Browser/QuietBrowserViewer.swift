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

    /// The viewer's password, once it was right. By address and port.
    static func password(_ base: URL) -> String? { passwords[name(base)] }
    static func keep(password: String?, for base: URL) { passwords[name(base)] = password }
    private static let passwords = QuietSecrets(service: "com.matan.quiet.browser", syncs: true)
    private static func name(_ base: URL) -> String { "\(base.host() ?? ""):\(base.port ?? 443)" }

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
        /// It wants the viewer's password.
        case locked
        /// Cloudflare Access wants a sign-in first.
        case signedOut
        /// The page is there and the browser isn't: it closes when idle.
        case closed
        case unreachable
    }

    @Published private(set) var phase = Phase.connecting
    @Published private(set) var hasControl = false
    /// The password given was turned down.
    @Published private(set) var refusedPassword = false
    /// The part of the stream to show.
    @Published private(set) var window = QuietBrowserWindow.unknown
    private var finder = QuietBrowserWindowFinder()

    /// Who can give the page another size; nil for a viewer that only looks.
    private let sizer: QuietBrowserSizer?
    private var sizing = QuietBrowserFit()
    private var fitted = CGSize.zero
    private(set) var hasResized = false
    /// The page is changing shape, with its last picture to show meanwhile.
    @Published private(set) var isSettling = false
    @Published private(set) var cover: UIImage?
    private var settling: Task<Void, Never>?
    /// Whether the page's selected field takes text, as last asked.
    @Published private(set) var fieldIsSelected = false
    private var fieldLook: Task<Void, Never>?
    /// Taps on the page while in control, which reach only the page.
    @Published private(set) var taps = 0
    private var cannotResize = false
    /// The host can't fit the page yet, and could.
    @Published private(set) var lacksPlugin = false
    /// It was installed just now, and Hermes still doesn't answer for it.
    @Published var needsRestart = false
    private var hasInstalled = false
    /// Until then the window may shrink at once: it was asked to.
    private var expectsChange = Date.distantPast

    /// To give when it asks, and the one it was given.
    private var password: String?
    private var given: String?

    let base: URL
    let view: WKWebView
    private var watch: Task<Void, Never>?
    private var connectingSince = Date()

    /// How long it may try before it says the browser is closed.
    static let patience: TimeInterval = 10

    init(base: URL, sizer: QuietBrowserSizer? = nil) {
        self.base = base
        self.sizer = sizer
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = QuietArtifactSite.webStore
        configuration.userContentController.addUserScript(WKUserScript(
            source: Self.look, injectionTime: .atDocumentEnd, forMainFrameOnly: true
        ))
        view = WKWebView(frame: .zero, configuration: configuration)
        super.init()
        configuration.userContentController.add(QuietBrowserTaps { [weak self] in
            self?.taps += 1
            self?.lookForField()
        }, name: "quietTap")
        view.navigationDelegate = self
        view.isOpaque = false
        view.backgroundColor = .clear
        view.scrollView.isScrollEnabled = false
        view.scrollView.contentInsetAdjustmentBehavior = .never
    }

    /// noVNC's own bar never shows, and the page shows through around the
    /// screen. Where a finger went down says which field the keys are for.
    private static let look = """
    const style = document.createElement('style');
    style.textContent = '#noVNC_control_bar_anchor, #noVNC_status { display: none !important; }'
      + 'html, body, #noVNC_container, #noVNC_container > div { background: transparent !important; }';
    document.head.appendChild(style);
    window.quietFingers = 0;
    for (const name of ['touchstart', 'touchend', 'touchcancel']) {
      window.addEventListener(name, (event) => {
        window.quietFingers = event.touches.length;
        const at = event.changedTouches[0];
        if (name === 'touchstart') {
          window.quietTouch = at.clientY;
          window.quietStart = event.touches.length === 1 ? [at.clientX, at.clientY] : null;
        } else if (name === 'touchend' && window.quietStart
                   && Math.hypot(at.clientX - window.quietStart[0], at.clientY - window.quietStart[1]) < 10) {
          window.webkit.messageHandlers.quietTap.postMessage(null);
        }
      }, true);
    }
    """

    private static let read = """
    (() => {
      const root = document.documentElement.classList;
      const asks = document.querySelector('#noVNC_credentials_dlg.noVNC_open, #noVNC_password_dlg.noVNC_open');
      const only = document.getElementById('noVNC_setting_view_only');
      const ended = document.querySelector('#noVNC_connect_dlg.noVNC_open');
      const state = asks ? 'locked' : ended ? 'ended' : root.contains('noVNC_connected') ? 'live' : 'connecting';
      return [state, !!only && !only.checked, state === 'live' ? found() : []];

      // The window's edges on a black screen. Each way is drawn small the
      // other way, so an edge is exact and there is little to read. A line
      // counts once it has more on it than a pointer would.
      function found() {
        const screen = document.querySelector('#noVNC_container canvas');
        if (!screen || !screen.width || !screen.height) return [];
        const lines = 128, enough = 4, w = screen.width, h = screen.height;
        const edges = (across) => {
          const small = window.quietSmall ??= document.createElement('canvas');
          small.width = across ? w : lines;
          small.height = across ? lines : h;
          const pen = small.getContext('2d', { willReadFrequently: true });
          pen.imageSmoothingEnabled = false;
          pen.drawImage(screen, 0, 0, small.width, small.height);
          const dots = pen.getImageData(0, 0, small.width, small.height).data;
          const length = across ? w : h;
          let first = -1, last = -1;
          for (let i = 0; i < length; i++) {
            let lit = 0;
            for (let j = 0; j < lines && lit < enough; j++) {
              const at = 4 * (across ? j * w + i : i * lines + j);
              if (dots[at] > 8 || dots[at + 1] > 8 || dots[at + 2] > 8) lit++;
            }
            if (lit < enough) continue;
            if (first < 0) first = i;
            last = i;
          }
          return [first, last + 1];
        };
        const [left, right] = edges(true), [top, bottom] = edges(false);
        return [w, h, left, top, right, bottom];
      }
    })()
    """

    /// As if the person had typed it in noVNC's own form.
    private static let unlock = """
    const field = document.getElementById('noVNC_password_input');
    const button = document.getElementById('noVNC_credentials_button');
    if (!field || !button) return false;
    field.value = password;
    button.click();
    return true;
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
          return !only.checked;
        })()
        """
    }

    func open() { open(with: QuietBrowserAddress.password(base)) }

    /// Tries a password the person typed, on a fresh connection: noVNC lets
    /// go of one whose password was wrong.
    func unlock(_ typed: String) {
        refusedPassword = false
        open(with: typed)
    }

    /// Counts the pages opened: a look at the last one ends without acting.
    private var opens = 0

    private func open(with password: String?) {
        opens += 1
        self.password = password
        given = nil
        phase = .connecting
        hasControl = false
        cannotResize = false
        fitted = .zero
        cover = nil
        // The first page to show is already the phone's shape.
        isSettling = sizer?.isReachable == true
        finder = QuietBrowserWindowFinder()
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
        settling?.cancel()
        fieldLook?.cancel()
        hasControl = false
        view.stopLoading()
        view.loadHTMLString("", baseURL: nil)
    }

    func takeControl(_ on: Bool) async {
        guard !on || phase == .live else { return }
        hasControl = (try? await view.evaluateJavaScript(Self.control(on)) as? Bool) ?? false
    }

    /// Keys as noVNC takes them from a phone's keyboard, in its own field.
    func press(_ keys: [String]) {
        guard hasControl, !keys.isEmpty else { return }
        view.callAsyncJavaScript(Self.keys, arguments: ["keys": keys], in: nil, in: .page)
        if keys.last == "Enter" { lookForField() }
    }

    private static let keys = """
    const field = document.getElementById('noVNC_keyboardinput');
    for (const key of keys) {
      field?.dispatchEvent(new KeyboardEvent('keydown', { key, code: 'Unidentified', bubbles: true, cancelable: true }));
    }
    """

    /// How far down the window the last touch was, from 0 to 1.
    func lastTouch() async -> CGFloat? {
        guard let y = try? await view.evaluateJavaScript("window.quietTouch") as? Double else { return nil }
        let scale = view.bounds.width / window.screen.width
        guard scale > 0 else { return nil }
        return min(1, max(0, (y / scale - window.frame.minY) / window.frame.height))
    }

    /// Puts the host's plugin in place, then the page may be fitted again.
    func installPlugin() async throws {
        if let manage = sizer?.plugins { try await QuietHostPlugin.browser.install(manage) }
        hasInstalled = true
        cannotResize = false
        lacksPlugin = false
    }

    /// The room is about to change shape, and so will the page: its last
    /// picture covers it meanwhile.
    func roomChanges() {
        guard hasResized, phase == .live else { return }
        startSettling()
    }

    private func startSettling() {
        guard !isSettling else { return }
        isSettling = true
        Task { cover = await picture() }
        waitToSettle()
    }

    /// Never for long: then the page shows as it is.
    private func waitToSettle() {
        settling?.cancel()
        settling = Task { [weak self] in
            guard (try? await Task.sleep(for: .seconds(4))) != nil else { return }
            self?.settle()
        }
    }

    private func settle() {
        settling?.cancel()
        isSettling = false
    }

    private let asksForSize = QuietLatestOnly()

    /// Asks for a page that makes the window the shape of `room`. Not under a
    /// finger; and it comes back here when the window it sees has changed.
    func fit(_ room: CGSize) async {
        guard phase == .live else { return }
        guard let sizer, sizer.isReachable, !cannotResize else { return settle() }
        // Folding and turning go through many sizes; a new window is only itself.
        guard (try? await Task.sleep(for: .milliseconds(fitted == room ? 100 : 350))) != nil else { return }
        while hasControl, (try? await view.evaluateJavaScript("window.quietFingers") as? Int) ?? 0 > 0 {
            guard (try? await Task.sleep(for: .milliseconds(200))) != nil else { return }
        }
        guard !Task.isCancelled else { return }
        fitted = room
        guard let page = sizing.page(for: room, window: window) else { return settle() }
        if hasResized { startSettling() }
        let before = window
        // Two sizes asked close together could reach the host the other way
        // round, and the page then kept the older shape.
        guard let answer = await asksForSize.run({ await sizer.send(page) }) else { return }
        switch answer {
        case .changed:
            hasResized = true
            expectsChange = .now.addingTimeInterval(3)
            // Looks closely, so the new page shows as soon as it is there.
            for _ in 0..<25 where window == before {
                guard (try? await Task.sleep(for: .milliseconds(100))) != nil else { return }
                await look()
            }
            if window == before { settle() }
        case .missing:
            cannotResize = true
            // An older Hermes takes a new plugin's routes in at its start only.
            needsRestart = hasInstalled
            lacksPlugin = !hasInstalled && sizer.plugins != nil
            settle()
        case .unsupported:
            cannotResize = true
            settle()
        case .notNow: settle()
        }
    }

    // MARK: Which taps are for typing

    /// After a tap or Return, whether the page has a text field selected.
    /// Some pages take a moment, so a no is asked again.
    private func lookForField() {
        guard hasControl, let sizer, sizer.isReachable, !cannotResize else { return }
        fieldLook?.cancel()
        fieldLook = Task { [weak self] in
            for wait in [200, 600] {
                guard (try? await Task.sleep(for: .milliseconds(wait))) != nil else { return }
                let answer = await sizer.isTyping()
                guard let self, !Task.isCancelled, self.hasControl, let answer else { return }
                self.fieldIsSelected = answer
                if answer { return }
            }
        }
    }

    func picture() async -> UIImage? {
        guard phase == .live, view.bounds.width > 0 else { return nil }
        let scale = view.bounds.width / window.screen.width
        let part = WKSnapshotConfiguration()
        part.rect = window.frame.applying(CGAffineTransform(scaleX: scale, y: scale))
        return try? await view.takeSnapshot(configuration: part)
    }

    private func look() async {
        let page = opens
        guard phase != .signedOut, phase != .unreachable,
              let answer = try? await view.evaluateJavaScript(Self.read) as? [Any], answer.count == 3,
              // The answer is the page's that was open when it was asked. A
              // password typed meanwhile opened another: "locked" from the
              // old one used the password up on a page being replaced, and
              // the sheet came back after a right one.
              page == opens else { return }
        let next: Phase
        switch answer[0] as? String {
        case "live":
            next = .live
            if refusedPassword { refusedPassword = false }
            if let given {
                if QuietBrowserAddress.password(base) != given { QuietBrowserAddress.keep(password: given, for: base) }
                self.given = nil
            }
        case "locked":
            if let password {
                self.password = nil
                given = password
                connectingSince = .now
                next = .connecting
                _ = try? await view.callAsyncJavaScript(Self.unlock, arguments: ["password": password], contentWorld: .page)
            } else {
                next = .locked
            }
        case "ended" where given != nil:
            given = nil
            refusedPassword = true
            next = .locked
        // Waits for another; what the page does meanwhile says nothing new.
        case "ended" where refusedPassword: next = .locked
        default:
            // A drop shows as connecting again; a long one as closed.
            if phase == .live || phase == .locked { connectingSince = .now }
            next = Date.now.timeIntervalSince(connectingSince) > Self.patience ? .closed : .connecting
        }
        if next == .live, let seen = (answer[2] as? [Double]).flatMap(QuietBrowserWindow.init) {
            finder.see(seen, isHeld: hasControl, isExpected: Date.now < expectsChange)
            if let found = finder.window, window != found { window = found }
        }
        if phase != next {
            phase = next
            if next == .live, isSettling { waitToSettle() }
        }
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

/// The page's word that a finger tapped it. A web view keeps its handlers,
/// so this one doesn't keep the viewer.
private final class QuietBrowserTaps: NSObject, WKScriptMessageHandler {
    let tapped: @MainActor () -> Void
    init(tapped: @escaping @MainActor () -> Void) { self.tapped = tapped }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) { tapped() }
}

/// The browser's screen, as large as it is given.
struct QuietBrowserScreen: UIViewRepresentable {
    let viewer: QuietBrowserViewer

    func makeUIView(context: Context) -> WKWebView { viewer.view }
    func updateUIView(_ view: WKWebView, context: Context) {}
}
