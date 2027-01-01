import Foundation

/// Whether the calm interface (`QuietRootView`) stands in for upstream's
/// shell. On by default; Settings > Advanced > "Use full Conduit UI" turns
/// it off.
enum QuietPreference {
    static let key = "quiet.enabled"

    /// Off under XCTest unless a test turns it on, so upstream's tests go on
    /// testing upstream's own behavior.
    static let defaultValue = NSClassFromString("XCTestCase") == nil

    /// Asked thousands of times a second while a chat scrolls (every row,
    /// the scroller, the composer): 2.6% of the main thread in a measured
    /// scroll, all of it the defaults lookup. Kept until the defaults say
    /// something changed.
    static var isOn: Bool {
        cache.lock.lock()
        defer { cache.lock.unlock() }
        if let kept = cache.value { return kept }
        if cache.watch == nil {
            cache.watch = NotificationCenter.default.addObserver(
                forName: UserDefaults.didChangeNotification, object: nil, queue: nil
            ) { _ in
                cache.lock.lock()
                cache.value = nil
                cache.lock.unlock()
            }
        }
        let value = isOn(in: .standard)
        cache.value = value
        return value
    }

    private final class Cache: @unchecked Sendable {
        let lock = NSLock()
        var value: Bool?
        var watch: NSObjectProtocol?
    }

    private static let cache = Cache()

    static func isOn(in defaults: UserDefaults) -> Bool {
        defaults.object(forKey: key) as? Bool ?? defaultValue
    }
}
