import SwiftUI

/// Links to the person's own artifacts, by the list of the site last read. A
/// tap opens the app where Library does, and its name stands for its address.
@MainActor
final class QuietAppLinks: ObservableObject {
    static let shared = QuietAppLinks()

    /// The site as last read. It may call itself something else than the
    /// address it is reached by, such as Tailscale's.
    struct Site: Codable, Equatable {
        let base: URL
        let apps: [QuietSiteApp]
        var hosts: [String]?
    }

    @Published private(set) var site: Site?
    private var asked: [URL: Date] = [:]

    init(site: Site? = nil) { self.site = site }

    /// Another list was read, or the address changed.
    func keep(_ site: Site?) {
        if self.site != site { self.site = site }
    }

    /// The link at the address the site is reached by; nil when it leads elsewhere.
    private func own(_ link: URL) -> URL? {
        guard let site, let host = link.host()?.lowercased() else { return nil }
        if host == site.base.host(), link.port == site.base.port, link.scheme?.lowercased() == "https" { return link }
        return site.hosts?.contains(host) == true ? QuietArtifactSite.page(link.absoluteString, on: site.base) : nil
    }

    func app(at link: URL) -> QuietSiteApp? {
        own(link).flatMap { link in site.flatMap { QuietArtifactSite.app(at: link, among: $0.apps) } }
    }

    /// The page Library would open for this link. One the list doesn't have
    /// yet opens too: the agent may have just made it.
    func space(at link: URL) -> QuietSpace? {
        guard let link = own(link) else { return nil }
        let folders = link.pathComponents.filter { $0 != "/" }
        if let app = app(at: link) {
            var space = QuietSpace(app)
            let top = app.url.pathComponents.filter { $0 != "/" }
            // A place inside the app.
            if folders.starts(with: top), folders.count > top.count || link.query() != nil || link.fragment() != nil {
                space.url = link
            }
            return space
        }
        let isPublic = folders.first == "public"
        guard let name = isPublic ? folders.dropFirst().first : folders.first,
              name != "share", name != "public", !name.hasPrefix("_"), !name.contains(".") else { return nil }
        return QuietSpace(QuietSiteApp(
            name: name, title: name.replacingOccurrences(of: "-", with: " "), detail: "", isPublic: isPublic, url: link, updated: nil
        ))
    }

    /// The words with each listed app's bare address read as its name. Code,
    /// HTML and links with words of their own stay as they are.
    func naming(_ words: String) -> String {
        guard let site, !site.apps.isEmpty,
              ([site.base.host() ?? ""] + (site.hosts ?? [])).contains(where: { words.localizedCaseInsensitiveContains($0) })
        else { return words }
        let pattern = /```[\s\S]*?(?:```|$)|`[^`\n]*`|\]\([^)\n]*\)|https:\/\/[^\s<>()\[\]"'`*|]+/.ignoresCase()
        return words.replacing(pattern) { match in
            let found = match.output
            guard found.lowercased().hasPrefix("https://"), Self.standsAlone(match.range.lowerBound, in: words) else { return String(found) }
            let end = found.lastIndex { !".,;:!?…".contains($0) } ?? found.startIndex
            guard let url = URL(string: String(found[...end])), let app = self.app(at: url) else { return String(found) }
            let name = app.title.filter { !"[]|`*_\\<>".contains($0) }
            return "[\(name)](\(url.absoluteString))\(found[found.index(after: end)...])"
        }
    }

    /// After a space, a colon or an opening mark: not a link's own words, and
    /// not an address inside HTML.
    private static func standsAlone(_ index: String.Index, in words: String) -> Bool {
        guard index > words.startIndex else { return true }
        let before = words[words.index(before: index)]
        return before.isWhitespace || "(:*_".contains(before)
    }

    /// A link the list can't place: an app made since, or the site by a name of
    /// its own that wasn't read yet. Asked again at most once a minute.
    func look(for link: URL, now: Date = Date()) async {
        guard let base = site?.base, app(at: link) == nil, own(link) != nil || site?.hosts == nil else { return }
        // Until the site's names are known, one answer serves every link.
        let key = site?.hosts == nil ? base : link
        guard asked[key].map({ now.timeIntervalSince($0) > 60 }) ?? true else { return }
        asked[key] = now
        let cookie = await QuietAccessCookie.current(host: base.host() ?? "")
        guard let read = try? await QuietArtifactSite.list(base: base, cookie: cookie), base == site?.base else { return }
        QuietAppsModel.keep(read)
    }
}
