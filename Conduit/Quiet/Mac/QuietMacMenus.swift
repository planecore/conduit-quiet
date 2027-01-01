#if targetEnvironment(macCatalyst)
import UIKit

extension ConduitAppDelegate {
    /// The system offers Duplicate, Move, Rename and Export in every File
    /// menu. The chats aren't files. Its Find takes ⌘F, which searches the
    /// chats here (`QuietMacCommands`).
    override func buildMenu(with builder: any UIMenuBuilder) {
        super.buildMenu(with: builder)
        guard builder.system == .main else { return }
        builder.remove(menu: .document)
        builder.remove(menu: .format)
        builder.remove(menu: .find)
        // Help had one item, which said there is no help: the menu keeps
        // the system's search of the menus alone.
        builder.remove(menu: .help)
    }
}

/// What AppKit adds by itself to a Mac app's menus.
enum QuietMacAppKit {
    /// Takes Edit > AutoFill (Contact, Passwords, Credit Card) out: nothing
    /// here takes them. AppKit appends it after the app's own menus are
    /// built and reads this setting once. It is registered for this run
    /// alone, as the app starts: nothing is written to the app's defaults.
    /// A field that wants a password is still offered one in place.
    static func turnAutoFillMenuOff() {
        UserDefaults.standard.register(defaults: ["NSAutoFillSystemInsertMenuEnabled": false])
    }
}

/// Quit ends the app. The system keeps a Catalyst app that takes pushes in
/// the background alive after Quit, as a process with no windows, no Dock
/// icon and no menus (322 MB of it, and the next "launch" was no launch).
/// A push still reaches the Mac without it: the system starts the app for one.
@MainActor
final class QuietMacQuit {
    static let shared = QuietMacQuit()

    /// A window of this process has been in front: a start in the
    /// background, for a push, never has one and is left to finish.
    private var hasBeenInFront = false
    private var watches: [NSObjectProtocol] = []
    /// Long enough for what was being saved as the windows closed.
    static let grace: Duration = .seconds(1.5)
    /// And for a message still going out. The windows are gone by then, so
    /// nobody waits on it.
    static let sendLimit: Duration = .seconds(30)

    func watch() {
        guard watches.isEmpty else { return }
        let center = NotificationCenter.default
        watches.append(center.addObserver(forName: UIScene.didActivateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.hasBeenInFront = true }
        })
        QuietMacPanels.shared.startWithFirstWindow()
        for name in [UIApplication.didEnterBackgroundNotification, UIScene.didDisconnectNotification] {
            watches.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.leaveIfQuit() }
            })
        }
    }

    private func leaveIfQuit() {
        guard hasBeenInFront else { return }
        // The icon and the hot key go at once, not with the process.
        if isQuit { QuietMacPanels.shared.stop() }
        Task {
            try? await Task.sleep(for: Self.grace)
            if isQuit {
                let endBackground = BackgroundTaskHold.begin("conduit.quiet.quit")
                // Opened again meanwhile: this run goes on.
                await QuietSendsUnderWay.wait(limit: Self.sendLimit) { QuietSendsUnderWay.any && self.isQuit }
                endBackground()
            }
            guard isQuit else { return }
            exit(0)
        }
    }

    private var isQuit: Bool {
        Self.wasQuit(policy: Self.activationPolicy, scenes: UIApplication.shared.connectedScenes.count)
    }

    /// Quit leaves no scene and takes the app out of the Dock; closing the
    /// last window leaves it there, with its menus.
    nonisolated static func wasQuit(policy: Int?, scenes: Int) -> Bool {
        scenes == 0 && policy == prohibited
    }

    /// `NSApplication.ActivationPolicy.prohibited`.
    nonisolated static let prohibited = 2

    private static var activationPolicy: Int? {
        guard let kind = NSClassFromString("NSApplication") as? NSObject.Type,
              let app = kind.value(forKey: "sharedApplication") as? NSObject else { return nil }
        return app.value(forKey: "activationPolicy") as? Int
    }
}
#endif
