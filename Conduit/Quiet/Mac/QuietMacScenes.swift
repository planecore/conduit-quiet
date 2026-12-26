#if targetEnvironment(macCatalyst)
import SwiftUI

enum QuietMacWindow: String, Codable, Hashable {
    case settings, browser

    static let sceneID = "quiet-window"
    static let mainMinimum = CGSize(width: 760, height: 480)
    static let mainSize: CGSize = {
        #if DEBUG
        // Opens as small as it goes, for a look at that.
        if ProcessInfo.processInfo.arguments.contains("-QUIET_UI_TEST_NARROW") { return mainMinimum }
        #endif
        return CGSize(width: 1080, height: 740)
    }()

    /// Opens the window, or brings it forward.
    @MainActor
    func open(with openWindow: OpenWindowAction) {
        openWindow(id: Self.sceneID, value: self)
    }

    var minimum: CGSize {
        switch self {
        case .settings: CGSize(width: 720, height: 480)
        case .browser: CGSize(width: 640, height: 480)
        }
    }
}

/// The windows beside the main one. `dress` gives each what the main
/// window's root gives its views: the app's state, language, look and accent.
struct QuietMacScenes: Scene {
    let dress: (AnyView) -> AnyView

    var body: some Scene {
        // One window for each value, so asking again finds the open one.
        WindowGroup(id: QuietMacWindow.sceneID, for: QuietMacWindow.self) { $window in
            if let window { dress(AnyView(QuietMacWindowContent(window: window))) }
        }
        .commandsRemoved()
        .defaultSize(width: 820, height: 600)
    }
}

private struct QuietMacWindowContent: View {
    let window: QuietMacWindow

    var body: some View {
        Group {
            switch window {
            case .settings: QuietMacSettings()
            case .browser: QuietMacBrowser()
            }
        }
        .background { QuietMacWindowSize(minimum: window.minimum) }
    }
}

/// Whether that window is there: the chat's card steps aside for it, as one
/// view watches the stream at a time.
@MainActor
final class QuietMacBrowserWindow: ObservableObject {
    static let shared = QuietMacBrowserWindow()
    @Published var isOpen = false
}

/// The agent's browser in a window: it can stay beside the chat.
private struct QuietMacBrowser: View {
    @EnvironmentObject private var appState: AppState

    var body: some View {
        if let base = QuietBrowserAddress.base() {
            QuietBrowserPage(base: base, agentName: appState.quietAgentName,
                             sizer: QuietSampleSizer.sizer(base) ?? appState.quietBrowserSizer)
                .navigationTitle("\(appState.quietAgentName)'s browser")
                .onAppear { QuietMacBrowserWindow.shared.isOpen = true }
                .onDisappear { QuietMacBrowserWindow.shared.isOpen = false }
        } else {
            ContentUnavailableView("No browser", systemImage: "globe")
        }
    }
}

/// A source list's icon: the accent, and white on a selection's fill.
struct QuietMacIcon: View {
    let symbol: String
    @Environment(\.backgroundProminence) private var prominence

    var body: some View {
        Image(systemName: symbol)
            .foregroundStyle(prominence == .increased ? AnyShapeStyle(.white) : AnyShapeStyle(QuietTheme.accent))
    }
}

/// A menu in a page keeps the look its page gave it: the Mac idiom would
/// draw each one as a gray pop-up button.
struct QuietMacMenuStyle: MenuStyle {
    func makeBody(configuration: Configuration) -> some View {
        Menu(configuration)
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
    }
}

extension View {
    /// What every Mac window's content shares.
    func quietMacControls() -> some View {
        menuStyle(QuietMacMenuStyle())
            .toggleStyle(.switch)
            .environment(\.defaultMinListRowHeight, 36)
    }

    /// A source list's rows, at the height Finder's and Mail's have.
    func quietMacSourceList() -> some View {
        listStyle(.sidebar).environment(\.defaultMinListRowHeight, 30)
    }
}

/// The window's smallest size, which SwiftUI has no words for here.
struct QuietMacWindowSize: UIViewRepresentable {
    let minimum: CGSize
    var isMain = false

    final class Reader: UIView {
        var minimum = CGSize.zero
        var isMain = false

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard let scene = window?.windowScene else { return }
            scene.sizeRestrictions?.minimumSize = minimum
            if isMain { QuietMacMain.shared.scene = scene }
        }
    }

    func makeUIView(context: Context) -> Reader {
        let view = Reader()
        view.minimum = minimum
        view.isMain = isMain
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: Reader, context: Context) {}
}
#endif
