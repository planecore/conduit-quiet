import Foundation

/// Where the drafts are: the host's plugin, or the tests' stand-in.
@MainActor
protocol QuietMailHost {
    func read(_ id: String) async throws -> QuietMailDraft
    /// The newest draft of the chat, for a row that kept no id.
    func newest() async throws -> QuietMailDraft?
    func edit(_ draft: QuietMailDraft, to content: QuietMailContent) async throws -> QuietMailDraft
    /// The turn to send this version. Without it nothing is sent.
    func claim(_ id: String, revision: Int, device: String, again: Bool) async throws
    /// Keeps the turn, or with `last` asks to send the last line. `conflict`
    /// says that the turn is over, and nothing may be sent.
    func renew(_ id: String, device: String, last: Bool) async throws
    /// How it ended; `draft` gives the turn back.
    func settle(_ id: String, as state: QuietMailDraft.State, device: String) async throws
    func file(_ file: QuietMailAttachment, of draft: QuietMailDraft) async throws -> Data
}

enum QuietMailHostFailure: Error, Equatable {
    /// Hermes can't be reached, or didn't answer.
    case unreachable
    /// The draft isn't what the card showed any more.
    case conflict
    case gone
    /// It is another chat's.
    case elsewhere
    /// The plugin isn't there, or is off.
    case noPlugin
    case refused(String)
}

/// The routes of host/hermes-plugin-conduit-quiet-mail.
@MainActor
struct QuietMailPlugin: QuietMailHost {
    static let name = "hermes-plugin-conduit-quiet-mail"

    /// The open chat, by each session id the app knows it under. The plugin
    /// shows a draft to its own chat only.
    let chats: [String]
    let profile: String
    /// Asked for at each call: the chat's own Hermes, or nothing.
    let requester: () throws -> DashboardJSONRequester

    func path(_ route: String, _ query: [String] = []) -> String {
        let chats = chats.prefix(50).compactMap { $0.addingPercentEncoding(withAllowedCharacters: .alphanumerics) }.map { "session=\($0)" }
        return DashboardPath.withExplicitProfile("/api/plugins/\(Self.name)/\(route)?" + (query + chats).joined(separator: "&"), profile: profile)
    }

    private func ask(_ route: String, _ query: [String] = [], body: [String: Any]? = nil) async throws -> [String: Any] {
        guard !chats.isEmpty else { throw QuietMailHostFailure.unreachable }
        do {
            return try await requester().requestJSON(
                path: path(route, query),
                method: body == nil ? "GET" : "POST", body: body, timeoutMilliseconds: 20_000, maxResponseBytes: 3 * 1024 * 1024
            )
        } catch DashboardTicketBridgeError.http(let status, let detail) {
            switch status {
            case 403: throw QuietMailHostFailure.elsewhere
            case 404, 405: throw QuietMailHostFailure.noPlugin
            case 409: throw QuietMailHostFailure.conflict
            case 410: throw QuietMailHostFailure.gone
            case 400..<500: throw QuietMailHostFailure.refused(detail)
            default: throw QuietMailHostFailure.unreachable
            }
        } catch {
            throw QuietMailHostFailure.unreachable
        }
    }

    private func draft(_ answer: [String: Any]) throws -> QuietMailDraft {
        guard let json = answer["draft"] as? [String: Any], let draft = QuietMailDraft(json) else { throw QuietMailHostFailure.gone }
        return draft
    }

    func read(_ id: String) async throws -> QuietMailDraft {
        let draft = try draft(await ask("drafts/\(id)"))
        guard draft.id == id else { throw QuietMailHostFailure.gone }
        return draft
    }

    func newest() async throws -> QuietMailDraft? {
        let drafts = try await ask("drafts")["drafts"] as? [[String: Any]] ?? []
        return drafts.first.flatMap(QuietMailDraft.init)
    }

    func edit(_ draft: QuietMailDraft, to content: QuietMailContent) async throws -> QuietMailDraft {
        var body = QuietMailDraft.json(content)
        body["revision"] = draft.revision
        return try self.draft(await ask("drafts/\(draft.id)/edit", body: body))
    }

