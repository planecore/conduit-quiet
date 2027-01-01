#if targetEnvironment(macCatalyst) || DEBUG
import Foundation

/// Which bot a panel is with: Quick Chat's, and the menu bar window's. Each
/// keeps its own, and neither follows the main window's: a bot changed there
/// would send the next quick question somewhere the person hadn't picked.
struct QuietPanelBot: Equatable {
    /// Why it isn't the one that was picked.
    enum Notice: Equatable {
        /// Hermes has it no longer.
        case removed(String)
        /// Its chat didn't open.
        case unreachable(String)
    }

    /// What was picked, on which Hermes: another one can have a bot by the
    /// same name.
    struct Choice: Codable, Equatable {
        var dashboard: UUID
        var bot: String
        var name: String
    }

    var bot: String
    var notice: Notice?

    /// `roster`: the bots there are now, nil until Hermes or the saved copy
    /// of its list has said. `failed`: bots whose chat didn't open since the
    /// panel was last opened.
    static func shown(choice: Choice?, dashboard: UUID?, roster: [String]?, main: String, failed: Set<String> = []) -> QuietPanelBot {
        guard let choice, choice.dashboard == dashboard, !AppState.profilesMatch(choice.bot, main) else { return .init(bot: main) }
        guard let roster else { return .init(bot: choice.bot) }
        guard roster.contains(where: { AppState.profilesMatch($0, choice.bot) }) else {
            return .init(bot: main, notice: .removed(choice.name))
        }
        guard !failed.contains(where: { AppState.profilesMatch($0, choice.bot) }) else {
            return .init(bot: main, notice: .unreachable(choice.name))
        }
        return .init(bot: choice.bot)
    }

    static func stored(_ key: String, in defaults: UserDefaults) -> Choice? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(Choice.self, from: $0) }
    }

    static func store(_ choice: Choice?, _ key: String, in defaults: UserDefaults) {
        defaults.set(choice.flatMap { try? JSONEncoder().encode($0) }, forKey: key)
    }

    /// The main bot, for a panel: Hermes' own first bot. Where it has none,
    /// the bot the app is on.
    static func main(defaultBot: String?, inUse: String) -> String { defaultBot ?? inUse }
}

/// One panel's bot, kept across launches.
@MainActor
final class QuietPanelBotPick: ObservableObject {
    static let quick = QuietPanelBotPick(key: "quiet.mac.quickChat.bot")
    static let menu = QuietPanelBotPick(key: "quiet.mac.menuChat.bot")

    private let key: String
    private let defaults: UserDefaults
    @Published private(set) var choice: QuietPanelBot.Choice?
    /// Until the panel opens again: a bot out of reach now may be back then.
    @Published private(set) var failed: Set<String> = []

    init(key: String, defaults: UserDefaults = .standard) {
        self.key = key
        self.defaults = defaults
        choice = QuietPanelBot.stored(key, in: defaults)
    }

    func shown(in appState: AppState) -> QuietPanelBot {
        let bots = appState.quietPanelBots
        return QuietPanelBot.shown(choice: choice, dashboard: appState.activeDashboardID,
                                   roster: bots.isEmpty ? nil : bots.map(\.name), main: appState.quietPanelMainBot, failed: failed)
    }

    func pick(_ bot: String, in appState: AppState) {
        // One of this Hermes' own, whatever list it was picked from.
        guard let dashboard = appState.activeDashboardID,
              appState.quietPanelBots.contains(where: { AppState.profilesMatch($0.name, bot) }) else { return }
        failed = []
        let name = appState.quietPanelName(bot)
        choice = .init(dashboard: dashboard, bot: bot, name: name)
        QuietPanelBot.store(choice, key, in: defaults)
    }

    func noteFailed(_ bot: String) { failed.insert(bot) }
    func panelOpened() { if !failed.isEmpty { failed = [] } }
}

extension AppState {
    /// The bots a panel offers. A hidden one has no chat to open here.
    var quietPanelBots: [BotProfile] { shownBotRoster.filter { !$0.isHiddenByMeta } }

    var quietPanelMainBot: String {
        QuietPanelBot.main(defaultBot: quietPanelBots.first(where: \.isDefault)?.name, inUse: quietMainBot?.name ?? activeProfile)
    }

    /// Whose a panel's words and chats with `bot` are now.
    func quietPanelOwner(_ bot: String) -> QuietKitOwner {
        .init(dashboard: activeDashboardID, account: composerDraftStore.clearCount(for: activeDashboardID), bot: bot)
    }

    /// Nobody signed out of its Hermes since.
    func isSignedInStill(_ owner: QuietKitOwner) -> Bool {
        owner.account == composerDraftStore.clearCount(for: owner.dashboard)
    }

    func quietPanelName(_ bot: String) -> String {
        Self.linkedBot(named: bot, in: shownBotRoster)?.displayLabel ?? profileDisplayName(bot)
    }
}
#endif
