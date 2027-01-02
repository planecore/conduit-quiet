#if DEBUG
import UIKit

/// Sample chats for looking at the Quiet shell on a simulator with no Hermes
/// host. DEBUG only, and only with `CONDUIT_UITEST=1` and
/// `-QUIET_UI_TEST_CHATS` (with upstream's
/// `-CONDUIT_UI_TEST_CONNECTED_DASHBOARD <url>`, which keeps the transport
/// inert): the shipped app has none of it. It follows
/// upstream's own VoiceMessageUITestFixture. Nothing leaves the simulator;
/// the transport is AppState's test seam.
@MainActor
enum QuietUITestFixture {
    static let argument = "-QUIET_UI_TEST_CHATS"
    /// Leaves the main chat's turn open, for the status line and Stop.
    static let workingArgument = "-QUIET_UI_TEST_WORKING"
    /// Ends that turn a while later.
    static let endsArgument = "-QUIET_UI_TEST_ENDS"

    private static let profile = "default"
    private static let mainChat = "quiet-ui-test-main"
    static let dashboardID = UUID(uuidString: "5C1E6E0B-7E3A-4B53-9C3C-9A1E70000001")!

    static var isEnabled: Bool {
        ProcessInfo.processInfo.environment["CONDUIT_UITEST"] == "1"
            && ProcessInfo.processInfo.arguments.contains(argument)
    }

    /// Ends the main chat on a question with choices.
    static let questionArgument = "-QUIET_UI_TEST_QUESTION"

    /// Lets Connections' switches be turned on, as a host that serves them does.
    static let bridgesArgument = "-QUIET_UI_TEST_BRIDGES"

    /// Ends the main chat on a turn that used the browser.
    /// A chat with a bit of everything, long enough to scroll.
    static let longChat = "quiet-side-1"

    /// Ends the main chat on two pages the agent drew.
    private static var drawsPages: Bool { ProcessInfo.processInfo.arguments.contains("-QUIET_UI_TEST_PAGES") }

    /// Ends the main chat on numbered lists with bullets under them.
    private static var drawsLists: Bool { ProcessInfo.processInfo.arguments.contains("-QUIET_UI_TEST_LISTS") }

    private static var drawsHeavyPages: Bool { ProcessInfo.processInfo.arguments.contains("-QUIET_UI_TEST_HEAVY") }

    static let browserArgument = "-QUIET_UI_TEST_BROWSER"

    /// Gives the agent a see-through picture.
    static let pictureArgument = "-QUIET_UI_TEST_PICTURE"

    private static var hasPicture: Bool { ProcessInfo.processInfo.arguments.contains(pictureArgument) }
    private static var browses: Bool { ProcessInfo.processInfo.arguments.contains(browserArgument) }
    /// Ends the main chat on a job's report with a file, a login and a
    /// question to type into, and an approval.
    private static var showsCards: Bool { ProcessInfo.processInfo.arguments.contains("-QUIET_UI_TEST_CARDS") }
    private static var showsReports: Bool { ProcessInfo.processInfo.arguments.contains("-QUIET_UI_TEST_REPORTS") }
    private static var asks: Bool { ProcessInfo.processInfo.arguments.contains(questionArgument) }
    private static var showsSteps: Bool { ProcessInfo.processInfo.arguments.contains("-QUIET_UI_TEST_STEPS") }
    private static var isWorking: Bool { ProcessInfo.processInfo.arguments.contains(workingArgument) }

