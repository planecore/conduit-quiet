import Foundation
import Security

/// QUIET: which app this build is, worked out from the bundle it runs in, so
/// a fork's App Groups follow its bundle id with no list of names to edit.
///
/// It lives beside DateOrder because every target compiles that folder, under
/// upstream's project.yml and under project.quiet.yml alike.
enum QuietAppIdentity {
    /// The extensions' own endings: the app's id is what comes before them.
    static let extensionSuffixes = [
        ".NotificationService", ".LocationPush", ".widgets", ".ShareExtension",
        ".watchkitapp.widgets", ".watchkitapp",
    ]
    static let upstreamBundleID = "com.milim.relay"

    static let appBundleID = appBundleID(running: Bundle.main.bundleIdentifier)
    static let notificationsGroup = "group.\(appBundleID).notifications"
    static let launcherGroup = "group.\(appBundleID).launcher"

    /// A query for what the app and its extensions share in the Keychain. An
    /// App Group is a Keychain group on an iPhone and not on a Mac, where the
    /// first of their own groups, the default, is the same for all of them.
    static func sharedKeychain(_ query: [String: Any]) -> [String: Any] {
        #if targetEnvironment(macCatalyst)
        query.filter { $0.key != kSecAttrAccessGroup as String }
        #else
        query
        #endif
    }

    /// The app's bundle id, given the running bundle's: an extension's id
    /// without its ending. No id at all (a bare test runner) is upstream's.
    static func appBundleID(running identifier: String?) -> String {
        guard let identifier, !identifier.isEmpty else { return upstreamBundleID }
        // Longest first: the Watch widgets' ending holds the widgets'.
        let suffix = extensionSuffixes
            .sorted { $0.count > $1.count }
            .first { identifier.hasSuffix($0) && identifier.count > $0.count }
        return suffix.map { String(identifier.dropLast($0.count)) } ?? identifier
    }
}
