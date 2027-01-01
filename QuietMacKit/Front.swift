import AppKit

/// The app comes forward for a window that needs it there to get keys, and
/// the app that was in front has its place back after.
@MainActor
final class Front {
    private var before: NSRunningApplication?
    /// The app is opening itself: nobody clicked it in the Dock.
    private(set) static var opensItself = false

    func note() { before = NSWorkspace.shared.frontmostApplication }
    func forget() { before = nil }

    /// An app opened with the Mac, which was never in front, may not put
    /// itself there, and its window gets no keys. Opened once more, as from
    /// the Dock, it may.
    func take(while isWanted: @escaping @MainActor () -> Bool, _ then: @escaping @MainActor () -> Void = {}) {
        NSApp.activate(ignoringOtherApps: true)
        then()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            guard isWanted(), !NSApp.isActive else { return }
            let how = NSWorkspace.OpenConfiguration()
            how.activates = true
            how.addsToRecentItems = false
            Self.opensItself = true
            NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: how) { _, _ in
                Task { @MainActor in
                    if isWanted() { then() }
                    try? await Task.sleep(for: .milliseconds(300))
                    Self.opensItself = false
                }
            }
        }
    }

    /// Not where the person went to another app by themselves.
    func giveBack() {
        defer { before = nil }
        guard let before, before != .current, !before.isTerminated, NSApp.isActive else { return }
        NSApp.yieldActivation(to: before)
        before.activate(from: .current, options: [])
    }
}
