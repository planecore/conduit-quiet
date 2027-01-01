import SwiftUI
import WebKit

/// A page of the artifacts site, or its sign-in, in the site's own storage.
struct QuietSiteWebView: UIViewRepresentable {
    let url: URL
    /// Another number draws the page again.
    var reloads = 0
    /// The sign-in: Cloudflare's pages are where it goes.
    var isSignIn = false
    var onSignedOut: () -> Void = {}
    var onSignedIn: (String) -> Void = { _ in }
    var onFailed: (Bool) -> Void = { _ in }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = QuietArtifactSite.webStore
        configuration.allowsInlineMediaPlayback = true
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = context.coordinator
        view.uiDelegate = context.coordinator
        view.allowsBackForwardNavigationGestures = true
        view.isOpaque = false
        view.backgroundColor = .clear
        if !isSignIn {
            let refresh = UIRefreshControl()
            refresh.addTarget(context.coordinator, action: #selector(Coordinator.refresh(_:)), for: .valueChanged)
            view.scrollView.refreshControl = refresh
        }
        context.coordinator.follow(view)
        context.coordinator.reloads = reloads
        view.load(URLRequest(url: url))
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        let shown = context.coordinator.parent.url
        context.coordinator.parent = self
        if shown != url || context.coordinator.reloads != reloads {
            context.coordinator.reloads = reloads
            // The page itself, wherever a link inside it led.
            view.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData))
        }
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        var parent: QuietSiteWebView
        weak var view: WKWebView?
        var reloads = 0
        private var isDone = false
        private var pageColor: NSKeyValueObservation?

        init(_ parent: QuietSiteWebView) { self.parent = parent }

        /// Keeps the page's own color in the margins above and below it.
        func follow(_ view: WKWebView) {
            self.view = view
            pageColor = view.observe(\.underPageBackgroundColor) { [weak self] view, _ in
                MainActor.assumeIsolated { self?.showPageColor(view) }
            }
        }

        private func showPageColor(_ view: WKWebView) {
            guard view.url != nil, !view.isLoading else { return }
            view.isOpaque = true
            view.backgroundColor = view.underPageBackgroundColor
            view.scrollView.backgroundColor = view.underPageBackgroundColor
        }

        @objc func refresh(_ control: UIRefreshControl) {
            if view?.url == nil { view?.load(URLRequest(url: parent.url)) } else { view?.reload() }
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard let target = action.request.url else { return .cancel }
            guard action.targetFrame?.isMainFrame != false else { return .allow }
            if parent.isSignIn { return ["https", "about"].contains(target.scheme) ? .allow : .cancel }
            if QuietArtifactSite.isSignIn(target, on: parent.url.host) {
                parent.onSignedOut()
                return .cancel
            }
            // A link that leaves the site opens where links open.
            if action.navigationType == .linkActivated, target.host != parent.url.host {
                if ["https", "http", "mailto", "tel"].contains(target.scheme) { QuietLinks.open(target) }
                return .cancel
            }
            return .allow
        }

        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                     for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            guard let target = action.request.url else { return nil }
            if parent.isSignIn || target.host == parent.url.host {
                webView.load(action.request)
            } else if target.scheme == "https" || target.scheme == "http" {
                QuietLinks.open(target)
            }
            return nil
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            webView.scrollView.refreshControl?.endRefreshing()
            showPageColor(webView)
            parent.onFailed(false)
            if !parent.isSignIn, webView.url?.host == parent.url.host {
                Task { [app = parent.url] in await QuietAppCovers.shared.keepIcon(from: webView, of: app) }
            }
            guard parent.isSignIn, !isDone, let host = parent.url.host, webView.url?.host == host,
                  // The site's own form, with an old sign-in still kept.
                  webView.url?.path() != "/_login" else { return }
            Task {
                let cookies = await webView.configuration.websiteDataStore.httpCookieStore.allCookies()
                guard !isDone, let value = QuietAccessCookie.header(in: cookies, host: host) else { return }
                isDone = true
                parent.onSignedIn(value)
            }
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            fail(webView, error)
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            fail(webView, error)
        }

        private func fail(_ webView: WKWebView, _ error: Error) {
            webView.scrollView.refreshControl?.endRefreshing()
            let error = error as NSError
            // Replaced by another load, or turned away above.
            guard error.code != NSURLErrorCancelled, !(error.domain == "WebKitErrorDomain" && error.code == 102) else { return }
            parent.onFailed(true)
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { webView.reload() }
    }
}

/// The site's sign-in page, Cloudflare Access's or its own, on this device only.
struct QuietSiteSignIn: View {
    let base: URL
    var title: LocalizedStringKey = "Sign in to your Artifacts"
    let signedIn: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var failed = false
    @State private var reloads = 0

    var body: some View {
        NavigationStack {
            QuietSiteWebView(url: base, reloads: reloads, isSignIn: true, onSignedIn: signedIn, onFailed: { failed = $0 })
                .ignoresSafeArea(edges: .bottom)
                .overlay {
                    if failed {
                        ContentUnavailableView {
                            Label("Couldn't open the sign-in", systemImage: "wifi.exclamationmark")
                        } actions: {
                            Button("Try again") { reloads += 1 }
                        }
                        .background(QuietTheme.background)
                    }
                }
                .navigationTitle(Text(title))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .presentationDetents([.large]).quietGrabber()
    }
}
