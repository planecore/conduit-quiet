#if targetEnvironment(macCatalyst)
import SwiftUI
import UIKit

/// What the menu bar does in the window in front.
struct QuietMacActions {
    var place: QuietDestination
    var agents: [QuietSidebarContent.Agent]
    var showsAgent: Bool
    var canGoBack: Bool
    var open: (QuietDestination) -> Void
    var compose: (String?) -> Void
    var switchAgent: (String) -> Void
    /// Nil while Hermes can't take one.
    var newAgent: (() -> Void)?
    var toggleAgent: () -> Void
    var search: () -> Void
    var goBack: () -> Void
}

extension FocusedValues {
    @Entry var quietMac: QuietMacActions?
}

/// The main window, for a menu used while another is in front or it is closed.
@MainActor
final class QuietMacMain: ObservableObject {
    static let shared = QuietMacMain()

    /// What it is to do once it's there.
    @Published var pending: ((QuietMacActions) -> Void)?
    weak var scene: UIWindowScene?

    /// The main window is there to act in.
    var isOpen: Bool {
        guard let scene, UIApplication.shared.connectedScenes.contains(scene) else { return false }
        return scene.activationState != .background && scene.activationState != .unattached
            && scene.windows.contains { !$0.isHidden }
    }

    func bring(_ openWindow: OpenWindowAction, then act: @escaping (QuietMacActions) -> Void) {
        pending = act
        if let scene, UIApplication.shared.connectedScenes.contains(scene) {
            UIApplication.shared.requestSceneSessionActivation(scene.session, userActivity: nil, options: nil)
        } else {
            openWindow(id: "conduit-primary")
        }
    }
}

/// The Mac's menu bar. What goes somewhere brings the main window; what
/// changes it is dimmed without it in front, as in any Mac app.
struct QuietMacCommands: Commands {
    @FocusedValue(\.quietMac) private var actions
    @Environment(\.openWindow) private var openWindow

    init() {
        // Before AppKit adds its own items to the menus.
        QuietMacAppKit.turnAutoFillMenuOff()
        MainActor.assumeIsolated { QuietMacQuit.shared.watch() }
    }

    var body: some Commands {
        // For the menu bar's icon, with no window there to open one.
        let _ = { QuietMacPanels.shared.openWindow = openWindow }()
        CommandGroup(replacing: .appSettings) {
            Button("Settings…") { QuietMacWindow.settings.open(with: openWindow) }
                .keyboardShortcut(",")
        }
        CommandGroup(replacing: .newItem) {
            Button("New Chat") { act { $0.compose(nil) } }
                .keyboardShortcut("n")
            if let agents = actions?.agents, !agents.isEmpty {
                Menu("New Chat With") {
                    QuietMacNewChatItems(agents: agents, inMenuBar: true) { actions?.compose($0) }
                }
            }
        }
        CommandGroup(after: .pasteboard) {
            Button("Search Chats") { act { $0.search() } }
                .keyboardShortcut("f")
        }
        SidebarCommands()
        CommandGroup(after: .sidebar) {
            Button("Make Text Bigger") { KeyboardCommands.stepChatTextSize(by: 1) }.keyboardShortcut("+")
            Button("Make Text Normal Size") { KeyboardCommands.stepChatTextSize(by: 0) }.keyboardShortcut("0")
            Button("Make Text Smaller") { KeyboardCommands.stepChatTextSize(by: -1) }.keyboardShortcut("-")
            Divider()
        }
        CommandMenu("Go") {
            Button("Back") { actions?.goBack() }
                .keyboardShortcut("[")
                .disabled(actions?.canGoBack != true)
            Divider()
            ForEach(Array(Self.places.enumerated()), id: \.offset) { index, item in
                Button(item.title) { act { $0.open(item.place) } }
                    .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")))
            }
        }
        CommandMenu("Bot") {
            if let agents = actions?.agents, !agents.isEmpty {
                QuietMacAgentPicker(agents: agents) { actions?.switchAgent($0) }
                Divider()
            }
            Button("New Bot…") { actions?.newAgent?() }.disabled(actions?.newAgent == nil)
            Button(actions?.showsAgent == true ? "Hide Bot" : "Show Bot") { actions?.toggleAgent() }
                .keyboardShortcut("i", modifiers: [.command, .option])
                .disabled(actions == nil)
        }
        // The menus show every shortcut there is.
        CommandGroup(replacing: .help) {}
    }

    private func act(_ action: @escaping (QuietMacActions) -> Void) {
        // A window that was closed leaves its actions behind for a while:
        // run on those, Go > Feed and ⌘1 did nothing, with no window to show it.
        if let actions, QuietMacMain.shared.isOpen { action(actions) } else { QuietMacMain.shared.bring(openWindow, then: action) }
    }

    private static let places: [(title: LocalizedStringKey, place: QuietDestination)] =
        QuietTab.allCases.map { ($0.title, QuietDestination($0)) } + [("Library", .library), ("Connectors", .connectors)]
}
#endif
