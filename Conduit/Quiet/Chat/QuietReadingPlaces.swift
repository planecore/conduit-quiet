import Foundation

/// Where the person was reading in each chat they left this sitting. Coming
/// back to a chat read partway up opened it at its end: the place was kept
/// only for the next launch, and by its row alone, so a long reply came back
/// at its first line. A switch between chats now comes back to the line. A
/// launch is the other way round in Quiet: it opens on the main chat's
/// latest message, not where that chat was left days ago.
@MainActor
final class QuietReadingPlaces {
    static let shared = QuietReadingPlaces()

    private var places: [(key: ChatScrollSessionKey, place: TranscriptScroller.Anchor)] = []

    /// The chat is left: `place` where it was being read, nil at its end.
    func leave(_ key: ChatScrollSessionKey?, at place: TranscriptScroller.Anchor?) {
        guard QuietPreference.isOn, let key, key.isValid else { return }
        places.removeAll { $0.key == key }
        guard let place, !place.places.isEmpty else { return }
        places.append((key, place))
        if places.count > 40 { places.removeFirst() }
    }

    /// The place to come back to, or nil for a chat left at its end or not
    /// read this sitting.
    func place(for key: ChatScrollSessionKey?, identity: ChatScrollSessionIdentity) -> TranscriptScroller.Anchor? {
        guard QuietPreference.isOn, let key else { return nil }
        return places.last { $0.key == key || identity.areEquivalent($0.key, key) }?.place
    }

    /// The chat a launch comes back to stays the bot's main chat. Upstream
    /// remembers the chat that was open last and brings its saved copy back
    /// first: after a side chat, a launch showed nothing until Hermes had
    /// answered and the main chat could take the side chat's place. Kept as
    /// the main chat, its saved copy is there as soon as it is read.
    nonisolated static func keepsMainChat(over reference: SessionReference?, kept: SessionReference?, profile: String) -> Bool {
        guard QuietPreference.isOn, reference?.kind != .bot, let kept, kept.kind == .bot else { return false }
        let bot = kept.scopeProfile.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return bot == profile.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// A launch's own restoration, at the chat's end unless it goes to a
    /// question that waits.
    static func atLaunch(_ request: ChatResumeRestorationRequest) -> ChatResumeRestorationRequest {
        guard QuietPreference.isOn, case .snapshot = request.destination else { return request }
        return ChatResumeRestorationRequest(generation: request.generation, sessionKey: request.sessionKey, destination: .latest)
    }
}
