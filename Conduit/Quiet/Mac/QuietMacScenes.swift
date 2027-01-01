#if targetEnvironment(macCatalyst)
import SwiftUI

enum QuietMacWindow: String, Codable, Hashable {
    case settings, browser

    static let sceneID = "quiet-window"
    static let mainMinimum = CGSize(width: 880, height: 520)
    static let mainSize: CGSize = {
        #if DEBUG
        // Opens as small as it goes, for a look at that.
        if ProcessInfo.processInfo.arguments.contains("-QUIET_UI_TEST_NARROW") { return mainMinimum }
        let width = UserDefaults.standard.double(forKey: "QUIET_UI_TEST_WIDTH")
        if width > 0 { return CGSize(width: width, height: 900) }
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
        QuietMenuChatScene(dress: dress)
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

/// An app's own icon in a source list, at the size of the ones beside it.
struct QuietMacSpaceIcon: View {
    let space: QuietSpace

    @ObservedObject private var covers = QuietAppCovers.shared
    @State private var icon: UIImage?

    private var revision: Int { space.url.flatMap { covers.revisions[$0.absoluteString] } ?? 0 }

    var body: some View {
        Group {
            if let emoji = space.emoji {
                Text(verbatim: emoji)
            } else if let icon {
                Image(uiImage: icon).resizable().scaledToFit()
                    .frame(width: 18, height: 18)
                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                    // A white icon had no edge on the light sidebar.
                    .overlay {
                        RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.5)
                    }
            } else {
                QuietMacIcon(symbol: space.symbol)
            }
        }
        .accessibilityHidden(true)
        .task(id: revision) {
            guard space.kind == .app, space.emoji == nil, let url = space.url else { return }
            icon = await covers.loadIcon(url)
        }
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

/// A switch at its row's end, outside a form too.
struct QuietMacSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack {
            configuration.label
            Spacer(minLength: 12)
            Toggle(configuration).toggleStyle(.switch).labelsHidden()
        }
    }
}

/// A toolbar's button as a circle, as tall as the toolbar's own.
@available(iOS 26, *)
struct QuietMacRoundButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(width: 36, height: 36)
            .contentShape(Circle())
            .glassEffect(.regular.interactive(), in: .circle)
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

#if DEBUG
@MainActor
enum QuietMacTestViews {
    static func first<Controller: UIViewController>(_ type: Controller.Type) -> Controller? {
        func find(_ controller: UIViewController) -> Controller? {
            (controller as? Controller) ?? controller.children.lazy.compactMap(find).first
        }
        return windows.lazy.compactMap(\.rootViewController).compactMap(find).first
    }

    /// The chat, scrolled up a page.
    static func scrollChatUp() {
        func find(_ view: UIView) -> TranscriptCollectionView? {
            (view as? TranscriptCollectionView) ?? view.subviews.lazy.compactMap(find).first
        }
        guard let chat = windows.lazy.compactMap(find).first,
              let scroller = (chat.delegate as? TranscriptViewController)?.scroller else { return }
        scroller.userDragBegan()
        chat.contentOffset.y -= 420
        scroller.userDragEnded()
    }

    private static var windows: [UIWindow] {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
    }
}
#endif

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

/// The window's smallest size, which SwiftUI has no words for here, with no
/// largest one. The main window came up with both set to the size it was
/// last left at, by the system's own restoring of it: it could be moved and
/// made full screen, and not made wider, narrower, taller or shorter.
struct QuietMacWindowSize: UIViewRepresentable {
    let minimum: CGSize
    var isMain = false

    final class Reader: UIView {
        var minimum = CGSize.zero
        var isMain = false
        private var rechecks: Task<Void, Never>?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard let scene = window?.windowScene else { return }
            if isMain { QuietMacMain.shared.scene = scene }
            apply()
            // Whatever pins the size does so after the window is up.
            rechecks?.cancel()
            rechecks = Task { [weak self] in
                for pause in [0.3, 1, 3] {
                    guard (try? await Task.sleep(for: .seconds(pause))) != nil else { return }
                    self?.apply()
                }
            }
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            apply()
        }

        private func apply() {
            guard let limits = window?.windowScene?.sizeRestrictions else { return }
            if limits.minimumSize != minimum { limits.minimumSize = minimum }
            if limits.maximumSize != QuietMacWindowSize.unlimited { limits.maximumSize = QuietMacWindowSize.unlimited }
        }
    }

    static let unlimited = CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)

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
