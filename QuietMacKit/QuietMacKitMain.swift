import AppKit

/// The bundle's own entrance, named in its Info.plist. It lives as long as
/// the app does.
@MainActor
@objc(QuietMacKitMain)
final class QuietMacKitMain: NSObject, QuietMacKitPlugin {
    private weak var host: (any QuietMacKitHost)?
    private lazy var hotKeys = HotKeys { [weak self] in self?.quick.toggle() }
    private lazy var quick = QuickPanel { [weak self] in self?.tell($0) }
    private lazy var menu = MenuBar { [weak self] in self?.tell($0) }
    private lazy var picture = ScreenPicture()
    private let front = Front()

    override required init() { super.init() }

    func start(_ host: any QuietMacKitHost) {
        self.host = host
        quick.prepare()
        // With the menu bar's window made and hidden, UIKit takes it for the
        // app's window, and a click in the Dock brought none.
        NSAppleEventManager.shared().setEventHandler(self, andSelector: #selector(reopened(_:reply:)),
                                                     forEventClass: AEEventClass(kCoreEventClass), andEventID: AEEventID(kAEReopenApplication))
    }

    @objc private func reopened(_ event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
        guard !Front.opensItself, !menu.hasOtherWindow else { return }
        menu.closeWindow()
        tell(.reopened)
    }

    private func tell(_ event: QuietKitEvent) { host?.hear(QuietKitWire.encode(event)) }

    private var sentAgain: TimeInterval = 0

    private func sendKeyAgain() -> Bool {
        // Once each: one that finds nobody again must not go round for ever.
        guard let key = NSApp.currentEvent, key.type == .keyDown, key.timestamp != sentAgain else { return false }
        sentAgain = key.timestamp
        NSApp.postEvent(key, atStart: true)
        return true
    }

    func take(_ order: Data) -> Data? {
        guard let order = QuietKitWire.decode(QuietKitOrder.self, from: order) else { return nil }
        switch order {
        case .hotKey(let key): return QuietKitWire.encode(hotKeys.set(key))
        case .record: hotKeys.record { [weak self] in self?.tell(.recorded($0)) }
        case .stopRecording: hotKeys.stopRecording()
        case .keyName(let key): return KeyNames.name(key).map { QuietKitWire.encode($0) }
        case .status(let status): menu.show(status)
        case .quick(let state): quick.show(state)
        case .showQuick: quick.open()
        case .closeQuick: quick.close()
        case .faces(let pictures):
            let faces = pictures.compactMapValues(NSImage.init(data:))
            quick.faces = faces
            menu.faces = faces
        case .adoptMenuWindow(let title): return menu.adopt(title: title) ? Data() : nil
        case .showMenuWindow: menu.open()
        case .closeMenuWindow: menu.closeWindow()
        case .takeScreenshot:
            menu.stepsAside(true)
            picture.take { [weak self] outcome in
                self?.menu.stepsAside(false)
                switch outcome {
                case .taken(let file): self?.tell(.screenshot(file))
                case .failed: self?.tell(.screenshot(nil))
                case .canceled: break
                }
            }
        case .keyAgain: return sendKeyAgain() ? Data() : nil
        case .activate: front.take(while: { true })
        case .quit: NSApp.terminate(nil)
        }
        return nil
    }
}
