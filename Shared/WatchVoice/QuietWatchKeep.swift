import Foundation

extension WatchPhoneContext {
    /// Conduit on the iPhone has nobody signed in.
    var quietNeedsPhone: Bool {
        quietSignedOut == true || (activeDashboardID == nil && agents?.isEmpty != false)
    }

    /// Whose chats the Watch may keep: the dashboard, and the sign-in there.
    /// A dashboard keeps its id through a sign-out, and the next person to
    /// sign in to it found the last one's chats. Nil with nobody signed in.
    var quietAccount: String? {
        guard !quietNeedsPhone else { return nil }
        return (activeDashboardID ?? "") + (quietSignOuts.map { "#\($0)" } ?? "")
    }

    /// As it goes to the Watch. A Watch app from before `quietSignedOut`
    /// takes an iPhone without a dashboard and bots for a signed-out one,
    /// and lets the chats go; told of the dashboard alone, it kept them.
    /// The Watch's app can be hours behind the iPhone's.
    var quietToldToAnyWatch: Self {
        guard quietSignedOut == true else { return self }
        var told = self
        (told.activeDashboardID, told.agents) = (nil, nil)
        return told
    }
}

/// Each bot's chat as the Watch last saw it, kept on the Watch. Opened with
/// the iPhone away or still waking Conduit, a chat was a spinner over
/// nothing. Newer words take its place as soon as the iPhone answers.
struct QuietWatchKeep {
    let folder: URL

    init(folder: URL = URL.cachesDirectory.appending(path: "quiet-chats")) { self.folder = folder }

    /// A bot of another dashboard may go by the same name.
    private func file(_ agent: String, _ dashboard: String?) -> URL {
        folder.appending(path: Self.encoded("\(dashboard ?? "")|\(agent)") + ".json")
    }

    private static func encoded(_ text: String) -> String {
        text.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "chat"
    }

    func messages(of agent: String, on dashboard: String?) -> [QuietWatchWire.Message] {
        guard let data = try? Data(contentsOf: file(agent, dashboard)) else { return [] }
        return (try? JSONDecoder().decode([QuietWatchWire.Message].self, from: data)) ?? []
    }

    func keep(_ messages: [QuietWatchWire.Message], of agent: String, on dashboard: String?) {
        guard let data = try? JSONEncoder().encode(messages) else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: file(agent, dashboard), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    /// The iPhone is signed out: nobody's chats stay on the wrist.
    func forget() { try? FileManager.default.removeItem(at: folder) }

    /// The iPhone is on this dashboard now (`quietAccount`): the chats of any
    /// other go. A sign-out and a sign-in can both pass while the app is shut.
    func forget(allBut dashboard: String?) {
        let prefix = Self.encoded("\(dashboard ?? "")|")
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for file in files where !file.lastPathComponent.hasPrefix(prefix) { try? FileManager.default.removeItem(at: file) }
    }
}
