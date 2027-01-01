import SwiftUI

/// Where each bot's main chat is, as Hermes last said. Opening a main chat
/// asks Hermes for it every time, and shows nothing until the answer: with
/// the last answer kept, it opens at once. Hermes is still asked, and the
/// chat is opened again if the answer changed.
@MainActor
final class QuietMainChatLookup {
    static let shared = QuietMainChatLookup()

    private struct Key: Hashable {
        let bot: String
        /// The bot's chat as its list names it, with the chat it has become
        /// since Hermes shortened it: a new one of either is a new question.
        let listed: [String?]
        let epoch: Int

        init(_ bot: BotProfile, epoch: Int) {
            self.bot = bot.name
            listed = [bot.canonicalSession?.id, bot.canonicalSession?.resolvedID]
            self.epoch = epoch
        }
    }

    private weak var client: HermesClient?
    private var answers: [Key: [BotChatLookupRow]] = [:]

    func answer(for bot: BotProfile, client: HermesClient, epoch: Int) -> [BotChatLookupRow]? {
        guard client === self.client else { return nil }
        return answers[Key(bot, epoch: epoch)]
    }

    func keep(_ rows: [BotChatLookupRow], for bot: BotProfile, client: HermesClient, epoch: Int) {
        if client !== self.client {
            self.client = client
            answers = [:]
        }
        // No chat yet, or none to be sure of: the next open must ask.
        answers[Key(bot, epoch: epoch)] = Self.chat(in: rows, for: bot) == nil ? nil : rows
    }

    /// The chat an answer opens, as upstream reads it: nil for one that
    /// makes a chat or refuses.
    static func chat(in rows: [BotChatLookupRow], for bot: BotProfile) -> [String]? {
        guard case .success(.openExisting(let registry, let resume)) =
                BotChatResolver.resolve(rows: rows, rosterCanonicalID: bot.canonicalSessionID) else { return nil }
        return [registry, resume]
    }

    func forget(_ bot: BotProfile) {
        answers = answers.filter { $0.key.bot != bot.name }
    }
}

extension AppState {
    /// The last answer for this bot's main chat, with Hermes asked again
    /// behind it. Nil where it has to be asked first.
    func quietKeptMainChatLookup(_ bot: BotProfile, client: HermesClient, epoch: Int) -> [BotChatLookupRow]? {
        // Tests put their own lookup in, and count how often it is asked.
        guard QuietPreference.isOn, chatResumeLifecycleOperations.findBotChat == nil,
              let kept = QuietMainChatLookup.shared.answer(for: bot, client: client, epoch: epoch) else { return nil }
        Task { [weak self] in
            let fresh: [BotChatLookupRow]
            do {
                fresh = try await client.findBotChatSession(profile: bot.name)
            } catch {
                // Gone, or not to be known now: asked first next time.
                if HermesClient.isSessionNotFoundError(error) { QuietMainChatLookup.shared.forget(bot) }
                return
            }
            guard let self, self.botOpenFenceIsCurrent(epoch: epoch, client: client) else { return }
            QuietMainChatLookup.shared.keep(fresh, for: bot, client: client, epoch: epoch)
            // It moved meanwhile (a new chat begun on another device): the
            // one opened is the old one.
            guard let now = QuietMainChatLookup.chat(in: fresh, for: bot), now != QuietMainChatLookup.chat(in: kept, for: bot),
                  self.activeBotChatProfile == bot.name, !self.isVoiceInUse,
                  self.turnState == .idle else { return }
            // Behind whatever page the person is on by now.
            self.quietOpenUnderPage { self.openBotChatFromHome(bot, zooms: false) }
        }
        return kept
    }

    func quietKeepMainChatLookup(_ rows: [BotChatLookupRow], bot: BotProfile, client: HermesClient, epoch: Int) {
        guard QuietPreference.isOn, chatResumeLifecycleOperations.findBotChat == nil else { return }
        QuietMainChatLookup.shared.keep(rows, for: bot, client: client, epoch: epoch)
    }
}

/// The chat left stays in sight for a moment while another is on its way,
/// where upstream hides it at once: the wait is most often a fraction of a
/// second, and an empty page in between reads as a flash. It takes no
/// touches meanwhile (ChatView), and past the moment it is hidden under the
/// coming chat's status, as upstream has it.
struct QuietLeftChatHold: ViewModifier {
    let awaits: Bool
    let skipsGrace: Bool

    @State private var isOver = false

    private static let moment: Duration = .milliseconds(700)

    func body(content: Content) -> some View {
        let hides = awaits && isOver
        content
            .opacity(hides ? 0 : 1)
            .overlay {
                if hides {
                    ChatOpeningStatus(skipsGrace: skipsGrace)
                        .padding(.top, 12)
                        .frame(maxHeight: .infinity, alignment: .top)
                }
            }
            .task(id: awaits) {
                isOver = false
                guard awaits, (try? await Task.sleep(for: Self.moment)) != nil else { return }
                isOver = true
            }
    }
}
