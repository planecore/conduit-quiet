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
    /// The plugin isn't there, or is off.
    case noPlugin
    case refused(String)
}

/// The routes of host/hermes-plugin-conduit-quiet-mail.
@MainActor
struct QuietMailPlugin: QuietMailHost {
    static let name = "hermes-plugin-conduit-quiet-mail"

    let chats: [String]
    let profile: String
    /// Asked for at each call: the chat's own Hermes, or nothing.
    let requester: () throws -> DashboardJSONRequester

    private func ask(_ route: String, _ body: [String: Any]? = nil) async throws -> [String: Any] {
        do {
            return try await requester().requestJSON(
                path: DashboardPath.withExplicitProfile("/api/plugins/\(Self.name)/\(route)", profile: profile),
                method: body == nil ? "GET" : "POST", body: body, timeoutMilliseconds: 20_000, maxResponseBytes: 3 * 1024 * 1024
            )
        } catch DashboardTicketBridgeError.http(let status, let detail) {
            switch status {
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
        guard !chats.isEmpty else { return nil }
        let query = chats.prefix(8).compactMap { $0.addingPercentEncoding(withAllowedCharacters: .alphanumerics) }.map { "session=\($0)" }
        let drafts = try await ask("drafts?" + query.joined(separator: "&"))["drafts"] as? [[String: Any]] ?? []
        return drafts.first.flatMap(QuietMailDraft.init)
    }

    func edit(_ draft: QuietMailDraft, to content: QuietMailContent) async throws -> QuietMailDraft {
        var body = QuietMailDraft.json(content)
        body["revision"] = draft.revision
        return try self.draft(await ask("drafts/\(draft.id)/edit", body))
    }

    func claim(_ id: String, revision: Int, device: String, again: Bool) async throws {
        _ = try await ask("drafts/\(id)/claim", ["revision": revision, "device": device, "again": again])
    }

    func settle(_ id: String, as state: QuietMailDraft.State, device: String) async throws {
        _ = try await ask("drafts/\(id)/outcome", ["state": state.rawValue, "device": device])
    }

    func file(_ file: QuietMailAttachment, of draft: QuietMailDraft) async throws -> Data {
        var data = Data()
        while data.count < file.size {
            let answer = try await ask("drafts/\(draft.id)/attachments/\(file.index)?revision=\(draft.revision)&offset=\(data.count)")
            guard let part = (answer["data"] as? String).flatMap({ Data(base64Encoded: $0) }), !part.isEmpty else { throw QuietMailHostFailure.gone }
            data.append(part)
        }
        guard data.count == file.size, QuietMailAttachment.hash(data) == file.sha256 else { throw QuietMailHostFailure.conflict }
        return data
    }
}

extension AppState {
    /// The open chat's drafts, on its own Hermes.
    var quietMailHost: QuietMailHost {
        #if DEBUG
        if let sample = QuietSampleMail.host { return sample }
        #endif
        let dashboard = richCardHostDashboard
        return QuietMailPlugin(chats: activeChatArtifactSessionIDs, profile: activeChatStoreProfile) { [weak self] in
            guard let self else { throw DashboardTicketBridgeError.notReady }
            return try richChecklistBridge(for: dashboard)
        }
    }

    /// Says how an email ended as the person's own message. False while the
    /// chat can't take one: a reply under way, words already typed.
    func quietTellAboutMail(_ words: String) -> Bool {
        guard isConnected, let chat = richCardChat,
              RichCardActionContext.mayFollowUp(
                  tappedIn: chat, openChat: chat, composerIsEnabled: composerIsEnabled,
                  draft: predictive.draft, stagedAttachments: predictive.hasStagedAttachments
              ) else { return false }
        requestBoardFollowUp(.send, text: words)
        return true
    }
}
