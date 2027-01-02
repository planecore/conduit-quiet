import UIKit

/// Answers Quiet's Watch app. Everything goes over the connection the app
/// already has, as a shortcut's message does, so the host needs nothing new.
@MainActor
final class QuietWatchChats {
    static let shared = QuietWatchChats()

    private struct Recording {
        var parts: [Int: Data] = [:]
        let count: Int
    }

    private var recordings: [String: Recording] = [:]
    private var sendings: [(id: String, state: QuietWatchWire.Sending, heard: String?)] = []
    private let taken = QuietWatchTaken()
    /// Asking Hermes for it takes a round trip, and the Watch asks often.
    private var targets: [String: (chat: VoiceThreadTarget, at: Date)] = [:]

    private var appState: AppState { AppStateRuntimeRegistry.shared.appState }

    /// The person signed out: what they said goes too. One on its way finds
    /// itself gone from `sendings`, and writes nothing down after this.
    func forget() {
        (recordings, sendings, targets) = ([:], [], [:])
        taken.forget()
    }

    /// False when the message isn't one of these.
    func take(_ message: [String: Any], reply: @escaping ([String: Any]) -> Void) -> Bool {
        guard let request = QuietWatchWire.decode(QuietWatchWire.Request.self, from: message) else { return false }
        let endBackground = BackgroundTaskHold.begin("conduit.quiet.watch")
        Task {
            reply(QuietWatchWire.encode(await answer(request)))
            endBackground()
        }
        return true
    }

    private func answer(_ request: QuietWatchWire.Request) async -> QuietWatchWire.Answer {
        switch request {
        case .face(let agent): return .init(face: face(of: profile(agent)))
        case .callChat(let sessions): QuietWatchCallHold.shared.add(sessions, in: appState)
        case .chat(let agent, let sending):
            let bot = profile(agent)
            var answer = await chat(with: bot)
            answer.agent = bot
            guard let sending else { return answer }
            return Self.tell(in: answer, live: sendings.first { $0.id == sending }.map { ($0.state, $0.heard) },
                             kept: taken.entry(sending), wasTaken: Self.wasTaken(sending))
        case .say(let agent, let id, let text):
            let bot = profile(agent)
            begin(id) { try await self.send(text, to: bot) }
        case .voice(let agent, let id, let part, let count, let data):
            guard state(of: id) == nil, (1...20).contains(count), (0..<count).contains(part) else { break }
            var recording = recordings[id] ?? Recording(count: count)
            recording.parts[part] = data
            recordings = [id: recording]
            guard recording.parts.count == recording.count else { break }
            recordings = [:]
            let sound = (0..<count).reduce(into: Data()) { $0.append(recording.parts[$1] ?? Data()) }
            let bot = profile(agent)
            begin(id) { try await self.send(sound: sound, to: bot, id: id) }
        }
        return .init()
    }

    /// How a message went, added to the chat's answer: as this app saw it
    /// (`live`), or as one before it wrote down.
    nonisolated static func tell(
        in answer: QuietWatchWire.Answer, live: (state: QuietWatchWire.Sending, heard: String?)?,
        kept: QuietWatchTaken.Entry?, wasTaken: Bool
    ) -> QuietWatchWire.Answer {
        var answer = answer
        answer.heard = live?.heard ?? kept?.heard
        answer.sending = live?.state ?? kept?.ended
        guard answer.sending == nil else { return answer }
        answer.sending = .failed(wasTaken ? cutShort : lost)
        // An older Watch reads the words alone, under "Not sent".
        if wasTaken { answer.mayHaveGone = true }
        return answer
    }

    private nonisolated static var lost: String { String(localized: "That didn't reach your iPhone. Try again.") }

    /// Conduit was closed on the iPhone between taking a message and the
    /// Watch asking how it went: Hermes may have it. "Try again" sent it twice.
    private nonisolated static var cutShort: String {
        String(localized: "Conduit closed on your iPhone as this went out. Check the chat before you send it again.")
    }

    private static let takenKey = "quiet.watch.taken"

    /// The ids taken for sending, kept past the app's own life.
    nonisolated static func noteTaken(_ id: String, in defaults: UserDefaults = .standard) {
        defaults.set(Array(([id] + (defaults.stringArray(forKey: takenKey) ?? [])).prefix(20)), forKey: takenKey)
    }

    nonisolated static func wasTaken(_ id: String, in defaults: UserDefaults = .standard) -> Bool {
        defaults.stringArray(forKey: takenKey)?.contains(id) == true
    }

    private func profile(_ agent: String) -> String { Self.bot(agent, in: appState) }

