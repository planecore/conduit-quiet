import Foundation

/// Whether the calm interface (`QuietRootView`) stands in for upstream's
/// shell. On by default; Settings > Advanced > "Use full Conduit UI" turns
/// it off.
enum QuietPreference {
    static let key = "quiet.enabled"

    /// Off under XCTest unless a test turns it on, so upstream's tests go on
    /// testing upstream's own behavior.
    static let defaultValue = NSClassFromString("XCTestCase") == nil

    static var isOn: Bool { isOn(in: .standard) }

    static func isOn(in defaults: UserDefaults) -> Bool {
        defaults.object(forKey: key) as? Bool ?? defaultValue
    }
}
