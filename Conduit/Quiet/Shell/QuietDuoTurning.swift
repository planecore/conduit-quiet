import UIKit

/// A Duo's cover turns with the phone, as it does in any app that lists
/// landscape. Info.plist lists portrait alone for an iPhone, so one held
/// sideways at launch isn't started sideways and then spun upright, and
/// that list is what iOS went by on the cover: `InterfaceOrientationGate`
/// asks here instead. An open Duo turns by itself, whatever is listed.
///
/// The cover stays upright from a launch until the phone is next turned.
@MainActor
enum QuietDuoTurning {
    /// This is a Duo, and it has been turned since the app started.
    private(set) static var turns = false
    private static var watch: NSObjectProtocol?
    private static var listensSince = Date.distantPast
    /// The phone's own way up comes as a first "turn" a moment after the
    /// start. Taken for one, it would spin a cover held sideways.
    private static let firstReading: TimeInterval = 3

    /// Called once, as the app finishes launching.
    static func listen() {
        guard watch == nil, UIDevice.current.userInterfaceIdiom == .phone else { return }
        listensSince = Date()
        UIDevice.current.beginGeneratingDeviceOrientationNotifications()
        watch = NotificationCenter.default.addObserver(
            forName: UIDevice.orientationDidChangeNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated { deviceTurned() }
        }
    }

    private static func deviceTurned() {
        guard !turns, Date().timeIntervalSince(listensSince) > firstReading,
              UIDevice.current.orientation.isLandscape, hasStrip else { return }
        turns = true
        InterfaceOrientationGate.quietAskAgain()
    }

    /// The status strip down one side of an upright window, which only a
    /// Duo's cover has.
    private static var hasStrip: Bool {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .filter { $0.effectiveGeometry.interfaceOrientation.isPortrait }
            .flatMap(\.windows)
            .contains { max($0.safeAreaInsets.left, $0.safeAreaInsets.right) >= V2StatusStrip.minimumWidth }
    }
}