    /// Nobody named is the main bot, which the Watch is told of first
    /// (`watchAgents`), not the one open on the iPhone: a complication asks
    /// before the Watch knows the bots, and a recording for the main bot
    /// went to whichever was open here.
    static func bot(_ agent: String, in appState: AppState) -> String {
        agent.isEmpty ? appState.handsFreeProfile : agent
    }

    // MARK: Sending

    private func state(of id: String) -> QuietWatchWire.Sending? { sendings.first { $0.id == id }?.state }

    /// Once for each id, however often the Watch sends it. The Watch asks how
    /// it went with the chat: writing out a recording can outlast its wait.
    private func begin(_ id: String, _ work: @escaping () async throws -> String?) {
        guard state(of: id) == nil else { return }
        // One the app took in an earlier life isn't sent a second time.
        guard !Self.wasTaken(id) else { return }
        Self.noteTaken(id)
        sendings = [(id, .working, nil)] + sendings.prefix(9)
        let endBackground = BackgroundTaskHold.begin("conduit.quiet.watchSend")
        Task {
            defer { endBackground() }
            let result: QuietWatchWire.Sending
            do { result = .sent(heard: try await self.whileConnecting(work)) } catch {
                result = .failed((error as? LocalizedError)?.errorDescription ?? ShortcutSendError.notConnected.message)
            }
            if let index = sendings.firstIndex(where: { $0.id == id }) {
                sendings[index].state = result
                taken.note(id, ended: result)
            }
            // The bot may be in a new chat by now: a message goes to the one
            // it is in, and the Watch read the one before for up to a minute.
            targets = [:]
        }
    }

    private func send(_ text: String, to profile: String, spoken: Bool = false) async throws -> String? {
        guard let picked = picked(profile) else { throw ShortcutSendError.chatUnavailable }
        let appState = appState
        if appState.isSignedOutForBackgroundRun { throw ShortcutSendError.signInRequired }
        let sender = ShortcutSender(backend: appState.makeShortcutSendBackend(
            surface: TurnSurface(place: .watch, input: spoken ? .spoken : .typed)
        ))
        let request = ShortcutSendRequest(text: text, waitsForAnswer: false, chat: picked)
        _ = try await sender.send(request, deadline: Date().addingTimeInterval(25))
        return nil
    }

    private func send(sound: Data, to profile: String, id: String) async throws -> String? {
        guard await appState.connectForBackgroundRun(deadline: Date().addingTimeInterval(20)) else {
            throw ShortcutSendError.notConnected
        }
        let file = FileManager.default.temporaryDirectory.appending(path: "watch-\(UUID().uuidString).m4a")
        defer { try? FileManager.default.removeItem(at: file) }
        try sound.write(to: file, options: .completeFileProtectionUntilFirstUserAuthentication)
        let heard = await appState.transcribeVoiceMessage(at: file).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !heard.isEmpty else {
            throw ShortcutSendError(message: String(localized: "Couldn't make out the words. Try again."))
        }
        guard let index = sendings.firstIndex(where: { $0.id == id }) else { throw ShortcutSendError.signInRequired }
        sendings[index].heard = heard
        // On disk before it goes out: iOS may end Conduit right after.
        taken.note(id, heard: heard)
        _ = try await send(heard, to: profile, spoken: true)
        return heard
    }

    // MARK: Reading

    private func picked(_ profile: String) -> ShortcutPickedChat? {
        guard let dashboard = appState.activeDashboardID else { return nil }
        // A bot's chat is found by its name when it is opened.
        let reference = WidgetConversationReference(
            kind: .bot, scopeProfile: profile, botName: profile, botLabel: nil, sessionID: profile, isUnverified: true
        )
        return ShortcutPickedChat(dashboardID: dashboard, reference: reference, title: nil)
    }

    /// While the Watch waits on Hermes, Conduit may connect by itself, as it
    /// may for a shortcut's run. The iPhone is in a pocket then, off screen,
    /// where nothing else lets it: the socket iOS let die stayed dead, and
    /// the Watch was told Conduit couldn't reach Hermes until someone opened
    /// Conduit on the iPhone.
    private func whileConnecting<Result>(_ work: () async throws -> Result) async rethrows -> Result {
        try await Self.whileConnecting(appState, work)
    }

    static func whileConnecting<Result>(_ appState: AppState, _ work: () async throws -> Result) async rethrows -> Result {
        appState.shortcutSendsRunning += 1
        defer { appState.endShortcutSend() }
        appState.releaseLaunchDashboardChoice(for: "the Watch")
        return try await work()
    }

    private func chat(with profile: String) async -> QuietWatchWire.Answer {
        await whileConnecting { await read(profile) }
    }

