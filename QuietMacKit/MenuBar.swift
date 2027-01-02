import AppKit
import Quartz

/// The icon in the menu bar, and the app's own window under it. That window
/// is one of the app's scenes, so its chat is drawn by the app; here it only
/// gets its place. A scene's window can't be over another app's full screen
/// by itself: it goes there as the child of a panel that can.
@MainActor
final class MenuBar: NSObject {
    private let tell: (QuietKitEvent) -> Void
    private var item: NSStatusItem?
    private var status: QuietKitStatus?
    private weak var window: NSWindow?
    private let front = Front()
    private var isOpen = false
    private var escape: Any?
    private var coming: (any NSObjectProtocol)?
    private var previewing: (any NSObjectProtocol)?
    private var previewLevel: NSWindow.Level?
    var faces: [String: NSImage] = [:]
    private var observers: [any NSObjectProtocol] = []
    private lazy var clicks = OutsideClicks(isInside: { [weak self] in self?.isOurs($0) ?? true },
                                            isOwn: { [weak self] in self?.isOwn($0) ?? false },
                                            left: { [weak self] in self?.leftByClick() },
                                            dropped: { [weak self] in self?.dropped(at: $0) })

    private lazy var carrier: NSPanel = {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.ignoresMouseEvents = true
        panel.setAccessibilityElement(false)
        return panel
    }()

    init(tell: @escaping (QuietKitEvent) -> Void) { self.tell = tell }

    // MARK: The icon

    func show(_ next: QuietKitStatus?) {
        guard let next else {
            close(returns: false)
            if let item { NSStatusBar.system.removeStatusItem(item) }
            item = nil
            status = nil
            return
        }
        if item == nil {
            let made = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            made.autosaveName = "QuietMenuChat"
            made.button?.target = self
            made.button?.action = #selector(clicked)
            made.button?.sendAction(on: [.leftMouseDown, .rightMouseDown])
            item = made
        }
        if status?.look != next.look || status?.name != next.name || status == nil {
            item?.button?.image = Self.picture(next.look, name: next.name)
            item?.button?.toolTip = next.name
            item?.button?.setAccessibilityLabel(next.name)
        }
        status = next
    }

