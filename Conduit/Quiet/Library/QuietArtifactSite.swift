import Foundation
import Security
import WebKit

/// One page on the person's artifacts site, as its list gives it.
struct QuietSiteApp: Codable, Identifiable, Equatable {
    let name: String
    let title: String
    let detail: String
    let isPublic: Bool
    let url: URL
    let updated: Date?

    var id: String { name }
}

/// The artifacts site (planecore/hermes-plugin-artifacts): `GET /_api/list`,
/// behind Cloudflare Access, the site's own password or Tailscale. Read only;
/// everything else stays in the site's own dashboard.
enum QuietArtifactSite {
    static let addressKey = "quiet.artifacts.address"

    /// The site's address from Settings, https only. None until it's typed in.
    static func base(_ defaults: UserDefaults = .standard) -> URL? {
        defaults.string(forKey: addressKey).flatMap(url)
    }

    static func url(_ typed: String) -> URL? {
        let typed = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        // "artifacts.example.com" alone is an address too.
        guard let parts = URLComponents(string: typed.contains("://") ? typed : "https://\(typed)"),
              parts.scheme?.lowercased() == "https", let host = parts.host, !host.isEmpty else { return nil }
        var clean = URLComponents()
        clean.scheme = "https"
        clean.host = host.lowercased()
        clean.port = parts.port
        return clean.url
    }

    enum Failure: Error, Equatable { case signedOut, unreadable }

    /// A redirect to Cloudflare's sign-in, or a refusal.
    static func isSignedOut(status: Int, location: String?) -> Bool {
        if status == 401 || status == 403 { return true }
        guard (300..<400).contains(status), let host = location.flatMap(URL.init(string:))?.host else { return false }
        return isSignIn(host: host)
    }

    static func isSignIn(host: String) -> Bool {
        host == "cloudflareaccess.com" || host.hasSuffix(".cloudflareaccess.com")
    }

    /// Cloudflare's sign-in, or the site's own.
    static func isSignIn(_ url: URL, on site: String?) -> Bool {
        guard let host = url.host() else { return false }
        return isSignIn(host: host) || (host == site && url.path() == "/_login")
    }

    /// Newest first. Rows it can't read are left out. The site names itself in
    /// its links, so one reached by another address, such as Tailscale's, is
    /// opened there too.
    static func decode(_ data: Data, base: URL) throws -> [QuietSiteApp] {
        guard let rows = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { throw Failure.unreadable }
        return rows.compactMap { row -> QuietSiteApp? in
            guard let name = row["name"] as? String, !name.isEmpty,
                  let url = (row["url"] as? String).flatMap({ page($0, on: base) }) else { return nil }
            let title = (row["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return QuietSiteApp(
                name: name, title: title.isEmpty ? name : title, detail: row["description"] as? String ?? "",
                isPublic: row["public"] as? Bool ?? false, url: url,
                updated: (row["updated"] as? String).flatMap(date)
            )
        }
        .sorted { ($0.updated ?? .distantPast) > ($1.updated ?? .distantPast) }
    }

    /// A page the site lists, at the address the site was reached by.
    static func page(_ listed: String, on base: URL) -> URL? {
        guard let url = URL(string: listed, relativeTo: base)?.absoluteURL, url.scheme == "https",
              var parts = URLComponents(url: url, resolvingAgainstBaseURL: true) else { return nil }
        parts.host = base.host
        parts.port = base.port
        parts.user = nil
        parts.password = nil
        return parts.url
    }

    /// The app whose own address, public or not, the link is in.
    static func app(at link: URL, among apps: [QuietSiteApp]) -> QuietSiteApp? {
        let folders = link.pathComponents.filter { $0 != "/" }
        return apps.first { app in
            let own = app.url.pathComponents.filter { $0 != "/" }
            return app.url.host() == link.host() && !own.isEmpty && folders.starts(with: own)
        } ?? apps.first { $0.url.host() == link.host() && ["public", "share"].contains(folders.first) && folders.dropFirst().first == $0.name }
    }

    /// The site writes its times without a zone: they are Jerusalem's.
    static func date(_ raw: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Asia/Jerusalem")
        // Fractions of a second don't matter here.
        let whole = raw.replacing(/\.\d+/, with: "")
        for format in ["yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd'T'HH:mm:ssXXXXX", "yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd'T'HH:mm"] {
            formatter.dateFormat = format
            if let date = formatter.date(from: whole) { return date }
        }
        return nil
    }

    /// What the site calls itself in its links, when it was reached by another address.
    static func otherHosts(_ data: Data, base: URL) -> [String] {
        let rows = (try? JSONSerialization.jsonObject(with: data) as? [[String: Any]]) ?? []
        let hosts = rows.compactMap { ($0["url"] as? String).flatMap(URL.init(string:))?.host()?.lowercased() }
        return Set(hosts).subtracting([base.host() ?? ""]).sorted()
    }

    static func list(base: URL, cookie: String?) async throws -> QuietAppLinks.Site {
        var request = URLRequest(url: base.appending(path: "_api/list"), timeoutInterval: 20)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpShouldHandleCookies = false
        if let cookie { request.setValue(cookie, forHTTPHeaderField: "Cookie") }
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request, delegate: NoRedirects())
        guard let response = response as? HTTPURLResponse else { throw Failure.unreadable }
        if isSignedOut(status: response.statusCode, location: response.value(forHTTPHeaderField: "Location")) {
            throw Failure.signedOut
        }
        guard response.statusCode == 200 else { throw Failure.unreadable }
        return .init(base: base, apps: try decode(data, base: base), hosts: otherHosts(data, base: base))
    }