    private func read(_ profile: String) async -> QuietWatchWire.Answer {
        // Signed out says so, as a send does: "check the connection" sent
        // the person looking for a network fault.
        if appState.isSignedOutForBackgroundRun { return .init(problem: ShortcutSendError.signInRequired.message) }
        guard await appState.connectForBackgroundRun(deadline: Date().addingTimeInterval(20)) else {
            return .init(problem: ShortcutSendError.notConnected.message)
        }
        do {
            let target = try await target(profile)
            let session = target.storedSessionID ?? target.runtimeSessionID
            guard let bridge = appState.dashboardTicketBridge, let client = appState.client else { throw ShortcutSendError.notConnected }
            let path = AppState.sessionMessagesPath(
                sessionId: session, profile: profile, query: PersistedTranscriptPagination.tailQuery(offset: 0)
            )
            async let page = bridge.readWithoutPage(path: path)
            async let live = client.activeSessions(inProfile: appState.profilesMatch(profile, appState.activeProfile) ? nil : profile)
            let rows = AppState.persistedMessageRows(in: try await page) ?? []
            let messages = await Self.messages(rows)
            let now = (try? await live)?.first { target.owns(sessionID: $0.runtimeSessionId) || target.owns(sessionID: $0.storedSessionId) }
            return .init(messages: messages, isWorking: now?.isRunning == true, needsPhone: now?.status == "waiting")
        } catch {
            targets = [:]
            return .init(problem: (error as? ShortcutSendError)?.message ?? ShortcutSendError.notConnected.message)
        }
    }

    private func target(_ profile: String) async throws -> VoiceThreadTarget {
        let key = "\(appState.activeDashboardID?.uuidString ?? "")|\(profile)"
        if let kept = targets[key], kept.at.timeIntervalSinceNow > -60 { return kept.chat }
        guard let picked = picked(profile) else { throw ShortcutSendError.chatUnavailable }
        let chat = try await appState.makeShortcutSendBackend().pickedChat(picked)
        targets = [key: (chat, Date())]
        return chat
    }

    private nonisolated static func messages(_ rows: [Any]) async -> [QuietWatchWire.Message] {
        await Task.detached(priority: .userInitiated) {
            shown(MessageNormalizer.normalizeMessages(rows.map(AnyCodable.from), imageScope: nil))
        }.value
    }

    /// What was said, and the last words of each reply: a wrist has no room
    /// for the steps between.
    nonisolated static func shown(_ rows: [ChatMessage]) -> [QuietWatchWire.Message] {
        var messages: [QuietWatchWire.Message] = []
        for row in rows {
            let isMine = row.role == .user
            guard isMine || row.isAssistantReply else { continue }
            var text = VoiceReadBack.plainSpeech(row.content).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            if text.count > QuietWatchWire.longestMessage {
                // Says where the rest is: cut with three dots alone, a reply read as ending there.
                text = text.prefix(QuietWatchWire.longestMessage) + "…\n\n" + String(localized: "The rest is in Conduit on your iPhone.")
            }
            if !isMine, messages.last?.isMine == false { messages.removeLast() }
            messages.append(.init(id: row.id, isMine: isMine, text: text, isAside: !isMine && row.aside != nil ? true : nil))
        }
        return messages.suffix(QuietWatchWire.shownMessages)
    }

    // MARK: Face

    /// Square and as large as the Watch's screen, on the grey the app shows
    /// see-through pictures on.
    private func face(of profile: String) -> Data? {
        guard let bot = AppState.linkedBot(named: profile, in: appState.shownBotRoster),
              let picture = appState.botAvatarImage(for: bot)
                ?? bot.faceLook.flatMap({ StarterFaces.image($0, color: bot.shownColor) }) else { return nil }
        return Self.square(picture)
    }

    nonisolated static func square(_ picture: UIImage, side: CGFloat = 410) -> Data? {
        guard picture.size.width > 0, picture.size.height > 0 else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { context in
            UIColor(white: 0.17, alpha: 1).setFill()
            context.fill(CGRect(x: 0, y: 0, width: side, height: side))
            let fill = side / min(picture.size.width, picture.size.height)
            let size = CGSize(width: picture.size.width * fill, height: picture.size.height * fill)
            picture.draw(in: CGRect(x: (side - size.width) / 2, y: (side - size.height) / 2, width: size.width, height: size.height))
        }
        return [0.8, 0.6, 0.4, 0.2].lazy.compactMap { image.jpegData(compressionQuality: $0) }.first { $0.count <= QuietWatchWire.partSize }
    }
}
