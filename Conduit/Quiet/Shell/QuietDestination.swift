import SwiftUI

/// The four tabs, in the rail's and the sidebar's order.
enum QuietTab: String, CaseIterable, Identifiable {
    case chat, feed, ideas, goals

    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .chat: "Main chat"
        case .feed: "Feed"
        case .ideas: "Ideas"
        case .goals: "Goals"
        }
    }

    var symbol: String {
        switch self {
        case .chat: "message"
        case .feed: "newspaper"
        case .ideas: "lightbulb"
        case .goals: "checkmark.square"
        }
    }
}

/// What the content area shows. The open chat is AppState's own, so `.chat`
/// covers the main chat and every side chat.
enum QuietDestination: Hashable {
    case chat, feed, ideas, goals
    case library, connectors
    case space(QuietSpace)
    case channel(SessionSource)

    init(_ tab: QuietTab) {
        switch tab {
        case .chat: self = .chat
        case .feed: self = .feed
        case .ideas: self = .ideas
        case .goals: self = .goals
        }
    }

    var tab: QuietTab? {
        switch self {
        case .chat: .chat
        case .feed: .feed
        case .ideas: .ideas
        case .goals: .goals
        case .library, .connectors, .space, .channel: nil
        }
    }

    var isSpace: Bool { if case .space = self { true } else { false } }

    /// The page has a control of its own in the rail.
    var hasContextButton: Bool { self == .feed || self == .goals || isSpace }
}