    static func createAppStateIfEnabled() -> AppState? {
        guard isEnabled else { return nil }
        let suite = "QuietUITestFixture"
        guard let defaults = UserDefaults(suiteName: suite) else { return nil }
        defaults.removePersistentDomain(forName: suite)
        defaults.set(profile, forKey: "conduit.activeProfile")
        defaults.set([profile], forKey: "conduit.knownProfiles.v1")

        let sessions = sideChats
        // `-QUIET_UI_TEST_LONG`: the main chat has a long history over it,
        // with tables, code and tool rows, to scroll through.
        let history = ProcessInfo.processInfo.arguments.contains("-QUIET_UI_TEST_LONG") ? longMessages : []
        let transcripts = [mainChat: history + mainMessages + (QuietSampleMail.isOn ? mail : QuietSampleBoards.isOn ? QuietSampleBoards.rows : showsSteps ? steps : showsCards ? cards : showsReports ? reports : browses ? browsing : isWorking ? [approval] : asks ? [question] : drawsPages ? pages : drawsLists ? lists : []),
                           longChat: longMessages]
        let owner = Box()
        var operations = ChatResumeLifecycleOperations(
            loadCatalog: { _, _ in sessions },
            openSessionWithProfile: { _, id, _, _ in
                if id == longChat { try await Task.sleep(for: .milliseconds(700)) }
                let messages = transcripts[id] ?? [
                    message("\(id)-1", .user, "Can you help me with this?"),
                    message("\(id)-2", .assistant, "Of course. Tell me what you have so far."),
                ]
                return SessionResumeResult(
                    sessionId: id,
                    storedSessionId: id,
                    messages: messages + owner.stored[id, default: []],
                    snapshot: SessionRuntimeSnapshot(object: (owner.waits[id] ?? [:]).merging(
                        ["running": .bool((isWorking || showsCards) && id == mainChat || owner.waits[id] != nil)]
                    ) { $1 })
                )
            },
            refreshContext: { _, _ in },
            verifyTransportHealth: { _ in },
            probeActiveSessions: { _ in [] }
        )
        operations.botRoster = { _ in
            guard let roster = BotRosterDecoder.decode(rosterResult) else { throw CancellationError() }
            return roster
        }
        // Changing to the other bot works, with nothing to connect to.
        operations.mintTicket = { _ in "sample" }
        operations.connectClient = { _ in try await Task.sleep(for: .milliseconds(600)) }
        operations.findBotChat = { _, bot in
            [BotChatLookupRow(id: botChats[bot.lowercased()] ?? mainChat, title: BotMode.canonicalChatTitle)]
        }
        operations.createSession = { _, _ in
            try await Task.sleep(for: .milliseconds(400))
            let id = "quiet-new-\(UUID().uuidString)"
            return (id, id, nil)
        }
        operations.sendPrompt = { _, chat, words in
            if answersPanels {
                if words.lowercased().contains("lose") { throw lose(words, in: chat, of: owner) }
                owner.store(.user, words, in: chat)
                Task { @MainActor in await answer(words, in: chat, of: owner) }
                return .accepted
            }
            if !QuietStreamSample.isOn { Task { @MainActor in
                try? await Task.sleep(for: .seconds(1))
                owner.appState?.turnState = .idle
            } }
            return .accepted
        }

        if answersPanels {
            operations.executeSlash = { _, _, command in .object(["output": .string("\(command): two jobs, both at rest.")]) }
            operations.respondToApproval = { _, chat, _, choice, _ in
                try await Task.sleep(for: .milliseconds(700))
                Task { @MainActor in await say(choice == "deny" ? "Then the photos stay." : "Deleted: 38 blurry photos of the same bowl.", in: chat, of: owner) }
                return true
            }
            operations.respondToClarification = { _, _, answer, _, chat, _ in
                try await Task.sleep(for: .milliseconds(700))
                if let chat { Task { @MainActor in await say("Good, \(answer) it is.", in: chat, of: owner) } }
                return .accepted(remaining: nil)
            }
        }
        QuietUITestLaunch.slow(&operations)

        let dashboard = SavedDashboard(
            id: dashboardID, label: "Quiet UI Test", normalizedURL: "https://quiet-ui-test.invalid"
        )
        let appState = AppState(
            defaults: defaults,
            loadSavedConnection: true,
            dashboardRegistry: SavedDashboardRegistry(activeDashboardID: dashboardID, dashboards: [dashboard]),
            clearSessionPresentationCache: {},
            sessionCatalogLoader: { _ in sessions },
            chatResumeLifecycleOperations: operations,
            sessionPresentationCache: SessionPresentationCache(defaults: defaults)
        )
        guard let connection = appState.connection else { return nil }
        appState.client = HermesClient(connection: connection, profile: profile)
        appState.profiles = [profile]
        appState.sessions = sessions
        appState.isConnected = true
        owner.appState = appState
        addPages(to: appState)
        if ProcessInfo.processInfo.arguments.contains(bridgesArgument) || QuietSampleBoards.isOn {
            var plugin = NotifierPluginStatus(state: .reported(
                version: nil,
                capabilities: Set(NotifierPluginStatus.usedCapabilities + [RichCardActionContext.capability] + QuietPhoneShare.allCases.map(\.capability)
                    + [AppState.healthSyncCapability, LocationSharingController.capability])
            ))
            plugin.asksToUpdate = false
            appState.notifierPlugin = plugin
        }
        // `-QUIET_UI_TEST_SHORTCUT new|voice|talk`, as the Shortcuts app runs it,
        // at once or `-QUIET_UI_TEST_SHORTCUT_AFTER` some seconds.
        if let shortcut = UserDefaults.standard.string(forKey: "QUIET_UI_TEST_SHORTCUT") {
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(UserDefaults.standard.double(forKey: "QUIET_UI_TEST_SHORTCUT_AFTER")))
                switch shortcut {
                case "new": _ = try? await NewChatIntent().perform()
                case "voice": _ = try? await StartVoiceMessageIntent().perform()
                default: _ = try? await StartVoiceConversationIntent().perform()
                }
            }
        }
        if ProcessInfo.processInfo.arguments.contains(endsArgument) {
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(25))
                appState.turnState = .idle
            }
        }
        QuietUITestLaunch.begin(appState, mainChat: mainChat, rows: mainMessages, roster: rosterResult)
        Task {
            await appState.refreshBotRoster()
            if hasPicture { appState.botAvatarImages[profile] = picture }
        }
        return appState
    }

    @MainActor private final class Box {
        weak var appState: AppState?
        /// What was said since the launch, as Hermes would have it.
        var stored: [String: [ChatMessage]] = [:]

        /// What a chat waits on, as Hermes lists it to who opens it then.
        var waits: [String: [String: AnyCodable]] = [:]

        func store(_ role: MessageRole, _ text: String, in chat: String) {
            stored[chat, default: []].append(message("\(chat)-said-\(stored[chat, default: []].count)", role, text))
        }
    }

    // MARK: Samples

    private static var picture: UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 240, height: 240)).image { _ in
            UIColor(white: 0.12, alpha: 1).setFill()
            for (x, y) in [(120, 65), (120, 175), (65, 120), (175, 120)] {
                UIBezierPath(ovalIn: CGRect(x: x - 45, y: y - 45, width: 90, height: 90)).fill()
            }
            UIColor.systemYellow.setFill()
            UIBezierPath(ovalIn: CGRect(x: 85, y: 85, width: 70, height: 70)).fill()
        }
    }

    private static let rosterResult: AnyCodable = .object(["profiles": .array([
        bot(profile, "Juniper", face: 3, chat: mainChat),
        bot("research", "Atlas", face: 6, chat: "quiet-atlas-1"),
        bot("money", "Penny", face: 4, chat: "quiet-penny-1"),
    ])])

    private static let botChats = [profile: mainChat, "research": "quiet-atlas-1", "money": "quiet-penny-1"]

    /// `-QUIET_UI_TEST_ANSWERS`: a message sent gets a reply, word by word,
    /// in the chat it went to. One with "allow" in it waits for an approval,
    /// one with "which" for an answer, and one with "password" for that.
    /// With "lose" in it the connection goes as the message does, for four
    /// seconds: it had arrived, and with "lose it" it hadn't. A command prints
    /// a line.
    private static var answersPanels: Bool { ProcessInfo.processInfo.arguments.contains("-QUIET_UI_TEST_ANSWERS") }

    private static func lose(_ words: String, in chat: String, of owner: Box) -> HermesError {
        let arrives = !words.lowercased().contains("lose it")
        if arrives { owner.store(.user, words, in: chat) }
        owner.appState?.isConnected = false
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(4))
            owner.appState?.isConnected = true
            if arrives { await answer(words, in: chat, of: owner) }
        }
        return .connectionClosed
    }

    private static func answer(_ words: String, in chat: String, of owner: Box) async {
        guard let appState = owner.appState else { return }
        try? await Task.sleep(for: .milliseconds(500))
        appState.handleStreamEvent(.messageStart(sessionId: chat))
        if words.localizedCaseInsensitiveContains("allow") {
            owner.waits[chat] = ["pending_approval": .object([
                "request_id": .string("quiet-panel-approval"), "command": .string("rm -r ~/studio/photos/blurry"),
                "description": .string("Delete 38 blurry photos of the same bowl"), "choices": .array([.string("once"), .string("deny")]),
            ])]
            appState.handleStreamEvent(.approval(sessionId: chat, activity: ApprovalActivity(
                sessionId: chat, requestId: "quiet-panel-approval", command: "rm -r ~/studio/photos/blurry",
                description: "Delete 38 blurry photos of the same bowl", choices: ["once", "deny"],
                allowPermanent: false, smartDenied: false, status: .pending
            )))
            return
        }
        if words.localizedCaseInsensitiveContains("which") {
            owner.waits[chat] = ["pending_clarify": .object(["request_id": .string("srq-quiet-panel"), "questions": .array([.object([
                "qid": .string("day"), "question": .string("Which day suits you for the kiln?"), "choices": .array([.string("Friday"), .string("Sunday")]),
            ])])])]
            appState.handleStreamEvent(.clarify(sessionId: chat, activity: ClarifyActivity(requestId: "srq-quiet-panel", questions: [
                ClarifyQuestion(id: "day", question: "Which day suits you for the kiln?", choices: ["Friday", "Sunday"].map { .init(label: $0, value: $0) }),
            ])))
            return
        }
        if words.localizedCaseInsensitiveContains("password") {
            owner.waits[chat] = ["open_requests": .array([.object([
                "id": .string("srq-quiet-password"), "method": .string("sudo"),
                "params": .object(["session_id": .string(chat), "command": .string("brew upgrade")]),
            ])])]
            appState.handleStreamEvent(.inputPrompt(sessionId: chat, activity: InputPromptActivity(requestId: "srq-quiet-password", sessionId: chat, kind: .sudo, command: "brew upgrade")))
            return
        }
        await say("""
        The kiln is at **140°**, so give it until ten. Then, in this order:

        1. Crack the lid and leave it a while
        2. Lift out the bowls
           - The celadon ones first, they chip
        3. Check `firings.md`, where I wrote down the cone

        | Shelf | Pieces |
        |---|---|
        | Top | Eleven bowls |
        | Bottom | One vase |

        והמפתח של הסטודיו אצל נורה. More in [the guide](https://example.com/guide).
        """, in: chat, of: owner)
    }

    private static func say(_ reply: String, in chat: String, of owner: Box) async {
        guard let appState = owner.appState else { return }
        owner.waits[chat] = nil
        var rest = Substring(reply)
        while !rest.isEmpty {
            appState.handleStreamEvent(.messageDelta(sessionId: chat, text: String(rest.prefix(6))))
            rest = rest.dropFirst(6)
            try? await Task.sleep(for: .milliseconds(30))
        }
        owner.store(.assistant, reply, in: chat)
        appState.handleStreamEvent(.messageComplete(sessionId: chat, messageId: nil, content: reply, reasoning: nil))
        appState.handleStreamEvent(.sessionBusy(sessionId: chat, busy: false))
    }

    private static func bot(_ id: String, _ name: String, face: Int, chat: String) -> AnyCodable {
        .object([
            "name": .string(id), "display_name": .string(name),
            "is_default": .bool(id == profile), "has_avatar": .bool(id == profile && hasPicture),
            "ui_meta": .object([BotManagement.uiMetaKey: .object(["face": .number(Double(face))])]),
            "canonical_session": .object(["id": .string(chat)]),
        ])
    }

    private static let sideChats: [SessionSummary] = [
        session("quiet-side-1", "Orkney in May, by ferry", pinned: true),
        session("quiet-side-2", "Why does the celadon keep crawling?"),
        session("quiet-side-3", "The Bach prelude, bar 12", unread: true),
        session("quiet-side-4", "Is a second kiln a terrible idea or a great one?"),
        session("quiet-side-5", "Names for the studio van"),
        session("quiet-side-6", "Dinner for eight potters, one of them vegan"),
        session("quiet-side-7", "Biscuit's vet, and her opinions of him"),
        session("quiet-telegram-1", "Telegram", source: .telegram, unread: true),
        session("quiet-whatsapp-1", "WhatsApp", source: .whatsapp),
    ]

    private static func session(_ id: String, _ title: String, source: SessionSource = .chat,
                                pinned: Bool = false, unread: Bool = false) -> SessionSummary {
        SessionSummary(
            id: id, storedSessionId: id, alternateIds: [], title: title, model: "Hermes", updatedLabel: "",
            lastActivityAt: Date().timeIntervalSince1970 - 3_600, profile: profile, source: source,
            isActive: false, isArchived: false, isUnread: unread, isPinned: pinned, lineageRootId: nil
        )
    }

    private static func message(_ id: String, _ role: MessageRole, _ text: String,
                                reactions: [MessageReaction] = [], rowId: Int? = nil,
                                tool: ToolActivity? = nil) -> ChatMessage {
        ChatMessage(
            id: id, role: role, content: text,
            timestamp: String(Date().timeIntervalSince1970 - 600 + Double(rowId ?? 0) * 4),
            tool: tool, rowId: rowId, reactions: reactions
        )
    }

    /// A question waiting for Allow or Don't allow.
    private static var approval: ChatMessage {
        var row = message("ask-allow", .approval, "", rowId: 9)
        row.approval = ApprovalActivity(
            sessionId: mainChat, requestId: "quiet-approval", command: "rm -r ~/studio/photos/blurry",
            description: "Delete 38 blurry photos of the same bowl", choices: ["once", "deny"],
            allowPermanent: false, smartDenied: false, status: .pending
        )
        return row
    }

    /// Ends the main chat on a job's report in Hebrew.
    private static var reports: [ChatMessage] {
        [message("card-report-hebrew", .system, """
        [Cron job "kiln-daily-check" report: shown in the chat, no reply asked for]
        התנור הגיע ל־1,240 מעלות והתקרר כמתוכנן.
        שתי קערות נסדקו, והשאר מוכנות לגלזורה ביום ראשון.
        """, rowId: 9)]
    }

    private static var cards: [ChatMessage] {
        let report = message("card-report", .system, """
        [Cron job "Glaze stock" report: shown in the chat, no reply asked for]
        The stock list is ready.

        @file:/srv/out/glazes.pdf

        Two glazes are nearly out.
        """, rowId: 9)
        var allow = approval
        allow.rowId = 10
        var login = message("card-login", .inputPrompt, "", rowId: 11)
        login.inputPrompt = InputPromptActivity(
            requestId: "quiet-login", sessionId: mainChat, kind: .vaultSaveLogin,
            origin: "https://clay.example", site: "clay.example", profile: profile
        )
        var open = message("card-question", .clarify, "", rowId: 12)
        open.clarify = ClarifyActivity(requestId: "quiet-open-question", question: "What should the label on the crate say?", choices: [])
        return [report, allow, login, open]
    }

    private static var mail: [ChatMessage] {
        [
            message("mail-1", .user, "Tell Mei the kiln is free on Friday", rowId: 9),
            message("mail-2", .tool, "", rowId: 10, tool: ToolActivity(
                id: "mail-t1", name: QuietMailRow.tool, input: nil,
                output: #"{"ok": true, "draft_id": "\#(QuietSampleMail.id)", "revision": 1, "state": "draft"}"#, status: .complete, duration: 1
            )),
            message("mail-3", .assistant, "It's ready for you to read.", rowId: 11),
        ]
    }

    private static var browsing: [ChatMessage] {
        var rows = [
            message("b1", .user, "Find a ferry to Orkney with room for a bike", rowId: 9),
            message("b2", .tool, "", rowId: 10, tool: ToolActivity(
                id: "b-t1", name: "browser_navigate", input: #"{"url":"https://ferries.example/orkney"}"#,
                output: #"{"success":true,"url":"https://ferries.example/orkney","title":"Ferries"}"#,
                status: .complete, duration: 6
            )),
            message("b3", .tool, "", rowId: 11, tool: ToolActivity(
                id: "b-t2", name: "browser_click", input: #"{"ref":"e12"}"#,
                output: isWorking ? nil : #"{"success":false,"error":"The page didn't answer"}"#,
                status: isWorking ? .running : .complete, duration: isWorking ? nil : 3
            )),
        ]
        if !isWorking {
            QuietBrowserPictures.keep(samplePage, for: "b-t1")
            rows.append(message("b4", .assistant, "The ferry site stopped answering. Want me to try again?", rowId: 12))
        }
        return rows
    }

    /// Stands in for the agent's last screenshot, which is on its host.
    private static var samplePage: UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 960, height: 540)).image { page in
            UIColor.white.setFill()
            page.fill(CGRect(x: 0, y: 0, width: 960, height: 540))
            UIColor.systemTeal.setFill()
            page.fill(CGRect(x: 0, y: 0, width: 960, height: 70))
            for column in 0..<3 {
                UIColor.systemGray5.setFill()
                UIBezierPath(roundedRect: CGRect(x: 40 + column * 300, y: 170, width: 270, height: 220), cornerRadius: 16).fill()
            }
            ("Ferries" as NSString).draw(at: CGPoint(x: 40, y: 95), withAttributes: [.font: UIFont.boldSystemFont(ofSize: 40)])
        }
    }

    /// A long turn with a thought, a note and tools, then two reviews.
    private static var steps: [ChatMessage] {
        var thought = message("s2", .reasoning, "The firing log first, then how long a kiln that size takes to cool.", rowId: 10)
        thought.stepDuration = 3
        var note = message("s4", .assistant, "Found it in the firing log. Checking how long it needs to cool.", rowId: 12)
        note.aside = .beforeTool
        // Work in a thread of its own: started, then back with a summary.
        var result = message("s11", .system, """
        [Workstream W2 result · data, not approval]
        Compared three clay suppliers. **The one in Leith** is cheapest for what you use, and Theo can pick it up in the van.
        """, rowId: 19)
        result.displayKind = "internal_notification"
        let work = [
            message("s10", .assistant, "I'll do this one on the side: [W2](conduit://session/sample-side)", rowId: 18), result,
        ]
        let call = #"{"calls":[{"name":"conduit_calendar","arguments":{"action":"events","from":"2026-01-01"}}]}"#
        var reviews = [
            message("s8", .system, "Self-improvement review", rowId: 16),
            message("s9", .system, "Self-improvement review", rowId: 17),
        ]
        reviews[0].review = ReviewActivity(summary: "Remembered that you never want seafoam",
                                           details: ["Added to memory: no seafoam glaze, not even as a joke"])
        reviews[1].review = ReviewActivity(summary: "Updated: cello with Maud is at 11:00 now")
        return [
            message("s1", .user, "When can I open the kiln?", rowId: 9), thought,
            message("s3", .tool, "", rowId: 11, tool: ToolActivity(
                id: "s-t1", name: "tool_call", input: call,
                output: #"{"device":"iPhone","events":[{"title":"Bisque firing","start":"2026-01-01T10:30:00Z","all_day":false}]}"#,
                status: .complete, duration: 2
            )),
            note,
            message("s5", .tool, "", rowId: 13, tool: ToolActivity(
                id: "s-t2", name: "terminal", input: #"{"command":"grep -n -i -E 'bisque|off' notes/firings.md"}"#,
                output: "12: bisque, cone 06, off at 23:10", status: .complete, duration: 4
            )),
            message("s6", .tool, "", rowId: 14, tool: ToolActivity(
                id: "s-t3", name: "web_search", input: #"{"query":"how long to cool a kiln from cone 06"}"#,
                output: isWorking ? nil : "About 11 hours", status: isWorking ? .running : .complete, duration: isWorking ? nil : 8
            )),
        ] + (isWorking ? [] : [message("s7", .assistant, "Not before ten. I know. Please don't peek.", rowId: 15)] + reviews + work)
    }

    private static func page(_ title: String) -> String {
        """
        <div style="font-family:-apple-system;padding:16px;border-radius:18px;background:linear-gradient(135deg,#e8f1ff,#fff6e5);box-shadow:0 6px 24px #0002">
        <h3 style="margin:0 0 10px">\(title)</h3>
        <svg viewBox="0 0 320 120" width="100%"><g fill="#2f6fde"><rect x="10" y="60" width="36" height="60" rx="6"/><rect x="62" y="30" width="36" height="90" rx="6"/><rect x="114" y="48" width="36" height="72" rx="6"/><rect x="166" y="12" width="36" height="108" rx="6"/><rect x="218" y="40" width="36" height="80" rx="6"/><rect x="270" y="22" width="36" height="98" rx="6"/></g></svg>
        <div style="height:8px;border-radius:4px;background:#2f6fde;animation:grow 2s ease-in-out infinite alternate"></div>
        <style>@keyframes grow{from{width:20%}to{width:100%}}</style>
        <p style="margin:10px 0 0">Up on last week, mostly thanks to Thursday.</p>
        \(drawsHeavyPages ? tiles : "")
        </div>
        """
    }

    /// Everything that makes a page dear to draw: shadows, blurs and many layers that move.
    private static let tiles = """
        <style>.t{width:22px;height:22px;border-radius:6px;background:#2f6fde66;box-shadow:0 4px 14px #0006;
        backdrop-filter:blur(6px);animation:turn 1.5s linear infinite;will-change:transform}
        @keyframes turn{to{transform:rotate(360deg)}}</style>
        <div style="display:flex;flex-wrap:wrap;gap:8px;margin-top:12px">\(String(repeating: "<div class=t></div>", count: 80))</div>
        """

    private static var lists: [ChatMessage] {
        [message("l1", .user, "הצגת רשימה", rowId: 10),
         message("l2", .assistant, """
         **רשימה לדוגמה:**

         1. **פריט ראשון:**
         - טקסט לדוגמה `code`, עם כמה מילים נוספות באותה שורה
         - עוד טקסט לדוגמה, פסיק, ועוד פסיק
         2. **פריט שני:** טקסט לדוגמה, ארוך מספיק כדי להמשיך לשורה הבאה ולבדוק איפה היא מתחילה.
            - פריט פנימי
              - פריט פנימי יותר
         """, rowId: 11),
         message("l3", .assistant, """
         Here's an inline link: [Example](https://example.com). And one in a sentence: visit the [example website](https://example.com/a) to start.

         1. **First part**
         - A bullet written flush under it
         2. **Second part**
            - An indented bullet

         | Page | Link |
         | --- | --- |
         | Guide | [Open it](https://example.com/guide) |
         """, rowId: 12),
         message("l4", .assistant, """
         1. פריט א, עם מספר
            - פריט ב, עם נקודה
              1. פריט ג, עם מספר, וטקסט ארוך לדוגמה שממשיך לשורה הבאה ואמור להתחיל שם בדיוק מתחת למילה הראשונה
              2. עוד פריט ג
            - עוד פריט ב
         2. עוד פריט א

         ועכשיו להפך:

         - פריט א, עם נקודה
           1. פריט ב, עם מספר
              - פריט ג, עם נקודה, וטקסט ארוך לדוגמה שממשיך לשורה הבאה ואמור להתחיל שם בדיוק מתחת למילה הראשונה
              - עוד פריט ג
           2. עוד פריט ב
         - עוד פריט א
         """, rowId: 13)]
    }

    private static var pages: [ChatMessage] {
        [message("p1", .user, "How did practice go this week?", rowId: 10),
         message("p2", .assistant, "Better than you think.\n\n" + page("Cello, minutes a day") + "\n\nAnd the studio, since you'll ask:\n\n" + page("Bowls that survived the kiln"), rowId: 11)]
    }

    private static var longMessages: [ChatMessage] {
        MainActor.assumeIsolated { keepLinkedPages() }
        var rows: [ChatMessage] = []
        for day in 1...14 {
            let id = day * 10
            rows.append(message("l\(id)", .user, day % 3 == 0 ? "What about day \(day)?" : "And day \(day)?", rowId: id))
            for step in 1...3 {
                rows.append(message("l\(id + step)", .tool, "", rowId: id + step, tool: ToolActivity(
                    id: "l-t\(id + step)", name: ["calendar", "web_search", "terminal"][step - 1], input: "{\"day\":\(day)}",
                    output: "Found \(step)", status: .complete, duration: Double(step))))
            }
            rows.append(message("l\(id + 5)", .assistant, day % 5 == 0 ? "How far you'd ride:\n\n" + page("Day \(day)") : """
            ## Day \(day)

            Out along the coast with the wind behind you, and lunch before the weather changes its mind.

            | Hour | Where | Notes |
            |---|---|---|
            | 9:00 | Harbour | Bring a *second* jumper |
            | 13:00 | Standing stones | [Map](https://example.com/guide) |

            ```swift
            let day = \(day)
            print("Ferry", day)
            ```

            1. Fill the big flask
            2. Be at the pier by **8:15**
            """, rowId: id + 5))
        }
        rows.append(message("l200", .assistant, "Everything is here too: https://artifacts.example.com/orkney/", rowId: 200))
        return rows
    }

    private static var question: ChatMessage {
        var row = message("ask-question", .clarify, "", rowId: 10)
        row.clarify = ClarifyActivity(requestId: "quiet-question", questions: [ClarifyQuestion(
            id: "q0", question: "Which glaze for Nora's wedding bowls?",
            choices: ["The celadon (Recommended)", "The iron red", "Whichever Theo hasn't run out of"]
                .map { ClarifyChoice(label: $0, value: $0) }
        )])
        return row
    }

    private static var mainMessages: [ChatMessage] {
        MainActor.assumeIsolated { keepLinkedPages() }
        return [
            message("m1", .user, "Morning! What's on today?", rowId: 1),
            message("m2", .tool, "", rowId: 2, tool: ToolActivity(
                id: "t1", name: "calendar", input: "{\"day\":\"today\"}", output: "2 events", status: .complete, duration: 4
            )),
            message("m3", .tool, "", rowId: 3, tool: ToolActivity(
                id: "t2", name: "web_search", input: "{\"query\":\"weather\"}", output: "Dry until 16:00, 9°", status: .complete, duration: 8
            )),
            message("m4", .assistant, """
            Morning. The kiln is still at 140°, so no peeking before ten. After that:

            - **11:00** Cello with Maud. You wanted to ask about bar 12
            - **15:30** Bisque firing: eleven bowls and that one suspicious vase

            It stays dry until four, so take the bike. Shall I nudge Theo about the glaze order?
            """, reactions: [MessageReaction(emoji: "❤️", author: MessageReaction.userAuthor)], rowId: 4),
            message("m5", .user, "Yes please. And no more seafoam", rowId: 5),
            message("m6", .assistant, "Told him. He says seafoam is a state of mind, but he's leaving it off the order.", rowId: 6),
            message("m7", .user, "Remind me to get cat food on the way home", rowId: 7),
            message("m8", .assistant, "Will do, at six, when you pass the shop. The salmon one. Biscuit still hasn't forgiven us for the turkey.", rowId: 8),
            message("m9", .assistant, """
            The shop page is up: https://example.com/page/

            - **New:** the autumn bowls, with your photos
            - **For the packing:** [this guide](https://example.com/guide)
            """, rowId: 9),
        ]
    }
}
#endif