    private static func picture(_ look: QuietKitStatus.Look, name: String) -> NSImage? {
        let symbol = switch look {
        case .calm: "bubble.left"
        case .unread: "bubble.left.fill"
        case .working: "ellipsis.bubble"
        case .waiting: "exclamationmark.bubble"
        }
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: name)?
            .withSymbolConfiguration(.init(pointSize: 14, weight: .medium))
        image?.isTemplate = true
        return image
    }

    @objc private func clicked() {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseDown || event?.modifierFlags.contains(.control) == true {
            close(returns: false)
            popMenu()
        } else if isOpen {
            close(returns: true)
        } else {
            open()
        }
    }

    private func popMenu() {
        guard let status, let button = item?.button else { return }
        let menu = NSMenu()
        menu.autoenablesItems = false
        func add(_ title: String, _ choice: QuietKitMenuChoice, in menu: NSMenu, checked: Bool = false) {
            let item = NSMenuItem(title: title, action: #selector(chose(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = QuietKitWire.encode(choice)
            item.state = checked ? .on : .off
            menu.addItem(item)
        }
        add(status.words.open, .openApp, in: menu)
        add(status.words.quickChat, .quickChat, in: menu)
        if let keys = status.words.keys { menu.items.last?.badge = NSMenuItemBadge(string: keys) }
        add(status.words.newChat, .newChat, in: menu)
        if status.bots.count > 1 {
            menu.addItem(.separator())
            let bots = NSMenu()
            for bot in status.bots {
                add(bot.name, .bot(bot.id), in: bots, checked: bot.id == status.bot)
                if let item = bots.items.last { BotItems.dress(item, as: bot, face: faces[bot.id], unread: status.words.unread) }
            }
            let parent = NSMenuItem(title: status.words.showBot, action: nil, keyEquivalent: "")
            parent.submenu = bots
            menu.addItem(parent)
        }
        menu.addItem(.separator())
        add(status.words.settings, .settings, in: menu)
        add(status.words.quit, .quit, in: menu)
        button.highlight(true)
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.maxY + 5), in: button)
        button.highlight(false)
    }

    @objc private func chose(_ item: NSMenuItem) {
        guard let choice = QuietKitWire.decode(QuietKitMenuChoice.self, from: item.representedObject as? Data) else { return }
        tell(.menu(choice))
    }

    // MARK: The window

    func open() {
        guard item != nil, !isOpen else { return }
        isOpen = true
        front.note()
        item?.button?.highlight(true)
        if window == nil {
            hideNewWindow()
            tell(.menuOpened(needsWindow: true))
        } else {
            place()
            tell(.menuOpened(needsWindow: false))
        }
    }

    /// The app's window is there, wherever the system put it.
    func adopt(title: String) -> Bool {
        guard let found = NSApp.windows.first(where: { $0.title == title }) else { return false }
        if window !== found {
            window = found
            found.titlebarAppearsTransparent = true
            found.titleVisibility = .hidden
            found.styleMask.insert([.fullSizeContentView, .resizable])
            found.styleMask.remove(.miniaturizable)
            for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
                found.standardWindowButton(button)?.isHidden = true
            }
            found.isMovable = false
            found.isExcludedFromWindowsMenu = true
            found.isRestorable = false
            found.tabbingMode = .disallowed
            found.animationBehavior = .none
            found.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
            let center = NotificationCenter.default
            observers.forEach(center.removeObserver)
            observers = [
                center.addObserver(forName: NSWindow.didEndLiveResizeNotification, object: found, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.resized() }
                },
                center.addObserver(forName: NSWindow.willCloseNotification, object: found, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.wentAway() }
                },
            ]
        }
        stopHiding()
        if isOpen {
            place()
        } else {
            found.orderOut(nil)
        }
        found.alphaValue = 1
        return true
    }

    /// The system shows a new window where it likes first, with a title bar:
    /// unseen until it has its place.
    private func hideNewWindow() {
        let known = Set(NSApp.windows.map(ObjectIdentifier.init))
        coming = NotificationCenter.default.addObserver(forName: NSWindow.didUpdateNotification, object: nil, queue: nil) { note in
            MainActor.assumeIsolated {
                guard let window = note.object as? NSWindow, !known.contains(ObjectIdentifier(window)), !(window is NSPanel),
                      window.styleMask.contains(.titled) else { return }
                window.alphaValue = 0
            }
        }
        // Should it never be found, no window stays unseen.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self, self.coming != nil else { return }
            self.stopHiding()
            for window in NSApp.windows where window.alphaValue == 0 && window.styleMask.contains(.titled) { window.alphaValue = 1 }
        }
    }

    private func stopHiding() {
        if let coming { NotificationCenter.default.removeObserver(coming) }
        coming = nil
    }

    /// The icon, whose click closed the window and opened it again; and what
    /// the system draws in the window from a process of its own.
    private func isOwn(_ point: CGPoint) -> Bool {
        iconFrame?.contains(point) == true || window.map { $0.isVisible && $0.frame.contains(point) } == true
    }

    /// Not while a file is chosen for it: the chooser is the system's own
    /// process too, and a click in it took the window away.
    private func leftByClick() {
        guard !NSApp.windows.contains(where: { $0 is NSSavePanel && $0.isVisible }) else { return }
        close(returns: false)
    }

    private var iconFrame: CGRect? {
        guard let button = item?.button, let bar = button.window else { return nil }
        return bar.convertToScreen(button.convert(button.bounds, to: nil))
    }

    /// Whether a window of the app's is there to see, this one aside.
    var hasOtherWindow: Bool {
        NSApp.windows.contains { $0.isVisible && $0.styleMask.contains(.titled) && !($0 is NSPanel) && $0 !== window }
    }

    /// `place`: one it had already, which the icon may have left since.
    private func place(at place: CGRect? = nil) {
        guard let window, let status, let icon = iconFrame else { return }
        let screens = NSScreen.screens
        let index = QuietPanelPlacement.display(at: CGPoint(x: icon.midX, y: icon.midY), in: screens.map(\.frame))
        guard let screen = index.map({ screens[$0] }) ?? NSScreen.main else { return }
        let frame = place ?? QuietPanelPlacement.menu(size: CGSize(width: status.width, height: status.height), under: icon, in: screen.visibleFrame)
        window.minSize = QuietPanelPlacement.menuMinimum
        carrier.setFrame(frame, display: false)
        carrier.orderFrontRegardless()
        window.setFrame(frame, display: true)
        window.level = carrier.level
        if window.parent !== carrier { carrier.addChildWindow(window, ordered: .above) }
        comeForward()
        clicks.start()
        raisePreviews()
        if escape == nil {
            escape = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, event.keyCode == 53, event.window === self.window, self.window?.attachedSheet == nil,
                      (self.window?.firstResponder as? any NSTextInputClient)?.hasMarkedText() != true else { return event }
                self.close(returns: true)
                return nil
            }
        }
    }

    /// A file opened from the window showed behind it, in the system's own
    /// preview, which is one for the whole app.
    private func raisePreviews() {
        guard previewing == nil else { return }
        previewing = NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: nil, queue: nil) { [weak self] note in
            MainActor.assumeIsolated {
                guard let self, self.isOpen, self.previewLevel == nil, let preview = note.object as? QLPreviewPanel else { return }
                self.previewLevel = preview.level
                preview.level = NSWindow.Level(self.carrier.level.rawValue + 1)
            }
        }
    }

    private func lowerPreviews() {
        if let previewing { NotificationCenter.default.removeObserver(previewing) }
        previewing = nil
        if let previewLevel, QLPreviewPanel.sharedPreviewPanelExists() { QLPreviewPanel.shared()?.level = previewLevel }
        previewLevel = nil
    }

    /// A file from another app, which is in front now: here it is written on.
    private func dropped(at point: CGPoint) {
        guard isOpen, let window, window.frame.contains(point) else { return }
        comeForward()
    }

    private func comeForward() {
        front.take(while: { [weak self] in self?.isOpen == true }, { [weak self] in self?.window?.makeKeyAndOrderFront(nil) })
    }

    /// Out of the way while something behind it is pointed out, still open.
    func stepsAside(_ aside: Bool) {
        guard isOpen, let window else { return }
        guard aside else { return place(at: carrier.frame) }
        clicks.stop()
        carrier.removeChildWindow(window)
        window.orderOut(nil)
        carrier.orderOut(nil)
    }

    private func resized() {
        guard let window, isOpen else { return }
        carrier.setFrame(window.frame, display: false)
        tell(.menuSized(width: window.frame.width, height: window.frame.height))
    }

    func closeWindow() { close(returns: false) }

    /// `returns`: the app that was in front is again. Not where the person
    /// went to another one by themselves.
    private func close(returns: Bool) {
        guard isOpen else { return }
        isOpen = false
        clicks.stop()
        lowerPreviews()
        if let escape { NSEvent.removeMonitor(escape) }
        escape = nil
        item?.button?.highlight(false)
        // Before the window goes: with it gone first, the app's main window
        // was in front for a moment.
        if returns { front.giveBack() } else { front.forget() }
        if let window {
            carrier.removeChildWindow(window)
            window.orderOut(nil)
        }
        carrier.orderOut(nil)
        tell(.menuClosed)
    }

    private func wentAway() {
        close(returns: true)
        window = nil
    }

    /// The window itself, its menus and sheets, and the icon.
    private func isOurs(_ other: NSWindow?) -> Bool {
        guard let other, let window else { return true }
        if other === item?.button?.window { return true }
        var next: NSWindow? = other
        while let here = next {
            if here === window || here === carrier { return true }
            next = here.parent ?? here.sheetParent
        }
        // A menu or a popover stands over its window and names no parent.
        return other.level.rawValue >= NSWindow.Level.popUpMenu.rawValue
    }
}
