import SwiftUI

/// The agent's browser over everything: watch it, take over for a sign-in or
/// a CAPTCHA, and hand it back. The page itself takes the screen's shape, so
/// it fills it; where the host can't do that, all of it shows. The buttons
/// float over it and go by themselves until the next tap.
struct QuietBrowserPage: View {
    let agentName: String
    @StateObject private var viewer: QuietBrowserViewer
    @State private var showsSignIn = false
    @State private var showsNote = false
    @State private var isTyping = false
    /// Opened with its button: the page's word doesn't close it.
    @State private var typesByHand = false
    @State private var typing: Task<Void, Never>?
    /// How far down the page the field being typed in is.
    @State private var typingAt: CGFloat = 0.5
    @State private var asksToInstall = false
    @State private var isInstalling = false
    @State private var installError: String?
    /// The room without the keyboard, which may cover the page and not reshape it.
    @State private var full = CGSize.zero
    /// A Duo has a strip at its side for the clock and the way out, which
    /// stay. Elsewhere the page has all of the room and they float.
    @State private var hasStrip = false
    @State private var isOpenDuo = false
    @State private var showsControls = true
    /// Not at once: the tap that brings them may go on where one appears.
    @State private var takesPresses = true
    /// Counts what keeps the buttons a little longer.
    @State private var stirred = 0

    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismissPage
    @Environment(\.dismissWindow) private var dismissWindow
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityVoiceOverEnabled) private var hasVoiceOver
    @Environment(\.accessibilitySwitchControlEnabled) private var hasSwitchControl

    init(base: URL, agentName: String, sizer: QuietBrowserSizer) {
        self.agentName = agentName
        _viewer = StateObject(wrappedValue: QuietBrowserViewer(base: base, sizer: sizer))
    }

    var body: some View {
        NavigationStack {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background {
                    Color.clear
                        .onGeometryChange(for: CGSize.self) { $0.size } action: { full = $0 }
                        // With the keyboard, the home bar's room is under it too.
                        .ignoresSafeArea(ignoredEdges.contains(.bottom) ? .all : .keyboard, edges: .bottom)
                }
                .ignoresSafeArea(.container, edges: ignoredEdges)
                .background {
                    Color.clear.onGeometryChange(for: Bool.self) { proxy in
                        V2StatusStrip(insets: proxy.safeAreaInsets, isPhone: UIDevice.current.userInterfaceIdiom == .phone) != nil
                    } action: { hasStrip = $0 }
                    .onGeometryChange(for: Bool.self) { proxy in
                        proxy.size.width >= QuietLayout.openMinimumWidth
                    } action: { isOpenDuo = $0 }
                }
                .background(QuietTheme.background.ignoresSafeArea())
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    if QuietMac.isMac {
                        windowControls
                    } else {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Close", systemImage: "xmark") { dismiss() }
                        }
                    }
                }
                .toolbarBackgroundVisibility(.hidden, for: .navigationBar)
                // The page has the bar's room, and its own way out.
                .toolbarVisibility(showsPage && !hasStrip && !QuietMac.isMac ? .hidden : .automatic, for: .navigationBar)
        }
        .tint(QuietTheme.textPrimary)
        .persistentSystemOverlays(showsPage ? .hidden : .automatic)
        .turnsWithPhone()
        .onAppear {
            // The chat under it isn't being read meanwhile. Beside a window it is.
            if !QuietMac.isMac { appState.botScreenSheetsOpen += 1 }
            viewer.open()
        }
        .onDisappear {
            viewer.close()
            guard !QuietMac.isMac else { return }
            appState.botScreenSheetsOpen = max(0, appState.botScreenSheetsOpen - 1)
            if appState.botScreenSheetsOpen == 0 { appState.clearShownChatNotifications() }
        }
        // Once a turn, a fold or a new window has settled, one request.
        .task(id: fitting) { if fitting.isLive { await viewer.fit(fitting.room) } }
        .onChange(of: fitting.room) { viewer.roomChanges() }
        .onChange(of: viewer.fieldIsSelected) { _, isSelected in
            if isSelected { type(true) } else if !typesByHand { type(false) }
        }
        .task(id: viewer.hasControl) {
            if !viewer.hasControl { type(false) }
            withAnimation { showsNote = viewer.hasControl }
            guard viewer.hasControl, (try? await Task.sleep(for: .seconds(5))) != nil else { return }
            withAnimation { showsNote = false }
        }
        .onChange(of: viewer.taps) { stir() }
        .onChange(of: viewer.hasControl) { stir() }
        .task(id: Hiding(stirred: stirred, isAllowed: mayHide)) {
            guard mayHide, (try? await Task.sleep(for: .seconds(4))) != nil else { return }
            withAnimation(.easeOut(duration: 0.25)) { showsControls = false }
        }
        .task(id: isOver) {
            // A moment, for a turn that goes right on.
            guard isOver, (try? await Task.sleep(for: .seconds(1.5))) != nil else { return }
            dismiss()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { Task { await viewer.takeControl(false) } }
        }
        .alert("Fit pages to your screen?", isPresented: $asksToInstall) {
            Button("Cancel", role: .cancel) {}
            Button("Install") { install() }
        } message: {
            Text(QuietMac.isMac ? "This installs a small Hermes plugin on your host. It gives your bot's browser pages the size of this window."
                : "This installs a small Hermes plugin on your host. It gives your bot's browser pages the size of your screen, and opens the keyboard when you tap a text field.")
        }
        .alert("Couldn't install it", isPresented: Binding(get: { installError != nil }, set: { if !$0 { installError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(verbatim: installError ?? "")
        }
        .alert("Restart Hermes to finish", isPresented: $viewer.needsRestart) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("The plugin is installed. Pages will fit your screen once Hermes has restarted.")
        }
        .sheet(isPresented: $showsSignIn) {
            QuietSiteSignIn(base: viewer.base, title: "Sign in to your browser") { _ in
                showsSignIn = false
                viewer.open()
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch viewer.phase {
        case .signedOut:
            ContentUnavailableView {
                Label("Sign in to watch", systemImage: "globe")
            } actions: {
                Button("Sign in") { showsSignIn = true }
            }
        case .unreachable:
            ContentUnavailableView {
                Label("Couldn't reach the browser", systemImage: "wifi.exclamationmark")
            } description: {
                Text("Check its address in Settings.")
            } actions: {
                Button("Try again") { viewer.open() }
            }
        case .closed:
            ContentUnavailableView {
                Label("The browser is closed", systemImage: "globe")
            } description: {
                Text("It opens when your bot needs it.")
            } actions: {
                Button("Try again") { viewer.open() }
            }
        case .locked:
            QuietBrowserPassword(isRefused: viewer.refusedPassword, unlock: viewer.unlock)
        case .connecting, .live:
            VStack(spacing: 8) {
                screen
                    // In control the page has the taps, and tells of them.
                    .background { tapCatcher }
                    .overlay { if !viewer.hasControl { tapCatcher } }
                    .overlay(alignment: .topLeading) {
                        if !hasStrip, !QuietMac.isMac { small("xmark", "Close") { dismiss() }.modifier(floats).padding(16) }
                    }
                    .overlay(alignment: .bottom) {
                        VStack(spacing: 12) {
                            if showsNote { note }
                            if !isTyping, !QuietMac.isMac { controls.modifier(floats) }
                        }
                        .padding(12)
                    }
                // Over the keyboard they have a row of their own.
                if isTyping { controls.padding(.bottom, 4) }
            }
            .padding(margins)
        }
    }

    /// The agent is through with its page. Not under the person's hands: then
    /// once they hand it back, or the page is gone.
    private var isOver: Bool {
        !appState.chatOnScreenIsBusy && (!viewer.hasControl || viewer.phase == .closed)
    }

    private var showsPage: Bool { viewer.phase == .live || viewer.phase == .connecting }

    // MARK: Buttons that come and go

    private struct Hiding: Equatable {
        let stirred: Int
        let isAllowed: Bool
    }

    private var mayHide: Bool {
        viewer.phase == .live && !hasVoiceOver && !hasSwitchControl && !asksToInstall && !isInstalling
    }

    private var floats: QuietFloats { QuietFloats(isShown: showsControls || !mayHide, takesPresses: takesPresses) }

    private var tapCatcher: some View {
        Color.clear
            .contentShape(Rectangle())
            .onTapGesture {
                if showsControls, mayHide, !viewer.hasControl {
                    withAnimation(.easeOut(duration: 0.25)) { showsControls = false }
                } else {
                    stir()
                }
            }
            .accessibilityHidden(true)
    }

    /// Brings the buttons, or keeps them.
    private func stir() {
        stirred += 1
        guard !showsControls else { return }
        takesPresses = false
        withAnimation(.easeOut(duration: 0.2)) { showsControls = true }
        Task {
            try? await Task.sleep(for: .milliseconds(350))
            takesPresses = true
        }
    }

    private var screen: some View {
        GeometryReader { proxy in
            // As large as without the keyboard, which covers a part of it.
            let room = fitting.room.height > 0 ? fitting.room : proxy.size
            let window = QuietBrowserFit.whole(viewer.window.shape, in: room)
            // Changing shape, it has the new one from the start.
            let page = viewer.isSettling ? room : window
            let height = min(page.height, proxy.size.height)
            let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            QuietBrowserWindowView(viewer: viewer, window: viewer.window, width: window.width)
                .allowsHitTesting(viewer.hasControl && !viewer.isSettling)
                .opacity(viewer.phase == .connecting || viewer.isSettling ? 0 : 1)
                .offset(y: min(0, max(height - page.height, height / 2 - page.height * typingAt)))
                .frame(width: page.width, height: height, alignment: .top)
                .background { if viewer.isSettling || viewer.phase == .connecting { cover } }
                .background(QuietTheme.agentBubble)
                .clipShape(shape)
                .contentShape(shape)
                .animation(.easeOut(duration: 0.25), value: viewer.isSettling)
                .overlay {
                    shape.strokeBorder(viewer.hasControl ? QuietTheme.accent : QuietTheme.separator,
                                       lineWidth: viewer.hasControl ? 3 : 1)
                        .allowsHitTesting(false)
                }
                .overlay { if viewer.phase == .connecting || viewer.isSettling && viewer.cover == nil { ProgressView() } }
                .accessibilityLabel(Text("What the browser shows"))
                .frame(width: proxy.size.width, height: proxy.size.height)
                .background { QuietBrowserKeys(isTyping: isTyping, press: viewer.press).frame(width: 1, height: 1) }
        }
        .environment(\.layoutDirection, .leftToRight)
    }

    /// The last picture, out of focus, in whatever shape is coming.
    @ViewBuilder
    private var cover: some View {
        if let picture = viewer.cover {
            Color.clear
                .overlay { Image(uiImage: picture).resizable().scaledToFill() }
                .clipped()
                .blur(radius: 14)
                .accessibilityHidden(true)
        }
    }

    private func type(_ on: Bool, byHand: Bool = false) {
        // A Mac's keys go to the page itself.
        guard !QuietMac.isMac else { return }
        // The latest ask is the one that stands: putting the keyboard away
        // while an ask to bring it up still waited on the page brought it back.
        typing?.cancel()
        typing = Task {
            if on, !isTyping { typingAt = await viewer.lastTouch() ?? 0.5 }
            guard !Task.isCancelled else { return }
            typesByHand = on && byHand
            withAnimation(.snappy) { isTyping = on }
        }
    }

    /// Over the page, so taking over doesn't change its room. It goes by itself.
    private var note: some View {
        // Hermes has no hold on this browser to take from it.
        Text("You're in control. \(agentName) isn't paused, so ask it to wait if it's working.")
            .font(.footnote)
            .foregroundStyle(QuietTheme.textPrimary)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(QuietTheme.background, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .allowsHitTesting(false)
            .transition(.opacity)
    }

    /// The page's room at a time when it may be asked for another shape.
    private struct Fitting: Equatable {
        let room: CGSize
        let window: QuietBrowserWindow
        let isLive: Bool
        let lacksPlugin: Bool
    }

    private var fitting: Fitting {
        Fitting(
            room: CGSize(width: full.width - margins.leading - margins.trailing,
                         height: full.height - margins.top - margins.bottom),
            window: viewer.window, isLive: viewer.phase == .live,
            lacksPlugin: viewer.lacksPlugin
        )
    }

    /// An open Duo is round at all of its corners, so the page stands off a
    /// little and rounds with them, just over the home bar. Closed, its corners
    /// by the hinge are sharp.
    private var margins: EdgeInsets {
        guard !QuietMac.isMac else { return EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8) }
        guard hasStrip else { return EdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4) }
        return isOpenDuo ? EdgeInsets(top: 10, leading: 10, bottom: 16, trailing: 10)
            : EdgeInsets(top: 8, leading: 8, bottom: 4, trailing: 8)
    }

    private var ignoredEdges: Edge.Set {
        guard showsPage, hasStrip else { return [] }
        return isOpenDuo ? .vertical : .top
    }

    private var cornerRadius: CGFloat { QuietMac.isMac ? 10 : hasStrip && isOpenDuo ? 40 : 24 }

    /// A Mac's window has them in its toolbar, where they stay. Each is there
    /// or not: that toolbar doesn't follow a button being disabled.
    @ToolbarContentBuilder
    private var windowControls: some ToolbarContent {
        if viewer.phase == .live, viewer.hasControl {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Paste", systemImage: "doc.on.clipboard") {
                    viewer.press(QuietBrowserKeys.keys(UIPasteboard.general.string ?? ""))
                }
                .help("Types what you copied into the page")
                .tint(nil)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("Hand back") { Task { await viewer.takeControl(false) } }.tint(QuietTheme.accent)
            }
        } else if viewer.phase == .live {
            if viewer.lacksPlugin, !isInstalling {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Fit to window", systemImage: "arrow.up.left.and.arrow.down.right") { asksToInstall = true }
                        .help("Fit pages to this window")
                        .tint(nil)
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("Take over") { Task { await viewer.takeControl(true) } }.tint(nil)
            }
        }
    }

    private func dismiss() {
        #if targetEnvironment(macCatalyst)
        dismissWindow(id: QuietMacWindow.sceneID, value: QuietMacWindow.browser)
        #else
        dismissPage()
        #endif
    }

    private var controls: some View {
        HStack(spacing: 8) {
            if viewer.hasControl {
                small(isTyping ? "keyboard.chevron.compact.down" : "keyboard", isTyping ? "Hide keyboard" : "Keyboard") {
                    type(!isTyping, byHand: true)
                }
                if isTyping {
                    small("arrow.right.to.line", "Tab") { viewer.press(["Tab"]) }
                    PasteButton(payloadType: String.self) { viewer.press(QuietBrowserKeys.keys($0.first ?? "")) }
                        .labelStyle(.iconOnly)
                        .buttonBorderShape(.circle)
                        .controlSize(.large)
                        .tint(QuietTheme.accent)
                }
            } else if viewer.lacksPlugin || isInstalling {
                small("arrow.up.left.and.arrow.down.right", "Fit to screen") { asksToInstall = true }
                    .opacity(isInstalling ? 0 : 1)
                    .overlay { if isInstalling { ProgressView() } }
                    .disabled(isInstalling)
            }
            control
        }
        .frame(maxWidth: 480)
        .animation(.snappy, value: viewer.hasControl)
    }

    private func small(_ symbol: String, _ label: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.body.weight(.medium))
                .foregroundStyle(QuietTheme.textPrimary)
                .frame(width: 48, height: 48)
                .background(QuietTheme.agentBubble, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(label))
    }

    private func install() {
        isInstalling = true
        Task {
            do { try await viewer.installPlugin() } catch { installError = error.localizedDescription }
            isInstalling = false
        }
    }

    private var control: some View {
        Button {
            Haptics.light()
            Task { await viewer.takeControl(!viewer.hasControl) }
        } label: {
            Text(viewer.hasControl ? "Hand back" : "Take over")
                .font(.body.weight(.semibold))
                .foregroundStyle(viewer.hasControl ? QuietTheme.textPrimary : QuietTheme.background)
                .padding(.horizontal, 28)
                .frame(maxWidth: isTyping ? .infinity : nil, minHeight: 48)
                .background(viewer.hasControl ? QuietTheme.agentBubble : QuietTheme.textPrimary, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(viewer.phase != .live)
        .opacity(viewer.phase == .live ? 1 : 0.4)
    }
}

/// A button over the page, while it is wanted.
private struct QuietFloats: ViewModifier {
    let isShown: Bool
    let takesPresses: Bool

    func body(content: Content) -> some View {
        content
            .shadow(color: .black.opacity(0.2), radius: 10, y: 3)
            .opacity(isShown ? 1 : 0)
            .allowsHitTesting(isShown && takesPresses)
            .accessibilityHidden(!isShown)
    }
}

/// The viewer's password, asked once and kept in iCloud Keychain.
private struct QuietBrowserPassword: View {
    let isRefused: Bool
    let unlock: (String) -> Void

    @State private var password = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                Image(systemName: "lock")
                    .font(.largeTitle)
                    .foregroundStyle(QuietTheme.textSecondary)
                    .accessibilityHidden(true)
                Text("The browser has a password")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(QuietTheme.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Text(isRefused ? "That password didn't work. Try again."
                     : "It's the one you set for the viewer on your host. It stays on this device.")
                    .font(.subheadline)
                    .foregroundStyle(isRefused ? QuietTheme.negative : QuietTheme.textSecondary)
                    .padding(.bottom, 8)
                SecureField("Password", text: $password)
                    .textContentType(.password)
                    .submitLabel(.go)
                    .focused($isFocused)
                    .onSubmit(send)
                    .padding(.horizontal, 20)
                    .frame(minHeight: 48)
                    .background(QuietTheme.agentBubble, in: Capsule())
                Button(action: send) {
                    Text("Open browser")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(QuietTheme.background)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(QuietTheme.textPrimary, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(password.isEmpty)
                .opacity(password.isEmpty ? 0.4 : 1)
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: 320)
            .padding(24)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .defaultScrollAnchor(.center, for: .alignment)
        .onAppear { isFocused = true }
    }

    private func send() {
        guard !password.isEmpty else { return }
        unlock(password)
    }
}
