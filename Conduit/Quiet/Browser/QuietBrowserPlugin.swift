import Foundation

/// The host's half of fitting the page (host/quiet_browser), put there by
/// Hermes' own plugin installer.
@MainActor
struct QuietBrowserPlugin {
    static let name = "quiet_browser"

    /// Where Hermes clones it from, as `owner/repository#folder`. Nil until
    /// it is published: Hermes installs from a git repository only.
    static var source: String? {
        #if DEBUG
        if let sample = UserDefaults.standard.string(forKey: "quiet.browser.plugin") { return sample }
        #endif
        return nil
    }

    /// `plugins.manage` for the agent's profile.
    let manage: (_ action: String, _ params: [String: Any]) async throws -> [String: Any]

    /// Installs it and turns it on, or only turns it on when it is there.
    func install() async throws {
        let rows = try await manage("list", [:])["plugins"] as? [[String: Any]] ?? []
        if rows.contains(where: { $0["name"] as? String == Self.name }) {
            _ = try await manage("toggle", ["name": Self.name, "enable": true])
        } else if let source = Self.source {
            _ = try await manage("install", ["identifier": source, "enable": true])
        }
    }
}
