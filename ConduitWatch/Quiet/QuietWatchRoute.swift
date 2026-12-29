import Foundation

/// A place in Quiet's Watch app that a complication opens, as the link the
/// complication carries. Built into the complications too, which is why it
/// stands apart from the screens.
enum QuietWatchRoute: String, Equatable {
    /// The main bot's chat.
    case chat
    /// The main bot's chat, already recording a voice message.
    case voice
    /// The app as it was left.
    case open

    var url: URL { URL(string: "conduitwatch://\(rawValue)")! }

    init?(url: URL) {
        guard url.scheme == "conduitwatch", let place = url.host, let route = Self(rawValue: place) else { return nil }
        self = route
    }
}