    /// Cloudflare answers a signed-out request with a redirect; following it
    /// would only fetch its sign-in page, and carry the cookie there.
    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest) async -> URLRequest? { nil }
    }

    /// The site's own web storage, shared by the sign-in and every page of
    /// it, and by the agent's browser, so one Cloudflare sign-in does both.
    @MainActor static let webStore = WKWebsiteDataStore(
        forIdentifier: UUID(uuidString: "8F0B6C1E-52C3-4B0C-9D7A-51A7E3C0A1F2")!
    )
}

/// The site's sign-in, Cloudflare Access's or its own, on this device only:
/// what the `Cookie` header says.
enum QuietAccessCookie {
    static let cloudflare = "CF_Authorization"
    static let names = [cloudflare, "artifacts_session"]
    private static let kept = QuietSecrets(service: "com.matan.quiet.artifacts")

    /// The newest sign-in: the web pages renew theirs by themselves, and it
    /// is there even when the Keychain couldn't be written.
    @MainActor static func current(host: String) async -> String? {
        header(in: await QuietArtifactSite.webStore.httpCookieStore.allCookies(), host: host) ?? load(host: host)
    }

    static func load(host: String) -> String? {
        kept[host].map { kept in
            // Kept before the site had a sign-in of its own: only the value.
            names.contains { kept.hasPrefix("\($0)=") } ? kept : "\(cloudflare)=\(kept)"
        }
    }
    static func save(_ value: String, host: String) { kept[host] = value }
    static func delete(host: String) { kept[host] = nil }

    /// The site's own cookies among the web view's, not the sign-in page's.
    static func header(in cookies: [HTTPCookie], host: String, now: Date = Date()) -> String? {
        let found = names.compactMap { name in
            cookies.first {
                $0.name == name && !$0.value.isEmpty && ($0.expiresDate.map { $0 > now } ?? true)
                    && ($0.domain == host || $0.domain == ".\(host)")
            }
        }
        return found.isEmpty ? nil : found.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
    }
}

/// The Apps list: what was kept shows at once, then what the site has.
@MainActor
final class QuietAppsModel: ObservableObject {
    enum Phase: Equatable { case loading, ready, noAddress, signedOut, failed }

    @Published private(set) var apps: [QuietSiteApp] = []
    @Published private(set) var phase = Phase.loading
    @Published var asksSignIn = false
    private(set) var base = QuietArtifactSite.base()
    /// The sheet comes up by itself once a launch; after that the button asks.
    private var hasAsked = false

    private static var file: URL { URL.cachesDirectory.appending(path: "Quiet/apps.json") }

    init() { readKept() }

    private func readKept() {
        apps = Self.readKept(base)?.apps ?? []
    }

    /// What was kept of this site, handed to the links in the chats too.
    private static func readKept(_ base: URL?) -> QuietAppLinks.Site? {
        #if DEBUG
        if let samples = QuietUITestFixture.siteApps, let base = samples.first.flatMap({ URL(string: "/", relativeTo: $0.url)?.absoluteURL }) {
            let site = QuietAppLinks.Site(base: base, apps: samples)
            QuietAppLinks.shared.keep(site)
            return site
        }
        #endif
        var site = base.map { QuietAppLinks.Site(base: $0, apps: []) }
        if let data = try? Data(contentsOf: file), let kept = try? JSONDecoder().decode(QuietAppLinks.Site.self, from: data),
           kept.base == base { site = kept }
        QuietAppLinks.shared.keep(site)
        return site
    }

    static func keep(_ site: QuietAppLinks.Site) {
        QuietAppLinks.shared.keep(site)
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(site).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    func load() async {
        #if DEBUG
        if let samples = QuietUITestFixture.siteApps {
            apps = samples
            phase = .ready
            return
        }
        #endif
        let now = QuietArtifactSite.base()
        if now != base {
            base = now
            apps = []
            phase = .loading
            hasAsked = false
            readKept()
        }
        guard let now else {
            phase = .noAddress
            return
        }
        let host = now.host ?? ""
        do {
            let read = try await QuietArtifactSite.list(base: now, cookie: QuietAccessCookie.current(host: host))
            guard now == base else { return }
            apps = read.apps
            phase = .ready
            Self.keep(read)
        } catch QuietArtifactSite.Failure.signedOut {
            guard now == base else { return }
            phase = .signedOut
            if !hasAsked {
                hasAsked = true
                asksSignIn = true
            }
        } catch {
            guard now == base, !Task.isCancelled else { return }
            phase = .failed
        }
    }

    func signedIn(_ cookie: String) async {
        QuietAccessCookie.save(cookie, host: base?.host ?? "")
        asksSignIn = false
        await load()
    }
}
