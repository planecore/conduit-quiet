import Foundation

/// The page size that makes the browser's window the shape of the phone's
/// screen, one point to a pixel, so sites show their phone layout.
struct QuietBrowserFit {
    /// The window's toolbar over its page. Firefox's usual, until it is seen.
    private(set) var toolbar: CGFloat = 85
    /// The narrowest this browser's window goes, once it is seen.
    private(set) var narrowest: CGFloat = 0
    private var room = CGSize.zero
    private var asked: (page: CGSize, window: CGSize)?
    private var tries = 0
    /// When it last fit, and how often that was undone right after: by
    /// another phone or iPad that shows the same browser.
    private var fitAt: Date?
    private var undone = 0

    /// How often it asks before it takes the window as it is.
    static let mostTries = 3
    /// A phone on its side leaves little under the toolbar: the page is then
    /// larger, in the same shape, and drawn smaller.
    static let lowest: CGFloat = 240

    /// The size of all of a window of this shape in `room`.
    static func whole(_ shape: CGFloat, in room: CGSize) -> CGSize {
        let width = min(room.width, room.height * shape)
        return CGSize(width: width, height: width / shape)
    }

    /// The page to ask for, or nil when the window fits or won't.
    mutating func page(for room: CGSize, window: QuietBrowserWindow, at time: Date = .now) -> CGSize? {
        guard room.width >= 100, room.height >= 100, !window.isBlank else { return nil }
        if self.room != room {
            self.room = room
            asked = nil
            tries = 0
            fitAt = nil
            undone = 0
        }
        let now = window.frame.size
        if let asked, asked.window != now {
            // What the last answer turned into says what goes around the page.
            let above = now.height - asked.page.height
            if (0...300).contains(above) { toolbar = above }
            if now.width > asked.page.width + 2, now.width < asked.window.width { narrowest = now.width }
            self.asked = nil
        }
        var width = max(room.width, narrowest, (toolbar + Self.lowest) * room.width / room.height)
        // The server's screen doesn't grow: a larger one is drawn smaller.
        let scale = min(1, window.screen.width / width, window.screen.height / (width * room.height / room.width))
        width = max(narrowest, width * scale).rounded()
        let height = min(window.screen.height, width * room.height / room.width).rounded()
        if abs(now.width - width) <= 2, abs(now.height - height) <= 2 {
            asked = nil
            tries = 0
            if fitAt == nil { fitAt = time }
            return nil
        }
        if let since = fitAt {
            undone = time.timeIntervalSince(since) < 5 ? undone + 1 : 0
            fitAt = nil
        }
        // The other one keeps its shape, and all of the page shows here.
        guard tries < Self.mostTries, undone < 2 else { return nil }
        tries += 1
        let page = CGSize(width: min(4000, max(100, width)), height: min(4000, max(100, height - toolbar)))
        asked = (page, now)
        return page
    }
}

/// Sends the size to the host's plugin (host/hermes-plugin-conduit-quiet-browser), for the open chat's browser only. Camofox's own port isn't for phones.
@MainActor
struct QuietBrowserSizer {
    enum Answer {
        case changed, notNow
        /// The host has no plugin for it, or has it off.
        case missing
        /// This Camofox can't.
        case unsupported
    }

    let chats: [String]
    let profile: String
    let requester: DashboardJSONRequester?
    var plugins: QuietHostPlugin.Manage?

    /// The plugin's names, the one that answered last first: hosts that put
    /// it in place before it was renamed still have the old one.
    private static var names = [QuietHostPlugin.browser.name, "quiet_browser"]

    /// Whether there is anyone to ask.
    var isReachable: Bool { requester != nil && !chats.isEmpty }

    private func ask(_ route: String, _ values: [String: Any] = [:]) async throws -> [String: Any] {
        guard let requester, !chats.isEmpty else { throw DashboardTicketBridgeError.notReady }
        var missing: Error = DashboardTicketBridgeError.notReady
        for name in Self.names {
            do {
                let answer = try await requester.requestJSON(
                    path: DashboardPath.withExplicitProfile("/api/plugins/\(name)/\(route)", profile: profile),
                    method: "POST", body: values.merging(["session_ids": chats]) { $1 },
                    timeoutMilliseconds: 12_000, maxResponseBytes: 64 * 1024
                )
                if name != Self.names.first { Self.names.reverse() }
                return answer
            } catch DashboardTicketBridgeError.http(let status, let detail) where [404, 405].contains(status) {
                missing = DashboardTicketBridgeError.http(status: status, detail: detail)
            }
        }
        throw missing
    }

    /// Whether a text field is selected on the page; nil when it can't tell.
    func isTyping() async -> Bool? { try? await ask("typing")["typing"] as? Bool }

    func send(_ page: CGSize) async -> Answer {
        do {
            _ = try await ask("viewport", ["width": Int(page.width), "height": Int(page.height)])
            return .changed
        } catch DashboardTicketBridgeError.http(let status, _) where [404, 405].contains(status) {
            return .missing
        } catch DashboardTicketBridgeError.http(501, _) {
            return .unsupported
        } catch {
            return .notNow
        }
    }
}

extension AppState {
    /// For the open chat's browser. Its tabs go by the id Hermes keeps it under.
    var quietBrowserSizer: QuietBrowserSizer {
        var chats: [String] = []
        for id in [openChatUsageSessionID(), activeSessionId].compactMap({ $0 }) where !chats.contains(id) {
            chats.append(id)
        }
        let profile = conversationIdentityProfile
        return QuietBrowserSizer(
            chats: chats, profile: profile, requester: isConnected ? dashboardTicketBridge : nil,
            plugins: quietPluginManager(profile: profile)
        )
    }
}
