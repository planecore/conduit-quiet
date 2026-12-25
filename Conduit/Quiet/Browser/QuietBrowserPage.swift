import SwiftUI

/// The agent's browser over everything: watch it, take over for a sign-in or
/// a CAPTCHA, and hand it back. The page takes nearly all the room: where it
/// is wider than the screen it fills the height and moves sideways.
struct QuietBrowserPage: View {
    let agentName: String
    @StateObject private var viewer: QuietBrowserViewer
    @State private var showsSignIn = false
    /// Filling the screen or the whole page; nil until chosen, by the shape.
    @State private var fills: Bool?
    /// Which part of a wider page shows, from its left edge to its right.
    @State private var position: CGFloat = 0.5
    @State private var dragStart: CGFloat?

    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase

    init(base: URL, agentName: String) {
        self.agentName = agentName
        _viewer = StateObject(wrappedValue: QuietBrowserViewer(base: base))
    }

    var body: some View {
        NavigationStack {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(QuietTheme.background.ignoresSafeArea())
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Close", systemImage: "xmark") { dismiss() }
                    }
                }
        }
        .tint(QuietTheme.textPrimary)
        .turnsWithPhone()
        .onAppear {
            // The chat under it isn't being read meanwhile.
            appState.botScreenSheetsOpen += 1
            viewer.open()
        }
        .onDisappear {
            viewer.close()
            appState.botScreenSheetsOpen = max(0, appState.botScreenSheetsOpen - 1)
            if appState.botScreenSheetsOpen == 0 { appState.clearShownChatNotifications() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { Task { await viewer.takeControl(false) } }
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
                Text("It opens when your agent needs it.")
            } actions: {
                Button("Try again") { viewer.open() }
            }
        case .connecting, .live, .locked:
            GeometryReader { proxy in
                let fills = fills ?? (proxy.size.height > proxy.size.width)
                VStack(spacing: 10) {
                    screen(fills: fills)
                    controls(fills: fills)
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 8)
            }
        }
    }

    private func screen(fills: Bool) -> some View {
        GeometryReader { proxy in
            let room = proxy.size
            let page = pageSize(in: room, fills: fills)
            let hidden = max(0, page.width - room.width)
            let isInput = viewer.hasControl || viewer.phase == .locked
            let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
            VStack(spacing: 4) {
                QuietBrowserScreen(viewer: viewer)
                    .frame(width: page.width, height: page.height)
                    .allowsHitTesting(isInput)
                    .offset(x: hidden / 2 - hidden * position)
                    .opacity(viewer.phase == .connecting ? 0 : 1)
                    .frame(width: min(page.width, room.width), height: page.height)
                    .background(QuietTheme.agentBubble)
                    .clipShape(shape)
                    .contentShape(shape)
                    .overlay {
                        shape.strokeBorder(viewer.hasControl ? QuietTheme.accent : QuietTheme.separator,
                                           lineWidth: viewer.hasControl ? 3 : 1)
                            .allowsHitTesting(false)
                    }
                    .overlay { if viewer.phase == .connecting { ProgressView() } }
                    // Watching, a finger moves the page; in control it is the page's.
                    .gesture(watching(hidden: hidden, fills: fills), including: isInput ? .subviews : .all)
                    .accessibilityLabel(Text("What the browser shows"))
                if hidden > 1 { mover(width: room.width, shown: room.width / page.width) }
            }
            .frame(width: room.width, height: room.height)
            .onChange(of: hidden * position, initial: true) { _, left in viewer.keepBar(at: left) }
            .onChange(of: viewer.hasControl) { viewer.keepBar(at: hidden * position) }
        }
        .environment(\.layoutDirection, .leftToRight)
    }

    private func pageSize(in room: CGSize, fills: Bool) -> CGSize {
        if viewer.phase == .locked { return room }
        let whole = min(room.width, room.height * QuietBrowserCard.shape)
        let width = fills ? max(whole, (room.height - Self.moverHeight - 4) * QuietBrowserCard.shape) : whole
        return CGSize(width: width, height: width / QuietBrowserCard.shape)
    }

    private func watching(hidden: CGFloat, fills: Bool) -> some Gesture {
        DragGesture(minimumDistance: 5)
            .onChanged { move(by: -$0.translation.width, of: hidden) }
            .onEnded { _ in dragStart = nil }
            .simultaneously(with: MagnifyGesture().onEnded { show(fills: $0.magnification > 1) })
            .simultaneously(with: TapGesture(count: 2).onEnded { show(fills: !fills) })
    }

    private func move(by distance: CGFloat, of hidden: CGFloat) {
        guard hidden > 1 else { return }
        let start = dragStart ?? position
        dragStart = start
        position = min(1, max(0, start + distance / hidden))
    }

    private func show(fills next: Bool) {
        withAnimation(.snappy) { fills = next }
    }

    private static let moverHeight: CGFloat = 24

    /// Moves a page wider than the screen, in control too.
    private func mover(width: CGFloat, shown: CGFloat) -> some View {
        let thumb = max(44, width * shown)
        let track = width - thumb
        return Capsule()
            .fill(QuietTheme.textSecondary.opacity(0.5))
            .frame(width: thumb, height: 5)
            .offset(x: track * position)
            .frame(width: width, height: Self.moverHeight, alignment: .leading)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 1)
                    .onChanged { move(by: $0.translation.width, of: track) }
                    .onEnded { _ in dragStart = nil }
            )
            .accessibilityElement()
            .accessibilityLabel(Text("Move the page"))
            .accessibilityValue(Text(Double(position), format: .percent.precision(.fractionLength(0))))
            .accessibilityAdjustableAction { direction in
                position = min(1, max(0, position + (direction == .increment ? 0.25 : -0.25)))
            }
    }

    private func controls(fills: Bool) -> some View {
        VStack(spacing: 8) {
            if viewer.hasControl {
                // Hermes has no hold on this browser to take from it.
                Text("You're in control. \(agentName) isn't paused, so ask it to wait if it's working.")
                    .font(.footnote)
                    .foregroundStyle(QuietTheme.textSecondary)
                    .multilineTextAlignment(.center)
            }
            HStack(spacing: 8) {
                Button { show(fills: !fills) } label: {
                    Image(systemName: fills ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                        .font(.body.weight(.medium))
                        .foregroundStyle(QuietTheme.textPrimary)
                        .frame(width: 48, height: 48)
                        .background(QuietTheme.agentBubble, in: Circle())
                        .contentShape(Circle())
                }
                .accessibilityLabel(Text(fills ? "Show the whole page" : "Fill the screen"))
                Button {
                    Haptics.light()
                    Task { await viewer.takeControl(!viewer.hasControl) }
                } label: {
                    Text(viewer.hasControl ? "Hand back" : "Take over")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(viewer.hasControl ? QuietTheme.textPrimary : QuietTheme.background)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(viewer.hasControl ? QuietTheme.agentBubble : QuietTheme.textPrimary, in: Capsule())
                        .contentShape(Capsule())
                }
                .disabled(viewer.phase != .live)
                .opacity(viewer.phase == .live ? 1 : 0.4)
            }
            .buttonStyle(.plain)
            .frame(maxWidth: 480)
        }
    }
}