    func claim(_ id: String, revision: Int, device: String, again: Bool) async throws {
        _ = try await ask("drafts/\(id)/claim", body: ["revision": revision, "device": device, "again": again])
    }

    func renew(_ id: String, device: String, last: Bool) async throws {
        _ = try await ask("drafts/\(id)/renew", body: ["device": device, "last": last])
    }

    func settle(_ id: String, as state: QuietMailDraft.State, device: String) async throws {
        _ = try await ask("drafts/\(id)/outcome", body: ["state": state.rawValue, "device": device])
    }

    func file(_ file: QuietMailAttachment, of draft: QuietMailDraft) async throws -> Data {
        var data = Data()
        while data.count < file.size {
            let answer = try await ask("drafts/\(draft.id)/attachments/\(file.index)", ["revision=\(draft.revision)", "offset=\(data.count)"])
            guard let part = (answer["data"] as? String).flatMap({ Data(base64Encoded: $0) }), !part.isEmpty else { throw QuietMailHostFailure.gone }
            data.append(part)
        }
        guard data.count == file.size, QuietMailAttachment.hash(data) == file.sha256 else { throw QuietMailHostFailure.conflict }
        return data
    }

    /// Whether the dashboard has the plugin's routes; nil when it can't be asked.
    func isThere() async -> Bool? {
        do {
            _ = try await ask("drafts")
            return true
        } catch {
            return error as? QuietMailHostFailure == .noPlugin ? false : nil
        }
    }
}

extension AppState {
    /// The open chat's drafts, on its own Hermes.
    var quietMailHost: QuietMailHost {
        #if DEBUG
        if let sample = QuietSampleMail.host { return sample }
        #endif
        var chats = activeChatArtifactSessionIDs
        // A chat the list hasn't heard of yet still has its own id.
        if let own = richCardChat.flatMap(RichCardActionContext.parts)?.sessionID, !chats.contains(own) { chats.insert(own, at: 0) }
        return quietMailPlugin(chats: chats, profile: activeChatStoreProfile, dashboard: richCardHostDashboard)
    }

    /// The drafts of the chat a card is drawn in: the open one, or the one a
    /// Mac panel or a pane shows beside it, by its own ids, bot and Hermes.
    func quietMailHost(in chat: BackgroundChat?) -> QuietMailHost {
        guard let chat else { return quietMailHost }
        #if DEBUG
        if let sample = QuietSampleMail.host { return sample }
        #endif
        return quietMailPlugin(chats: keptChatCardSessions(chat), profile: keptChatConversationProfile(chat), dashboard: chat.dashboardID)
    }

    /// That chat as the words for its agent are kept for it: what
    /// `richCardChat` calls it once the main window has it open.
    func quietMailChat(in chat: BackgroundChat?) -> String? {
        guard let chat else { return richCardChat }
        return RichCardActionContext.chat(
            dashboard: "\(Optional(chat.dashboardID))", profile: keptChatConversationProfile(chat),
            sessionID: chat.durableSessionID ?? chat.botChatCopyOwner?.openAs ?? keptChatCardSessions(chat).first
        )
    }

    /// Where the mail plugin is, and isn't, for a profile's bot.
    func quietMailPlaces(profile: String) async -> QuietMailPlaces? {
        #if DEBUG
        if let sample = QuietSampleMail.places { return sample }
        #endif
        guard let manage = quietPluginManager(profile: profile), let agent = try? await QuietHostPlugin.mail.state(manage) else { return nil }
        // No chat of anyone's: only whether somebody answers.
        let routes = quietMailPlugin(chats: ["-"], profile: profile, dashboard: activeDashboardID)
        return QuietMailPlaces(agent: agent, dashboard: await routes.isThere(), profile: profile)
    }

    private func quietMailPlugin(chats: [String], profile: String, dashboard: UUID?) -> QuietMailPlugin {
        QuietMailPlugin(chats: chats, profile: profile) { [weak self] in
            guard let self else { throw DashboardTicketBridgeError.notReady }
            return try richChecklistBridge(for: dashboard)
        }
    }
}
