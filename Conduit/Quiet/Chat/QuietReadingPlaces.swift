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

    /// A launch's own restoration, at the chat's end unless it goes to a
    /// question that waits.
    static func atLaunch(_ request: ChatResumeRestorationRequest) -> ChatResumeRestorationRequest {
        guard QuietPreference.isOn, case .snapshot = request.destination else { return request }
        return ChatResumeRestorationRequest(generation: request.generation, sessionKey: request.sessionKey, destination: .latest)
    }
}
