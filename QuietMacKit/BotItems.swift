import AppKit

/// A bot in a menu: its picture, its name, and whether it has news.
@MainActor
enum BotItems {
    static func dress(_ item: NSMenuItem, as bot: QuietKitBot, face: NSImage?, unread: String?) {
        if let face, let small = face.copy() as? NSImage {
            small.size = NSSize(width: 20, height: 20)
            item.image = small
            // macOS 27 leaves menus' pictures out unless they are asked for.
            if #available(macOS 27.0, *) { item.preferredImageVisibility = .visible }
        }
        guard bot.isUnread, let unread else { return }
        item.badge = NSMenuItemBadge(string: "●")
        item.setAccessibilityLabel("\(bot.name), \(unread)")
    }
}
