#if targetEnvironment(macCatalyst)
import Combine
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

/// The Mac app's side of the two panels: it loads the AppKit bundle, says
/// what it shows, and does what is asked of it there. Without the bundle
/// there are no panels, and nothing else changes.
@MainActor
final class QuietMacPanels: NSObject, ObservableObject, QuietMacKitHost {
    static let shared = QuietMacPanels()
    static var menuWindowTitle: String { String(localized: "Menu bar chat") }
    private static let showsIconKey = "quiet.mac.menuBar.shows"
    private static let sizeKey = "quiet.mac.menuBar.size"

    private var kit: (any QuietMacKitPlugin)?
    private var isRunning = false
    /// The bundle isn't there, or didn't load.
    @Published private(set) var isMissing = false
    @Published private(set) var hotKey: QuietHotKey?
    @Published private(set) var outcome = QuietHotKeyOutcome.off
    @Published private(set) var isRecording = false
    @Published var showsIcon: Bool {
        didSet {
            UserDefaults.standard.set(showsIcon, forKey: Self.showsIconKey)
            if !showsIcon { _ = ask(.closeMenuWindow) }
            showStatus()
        }
    }
    /// Bots' pictures as the panels draw them.
    private(set) var faces: [String: UIImage] = [:]

    /// Opens a window when none is there to ask for one.
    var openWindow: OpenWindowAction?
    private var seen: [AnyCancellable] = []
    private var status: QuietKitStatus?
    private var looking: Task<Void, Never>?
    private var startWatch: (any NSObjectProtocol)?
    private var appState: AppState { .quiet }
    private var quick: QuietQuickChat { .shared }
    private var menu: QuietMenuChat { .shared }

    override private init() {
        showsIcon = UserDefaults.standard.object(forKey: Self.showsIconKey) as? Bool ?? true
        super.init()
    }

    // MARK: Starting

