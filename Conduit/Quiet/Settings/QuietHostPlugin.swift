import Foundation

/// A Hermes plugin Quiet can put in place itself, by Hermes' own installer.
struct QuietHostPlugin {
    enum State: Equatable { case missing, off, on }
    struct Refused: LocalizedError {
        let message: String?
        var errorDescription: String? { message ?? String(localized: "Hermes didn't make the change.") }
    }

    let name: String
    /// Where Hermes clones it from, as `owner/repository`: it installs from a
    /// git repository only.
    let source: String
    /// Whether that repository is there. Until it is, nothing offers to
    /// install from it.
    var isPublished = true
    /// The one commit of it to install, for a plugin that can do harm: what is
    /// pushed there later stays out. Nil for whatever is the newest.
    var commit: String?

    /// Whether the app may install it: from a repository that is there, and
    /// never at a commit that isn't one.
    var isOffered: Bool { isPublished && (commit.map(Self.isCommit) ?? true) }

    static func isCommit(_ text: String) -> Bool { text.wholeMatch(of: /[0-9a-f]{40}/) != nil && Set(text).count > 1 }

    /// `plugins.manage` for a profile.
    typealias Manage = @MainActor (_ action: String, _ params: [String: Any]) async throws -> [String: Any]

    /// Fits the agent's browser to the screen. A copy of the folder in host/.
    static var browser: QuietHostPlugin {
        let name = "hermes-plugin-conduit-quiet-browser"
        #if DEBUG
        if let sample = UserDefaults.standard.string(forKey: "quiet.browser.plugin") { return .init(name: name, source: sample) }
        #endif
        return .init(name: name, source: "planecore/\(name)")
    }

    /// The agent's own pages and small apps, on a site the person hosts.
    static let artifacts = QuietHostPlugin(name: "artifacts", source: "planecore/hermes-plugin-artifacts")

    /// Lets the agent write emails only the person can send. A copy of the folder in host/.
    static let mail = QuietHostPlugin(
        name: QuietMailPlugin.name, source: "planecore/\(QuietMailPlugin.name)", isPublished: mailIsPublished, commit: mailCommit
    )
    /// Whether the folder has its public copy at `mail.source`.
    private static let mailIsPublished = true
    /// The commit in `mail.source` this build goes with, all 40 characters of
    /// what `git rev-parse HEAD` says there, and a new one with each version
    /// of the plugin. Until it is filled in nothing offers to install it.
    private static let mailCommit = "91541ca208725be07f38f97c43466f85292437df"

    @MainActor
    func state(_ manage: Manage) async throws -> State {
        let rows = try await manage("list", [:])["plugins"] as? [[String: Any]] ?? []
        guard let row = rows.first(where: { $0["name"] as? String == name }) else { return .missing }
        // The gateway's own word for it; the dashboard calls it the other.
        return (row["status"] ?? row["runtime_status"]) as? String == "enabled" ? .on : .off
    }

    /// Installs it and turns it on, or only turns it on when it is there.
    @MainActor
    func install(_ manage: Manage) async throws {
        let isMissing = try await state(manage) == .missing
        guard !isMissing || isOffered else { throw Refused(message: nil) }
        var source: [String: Any] = ["identifier": source, "enable": true]
        source["ref"] = commit
        let answer = try await isMissing
            ? manage("install", source)
            : manage("toggle", ["name": name, "enable": true])
        if answer["ok"] as? Bool == false { throw Refused(message: answer["error"] as? String) }
    }
}

extension AppState {
    /// `plugins.manage` as `profile`; nil while there is no Hermes to ask.
    func quietPluginManager(profile: String) -> QuietHostPlugin.Manage? {
        guard isConnected, let client else { return nil }
        return { try await client.managePlugins(action: $0, profile: profile, params: $1) }
    }
}
