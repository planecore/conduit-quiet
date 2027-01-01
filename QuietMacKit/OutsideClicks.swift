import AppKit

/// Tells a panel when the person has gone elsewhere: a click outside it, or
/// another app in front. A file picked up in another app, to be dropped on
/// the panel, is neither: it is known for a drag once it has moved.
@MainActor
final class OutsideClicks {
    private let isInside: (NSWindow?) -> Bool
    private let isOwn: (CGPoint) -> Bool
    private let left: () -> Void
    private let dropped: (CGPoint) -> Void
    private var monitors: [Any] = []
    private var observer: (any NSObjectProtocol)?
    private var pressedAt: CGPoint?
    private var draggedFar = false
    private var frontApp: pid_t?
    private var changedApp = false

    /// `isOwn`: a place whose clicks come to the app by themselves, though the
    /// system's own process draws it. `dropped`: where a drag from another app
    /// ended.
    init(isInside: @escaping (NSWindow?) -> Bool, isOwn: @escaping (CGPoint) -> Bool = { _ in false }, left: @escaping () -> Void, dropped: @escaping (CGPoint) -> Void = { _ in }) {
        self.isInside = isInside
        self.isOwn = isOwn
        self.left = left
        self.dropped = dropped
    }

    func start() {
        stop()
        frontApp = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let buttons: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown, .leftMouseDragged, .leftMouseUp]
        // Clicks in other apps, which a mouse's events give without asking
        // for anything; keys are not among them.
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: buttons, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.took(event) }
        }) { monitors.append(monitor) }
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] event in
            MainActor.assumeIsolated {
                if let self, !self.isInside(event.window) { self.left() }
            }
            return event
        }) { monitors.append(monitor) }
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let app = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier
            MainActor.assumeIsolated { self?.cameForward(app) }
        }
    }

    func stop() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        if let observer { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        observer = nil
        pressedAt = nil
        changedApp = false
    }

    private func took(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown where isOwn(NSEvent.mouseLocation): pressedAt = nil
        case .leftMouseDown:
            pressedAt = NSEvent.mouseLocation
            draggedFar = false
        case .leftMouseDragged:
            guard let pressedAt else { return }
            let now = NSEvent.mouseLocation
            if hypot(now.x - pressedAt.x, now.y - pressedAt.y) > 6 { draggedFar = true }
        case .leftMouseUp:
            // The end of the click that opened the panel, on the menu bar's
            // icon: the system's own process holds that, so it counts as
            // elsewhere.
            guard pressedAt != nil else { return }
            let wasDrag = draggedFar
            pressedAt = nil
            changedApp = false
            if wasDrag { dropped(NSEvent.mouseLocation) } else { left() }
        default: left()
        }
    }

    private func cameForward(_ app: pid_t?) {
        guard app != ProcessInfo.processInfo.processIdentifier else { return }
        guard app != frontApp || changedApp else { return }
        // A press there brought it forward: what the press becomes decides.
        guard NSEvent.pressedMouseButtons == 0 else {
            changedApp = true
            return
        }
        left()
    }
}