    /// With the first window in front: a start in the background, for a
    /// push, gets no icon and no hot key.
    func startWithFirstWindow() {
        guard startWatch == nil else { return }
        startWatch = NotificationCenter.default.addObserver(forName: UIScene.didActivateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, !self.isRunning, !self.isMissing else { return }
                // The chat comes first.
                Task {
                    try? await Task.sleep(for: .milliseconds(600))
                    self.start()
                }
            }
        }
    }

    private func load() -> (any QuietMacKitPlugin)? {
        guard let url = Bundle.main.builtInPlugInsURL?.appendingPathComponent("QuietMacKit.bundle"),
              let bundle = Bundle(url: url), bundle.load(),
              let type = bundle.principalClass as? any QuietMacKitPlugin.Type else {
            NSLog("QuietMacKit didn't load: no menu bar icon, no Quick Chat")
            isMissing = true
            return nil
        }
        return type.init()
    }

    private func start() {
        guard !isRunning, !isMissing, let kit = kit ?? load() else { return }
        self.kit = kit
        isRunning = true
        kit.start(self)
        QuietPanelChats.shared.watch()
        quick.show = { [weak self] in _ = self?.ask(.quick($0)) }
        quick.openInApp = { [weak self] in self?.open($0) }
        // The roster draws the faces, and everything the icon says is in
        // one of these.
        appState.objectWillChange.throttle(for: .seconds(1), scheduler: DispatchQueue.main, latest: true)
            .sink { [weak self] _ in self?.showStatus() }.store(in: &seen)
        menu.objectWillChange.merge(with: menu.pick.objectWillChange, QuietChatWaits.shared.objectWillChange)
            .throttle(for: .milliseconds(200), scheduler: DispatchQueue.main, latest: true)
            .sink { [weak self] _ in self?.showStatus() }.store(in: &seen)
        set(QuietHotKey.stored(in: .standard), saves: false)
        showStatus()
        quick.push()
        look()
        #if DEBUG
        runSample()
        #endif
    }

    #if DEBUG
    /// `-QUIET_UI_TEST_PANEL quick|menu` opens that panel, and
    /// `-QUIET_UI_TEST_PANEL_ASK <words>` sends from Quick Chat, some
    /// seconds in, `-QUIET_UI_TEST_PANEL_BOT <bot>` with that bot: no keys and no pointer of the Mac's are used.
    private func runSample() {
        let defaults = UserDefaults.standard
        guard QuietUITestFixture.isEnabled, let panel = defaults.string(forKey: "QUIET_UI_TEST_PANEL") else { return }
        Task {
            try? await Task.sleep(for: .seconds(max(2, defaults.double(forKey: "QUIET_UI_TEST_PANEL_AFTER"))))
            let bot = defaults.string(forKey: "QUIET_UI_TEST_PANEL_BOT")
            guard panel == "quick" else {
                if let bot { menu.picked(bot) }
                return _ = ask(.showMenuWindow)
            }
            if let bot { quick.picked(bot: bot) }
            ask(.showQuick)
            guard let words = defaults.string(forKey: "QUIET_UI_TEST_PANEL_ASK") else { return }
            try? await Task.sleep(for: .seconds(1))
            quick.did(.send(words), of: quick.state().owner)
        }
    }
    #endif

    /// The app quit, though its process is not over yet. It may be opened
    /// again before it is, and then `start` runs again.
    func stop() {
        guard isRunning else { return }
        isRunning = false
        seen = []
        looking?.cancel()
        _ = ask(.hotKey(nil))
        _ = ask(.closeQuick)
        _ = ask(.status(nil))
        status = nil
    }

    @discardableResult
    private func ask(_ order: QuietKitOrder) -> Data? { kit?.take(QuietKitWire.encode(order)) }

    /// The key being handled goes to whoever has the cursor now.
    func sendKeyAgain() -> Bool { ask(.keyAgain) != nil }

    // MARK: The hot key

    func set(_ key: QuietHotKey?, saves: Bool = true) {
        hotKey = key
        if saves { QuietHotKey.store(key, in: .standard) }
        outcome = QuietKitWire.decode(QuietHotKeyOutcome.self, from: ask(.hotKey(key))) ?? .off
        showStatus()
    }

    func record() {
        isRecording = true
        ask(.record)
    }

    func stopRecording() {
        isRecording = false
        ask(.stopRecording)
    }

    func text(_ key: QuietHotKey) -> String { key.text(name: QuietKitWire.decode(String.self, from: ask(.keyName(key.key)))) }

    // MARK: The icon

    private func showStatus() {
        guard isRunning else { return }
        readFaces()
        var next: QuietKitStatus?
        if showsIcon {
            let bot = menu.bot.bot
            let name = appState.quietPanelName(bot)
            let look = menu.look(for: menu.chat)
            let size = Self.storedSize
            let said = switch look {
            case .calm: name
            case .unread: String(localized: "\(name), unread")
            case .working: String(localized: "\(name), working")
            case .waiting: String(localized: "\(name), waiting for you")
            }
            next = QuietKitStatus(
                look: look, name: said, bots: appState.quietKitBots, bot: bot,
                words: .init(open: String(localized: "Open Conduit"), quickChat: String(localized: "Quick Chat"),
                             newChat: String(localized: "New Chat"), showBot: String(localized: "Show bot"),
                             settings: String(localized: "Settings…"), quit: String(localized: "Quit Conduit Quiet"),
                             unread: String(localized: "Unread"), keys: outcome == .on ? hotKey.map(text) : nil),
                width: size.width, height: size.height
            )
        }
        guard next != status else { return }
        status = next
        ask(.status(next))
    }

    private static var storedSize: CGSize {
        let kept = UserDefaults.standard.string(forKey: sizeKey).map(NSCoder.cgSize(for:)) ?? .zero
        return kept.width > 0 && kept.height > 0 ? kept : QuietPanelPlacement.menuSize
    }

    private var drawnFaces: [String: ConversationAgentIdentity] = [:]

    private func readFaces() {
        let bots = appState.quietPanelBots.map(\.name)
        let identities = Dictionary(bots.map { ($0, appState.quietIdentity(of: $0)) }, uniquingKeysWith: { first, _ in first })
        guard identities != drawnFaces else { return }
        drawnFaces = identities
        faces = identities.compactMapValues { identity in
            let renderer = ImageRenderer(content: QuietAgentFace(identity: identity, diameter: 32))
            renderer.scale = 2
            return renderer.uiImage
        }
        ask(.faces(faces.compactMapValues { $0.pngData() }))
    }

    /// With every window closed nothing else asks Hermes for news: now and
    /// then, so the icon is right when someone looks at it.
    private func look() {
        looking = Task { [weak self] in
            while (try? await Task.sleep(for: .seconds(180), tolerance: .seconds(60))) != nil {
                guard let self else { return }
                guard self.showsIcon, self.appState.mergedScenePhase == .background, !self.appState.isSignedOutForBackgroundRun else { continue }
                await QuietWatchChats.whileConnecting(self.appState) {
                    guard await self.appState.connectForBackgroundRun(deadline: Date().addingTimeInterval(20)) else { return }
                    await self.appState.refreshBotRoster()
                }
            }
        }
    }

    // MARK: The menu bar's window

    func menuWindowCame(_ scene: UIWindowScene) {
        // Brought back by the system at a launch, with nobody asking for it.
        guard menu.isOpen else {
            UIApplication.shared.requestSceneSessionDestruction(scene.session, options: nil)
            return
        }
        Task {
            // The window takes the title a moment after its scene.
            for _ in 0..<60 {
                if ask(.adoptMenuWindow(title: Self.menuWindowTitle)) != nil { return }
                try? await Task.sleep(for: .milliseconds(16))
            }
        }
    }

    /// The main window, on that chat.
    func open(_ place: QuietPanelChats.Place) {
        ask(.closeQuick)
        ask(.closeMenuWindow)
        bringMain { [weak self] actions in
            guard let self else { return }
            actions.open(.chat)
            let app = self.appState
            guard QuietPanelChats.shared.isHere(place) else { return }
            // Open there already, and scrolled up maybe: what it waits for
            // is at its end, as it was here.
            if let open = app.activeSessionId, QuietPanelChats.shared.chat(place)?.sessionIDs.contains(open) == true {
                app.requestChatScrollToLatest()
            }
            if let session = place.session {
                app.openAppLink(.session(id: session, profile: place.bot))
            } else if AppState.profilesMatch(place.bot, app.activeProfile) {
                app.openQuietMainChat()
            } else {
                app.quietSwitchAgent(to: place.bot)
            }
        }
    }

    /// The panels close, and the main window does it.
    func leave(then act: @escaping () -> Void) {
        ask(.closeQuick)
        ask(.closeMenuWindow)
        bringMain { _ in act() }
    }

    private func bringMain(then act: @escaping (QuietMacActions) -> Void = { _ in }) {
        ask(.activate)
        guard let openWindow else { return }
        QuietMacMain.shared.bring(openWindow, then: act)
    }

    // MARK: What the bundle tells

    func hear(_ event: Data) {
        guard let event = QuietKitWire.decode(QuietKitEvent.self, from: event) else { return }
        switch event {
        case .recorded(let key):
            isRecording = false
            if let key { set(key) }
        case .quickOpened: quick.opened()
        case .quickClosed: quick.closed()
        case .quick(let act, let owner): quick.did(act, of: owner)
        case .menuOpened(let needsWindow):
            menu.opened()
            if needsWindow { openWindow?(id: QuietMenuChatScene.sceneID, value: 1) }
        case .menuClosed: menu.closed()
        case .menuSized(let width, let height):
            UserDefaults.standard.set(NSCoder.string(for: CGSize(width: width, height: height)), forKey: Self.sizeKey)
            showStatus()
        case .menu(let choice): chose(choice)
        case .screenshot(let file): tookScreenshot(file)
        case .reopened: bringMain()
        }
    }

    // MARK: A picture for a composer

    var canTakeScreenshot: Bool { isRunning }
    private var screenshotAsked: ((NSItemProvider?) -> Void)?

    /// A window or a display the person points out, as a file dropped on the
    /// composer would come; nil if it couldn't be taken.
    func takeScreenshot(_ done: @escaping (NSItemProvider?) -> Void) {
        screenshotAsked = done
        ask(.takeScreenshot)
    }

    private func tookScreenshot(_ file: QuietKitFile?) {
        guard let done = screenshotAsked else { return }
        screenshotAsked = nil
        guard let file else { return done(nil) }
        let url = URL(fileURLWithPath: file.path)
        defer { try? FileManager.default.removeItem(at: url) }
        guard let data = try? Data(contentsOf: url) else { return done(nil) }
        let picture = NSItemProvider(item: data as NSData, typeIdentifier: UTType.png.identifier)
        picture.suggestedName = file.name
        done(picture)
    }

    private func chose(_ choice: QuietKitMenuChoice) {
        switch choice {
        case .openApp: bringMain()
        case .quickChat: ask(.showQuick)
        case .newChat: bringMain { $0.compose(nil) }
        case .settings:
            ask(.activate)
            if let openWindow { QuietMacWindow.settings.open(with: openWindow) }
        case .quit: ask(.quit)
        case .bot(let bot):
            menu.picked(bot)
            showStatus()
        }
    }
}

/// Opening with the Mac, which System Settings lists and can turn off.
@MainActor
enum QuietMacLogin {
    static var status: SMAppService.Status { SMAppService.mainApp.status }

    /// What went wrong, if anything.
    static func set(_ on: Bool) -> String? {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            return nil
        } catch { return error.localizedDescription }
    }
}
#endif
