import Foundation

/// What the iPhone's settings say of Quiet's Watch app. Upstream's words
/// describe its own: a call that starts as the app opens, and a list of
/// bots to call.
enum QuietWatchWords {
    static var about: String {
        String(localized: """
        Open Conduit on your Watch for your bots' faces. Swipe from one to the next, and tap a face for its chat: type, \
        hold a voice message, or call from there. A tapped notification starts no call, unless it's a call from Hermes. \
        Pick the voice for calls in the Watch app's Settings: Gemini Live and Qwen Live run on the Watch; GPT-Live, Grok \
        and Local Live, your own speech server, run on your Hermes host. Calls keep going with your wrist down and your \
        iPhone locked, and are saved to voice history.
        """)
    }

    static var order: String {
        String(localized: "The Watch shows your bots' faces with this one first: swipe to another.")
    }
}
