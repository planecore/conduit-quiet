#if os(macOS) || targetEnvironment(macCatalyst) || DEBUG
import Foundation

/// A key with modifiers that opens Quick Chat from any app. The key is a
/// place on the keyboard, not a letter, so it stays the same key whatever
/// layout is in use.
struct QuietHotKey: Codable, Equatable {
    struct Modifiers: OptionSet, Codable, Equatable {
        let rawValue: Int
        static let control = Modifiers(rawValue: 1)
        static let option = Modifiers(rawValue: 2)
        static let shift = Modifiers(rawValue: 4)
        static let command = Modifiers(rawValue: 8)

        /// In the order the system's menus write them.
        var text: String {
            [(Self.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
                .filter { contains($0.0) }.map(\.1).joined()
        }
    }

    /// The key's own number, `kVK_…`.
    var key: Int
    var modifiers: Modifiers

    /// ⌥⇧Space. ⌥Space is another assistant's, ⌃Space and ⌃⌥Space change the
    /// input source, ⌘Space is Spotlight and ⇧⌘Space a password manager's.
    static let standard = QuietHotKey(key: 49, modifiers: [.option, .shift])

    /// Whether it can be one: a key alone, or with Shift, is a key people
    /// type, and one with ⌘ alone is what every app has its own commands on
    /// (⌘C, ⌘W, ⌘Q), which would be taken from all of them. An F key may
    /// stand alone.
    var isUsable: Bool {
        guard (0...127).contains(key), !Self.modifierKeys.contains(key) else { return false }
        if Self.functionKeys[key] != nil { return true }
        return modifiers != .command && !modifiers.isDisjoint(with: [.control, .option, .command])
    }

    /// As the system's menus write it. `name` is what the key types in the
    /// layout in use.
    func text(name: String?) -> String {
        modifiers.text + (Self.names[key] ?? Self.functionKeys[key] ?? name.map { $0.uppercased() } ?? "#\(key)")
    }

    private static let modifierKeys: Set<Int> = [54, 55, 56, 57, 58, 59, 60, 61, 62, 63]
    private static let functionKeys: [Int: String] = [
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8", 101: "F9", 109: "F10",
        103: "F11", 111: "F12", 105: "F13", 107: "F14", 113: "F15", 106: "F16", 64: "F17", 79: "F18", 80: "F19", 90: "F20",
    ]
    /// Keys that type nothing to be named by.
    private static let names: [Int: String] = [
        49: "Space", 36: "↩", 48: "⇥", 51: "⌫", 53: "⎋", 76: "⌤", 117: "⌦", 115: "↖", 119: "↘", 116: "⇞", 121: "⇟",
        123: "←", 124: "→", 125: "↓", 126: "↑",
    ]

    // MARK: Kept

    static let storageKey = "quiet.mac.quickChat.hotKey"
    private static let off = "off"

    /// The one in use: the standard one until another is chosen, nil when it
    /// is turned off. What can't be read is the standard one.
    static func stored(in defaults: UserDefaults) -> QuietHotKey? {
        guard let text = defaults.string(forKey: storageKey) else { return .standard }
        return text == off ? nil : parse(text) ?? .standard
    }

    static func store(_ key: QuietHotKey?, in defaults: UserDefaults) {
        defaults.set(key.map(\.stored) ?? off, forKey: storageKey)
        if let key { defaults.set(key.stored, forKey: lastKey) }
    }

    private static let lastKey = "quiet.mac.quickChat.lastHotKey"

    /// The one used last, for turning it on again.
    static func last(in defaults: UserDefaults) -> QuietHotKey {
        defaults.string(forKey: lastKey).flatMap(parse) ?? .standard
    }

    var stored: String { "\(key):\(modifiers.rawValue)" }

    static func parse(_ text: String) -> QuietHotKey? {
        let parts = text.split(separator: ":", omittingEmptySubsequences: false).map { Int($0) }
        guard parts.count == 2, let key = parts[0], let modifiers = parts[1], (0...15).contains(modifiers) else { return nil }
        let parsed = QuietHotKey(key: key, modifiers: Modifiers(rawValue: modifiers))
        return parsed.isUsable ? parsed : nil
    }
}

/// How asking the system for a hot key went.
enum QuietHotKeyOutcome: Codable, Equatable {
    case off, on
    /// The system has the same keys for something of its own.
    case takenBySystem
    /// The system refused, with its own number for why.
    case refused(Int)
}
#endif
