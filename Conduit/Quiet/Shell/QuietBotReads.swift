import Foundation

/// How far each bot's main chat was read, told to the person's other
/// devices. Upstream keeps it on each one, so a chat read on the phone kept
/// its bot's dot on the Mac. It goes with Quiet's own settings, a key for
/// each bot: two devices that read different chats never undo each other.
enum QuietBotReads {
    static func key(_ bot: String) -> String? {
        let key = "quiet.seen.\(bot.lowercased())"
        // What the plugin takes for a name.
        return key.range(of: "^[a-z][a-z0-9_.-]{0,63}$", options: .regularExpression) == nil ? nil : key
    }

    /// What to tell: read up to the chat's newest message, or to where it
    /// was left. By Hermes' clock where it can be, and still while nothing
    /// new comes, so looking at a chat again sends nothing.
    static func told(seen: TimeInterval?, activity: TimeInterval?) -> Int? {
        guard let seen, seen > 0 else { return nil }
        return Int(min(seen, activity ?? seen).rounded(.up))
    }

    /// What to take: only a later time than this device's own.
    static func taken(_ value: Any?, seen: TimeInterval?, now: Date) -> Date? {
        guard let time = (value as? NSNumber)?.doubleValue, time > seen ?? 0 else { return nil }
        return min(Date(timeIntervalSince1970: time), now)
    }
}

extension AppState {
    var quietBotReadSlots: [SyncedPreferenceSlot] {
        shownBotRoster.compactMap { bot in
            guard !bot.isHiddenByMeta, let key = QuietBotReads.key(bot.name) else { return nil }
            let ids = botChatReadIDs(bot, dashboardID: nil)
            guard !ids.isEmpty else { return nil }
            return SyncedPreferenceSlot(
                key: key,
                read: { [weak self] in
                    QuietBotReads.told(seen: self?.chatReadState.botChatSeenTime(for: ids), activity: Self.botChatActivity(bot))
                },
                write: { [weak self] value in
                    guard let self, let at = QuietBotReads.taken(
                        value, seen: self.chatReadState.botChatSeenTime(for: ids), now: self.chatReadStateNow()
                    ) else { return }
                    self.updateChatReadState { $0.markBotChatSeen(sessionIDs: ids, at: at) }
                    self.scheduleAppIconBadgeRefresh()
                }
            )
        }
    }
}
