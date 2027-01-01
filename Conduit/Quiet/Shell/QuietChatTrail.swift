import SwiftUI

/// The chats a work's chat was opened over, so Back returns to them.
///
/// AppState keeps one chat open. The chat left behind is shown as it looked
/// while the next one stands over it, and becomes the open chat again once
/// Back has finished.
@MainActor
final class QuietChatTrail: ObservableObject {
    static let shared = QuietChatTrail()

    struct Stop {
        /// Nil for the main chat.
        let sessionID: String?
        let picture: UIImage?
    }

    /// The chats under the open one, the first at the bottom.
    @Published private(set) var stops: [Stop] = []
    /// Going back to this one: its picture stands in until it is open.
    @Published private(set) var returning: Stop?
    /// The page left has gone, so the chat can be drawn again.
    @Published private(set) var hasLanded = false

    /// Where a tap was, until the chat it asked for opens.
    private var pending: (stop: Stop, from: String?, at: Date)?
    /// An open that failed, or asked for the chat already open, changes no
    /// chat: what it left waiting is dropped past this, so the next chat to
    /// open for another reason isn't pushed over a picture of this one.
    private static let pendingLasts: TimeInterval = 8
    private var landing: Task<Void, Never>?
    /// The chat page on screen, to picture it.
    weak var page: UIView?

    /// A work's chat, or one a message links to, was asked for.
    func willOpen(in appState: AppState) {
        guard returning == nil, let open = appState.activeSessionId else { return }
        pending = (Stop(sessionID: appState.quietMainChatIsOpen ? nil : open, picture: picture()), open, Date())
    }

    /// The open chat changed: the one asked for goes over the last.
    func chatChanged(to id: String?) {
        guard let pending, id != nil, id != pending.from else { return }
        self.pending = nil
        guard Date().timeIntervalSince(pending.at) < Self.pendingLasts else { return }
        stops.append(pending.stop)
    }

    /// Back to the chat at `depth`.
    func goBack(to depth: Int, in appState: AppState) {
        guard stops.indices.contains(depth) else { return }
        let stop = stops[depth]
        returning = stop
        hasLanded = false
        stops.removeSubrange(depth...)
        landing = Task { [weak self] in
            // An open on its way: a page chosen meanwhile keeps the screen.
            await appState.quietOpening {
                // The page's way out ends this wait sooner.
                try? await Task.sleep(for: .milliseconds(700))
                guard !Task.isCancelled else { return }
                self?.land(in: appState)
            }
        }
    }

    /// The page left is off the screen.
    func land(in appState: AppState) {
        guard let stop = returning, !hasLanded else { return }
        landing?.cancel()
        hasLanded = true
        if let id = stop.sessionID { appState.requestOpenSession(id) } else { appState.openQuietMainChat() }
        landing = Task { [weak self] in
            for _ in 0..<40 {
                try? await Task.sleep(for: .milliseconds(50))
                guard !Task.isCancelled else { return }
                let isOpen = stop.sessionID.map { $0 == appState.activeSessionId } ?? appState.quietMainChatIsOpen
                if isOpen, appState.explicitSessionOpenRequestID == nil { break }
            }
            // A moment for the transcript to lay out under the picture.
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.12)) { self?.returning = nil }
        }
    }

    /// Went somewhere else: there is nothing to go back to.
    func clear() {
        landing?.cancel()
        pending = nil
        if !stops.isEmpty { stops = [] }
        if returning != nil { returning = nil }
    }

    #if DEBUG
    /// As if a work's chat had just been opened over the sample.
    func stepIntoSample() { stops.append(Stop(sessionID: nil, picture: picture())) }
    #endif

    private func picture() -> UIImage? {
        guard let page, page.window != nil, let root = page.quietPageView else { return nil }
        let frame = page.convert(page.bounds, to: root)
        return UIGraphicsImageRenderer(bounds: frame).image { _ in
            root.drawHierarchy(in: root.bounds, afterScreenUpdates: false)
        }
    }
}

private extension UIView {
    /// The view of the page this is in, without the bars around it.
    var quietPageView: UIView? {
        var responder: UIResponder? = self
        while let next = responder?.next {
            if let controller = next as? UIViewController { return controller.view }
            responder = next
        }
        return nil
    }
}

/// Marks the chat page's place, out to the screen's edges.
private struct QuietPageMark: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        QuietChatTrail.shared.page = view
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {}
}

/// The open chat at one step of the trail: live at the top, a picture of
/// itself while another stands over it.
struct QuietChatStep<Chat: View>: View {
    let depth: Int
    /// The chat's own column slides, where a push would take the sidebar too.
    let slides: Bool
    @ViewBuilder let chat: () -> Chat

    @ObservedObject private var trail = QuietChatTrail.shared
    /// For its actions only.
    private var appState: AppState { .quiet }
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var width: CGFloat = 0
    /// How far the chat stands from its place, as part of the width.
    @State private var slide: CGFloat = 0

    private var isCovered: Bool { !slides && trail.stops.count > depth }
    private var isLeaving: Bool { trail.returning != nil && !trail.hasLanded }

    var body: some View {
        ZStack {
            if isCovered {
                picture(trail.stops[depth])
            } else if slides || !isLeaving {
                if slides, slide > 0, let under = trail.returning ?? trail.stops.last { picture(under) }
                chat()
                    .background(QuietTheme.background.ignoresSafeArea())
                    .background { QuietPageMark().ignoresSafeArea() }
                    .modifier(QuietSlide(x: slide * width * (layoutDirection == .rightToLeft ? -1 : 1)).ignoredByLayout())
            }
            if let returning = trail.returning, trail.hasLanded || !slides, depth == trail.stops.count {
                picture(returning).transition(.opacity)
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .onChange(of: trail.stops.count) { old, new in
            guard slides, !reduceMotion, new > old else { return }
            slide = 1
            withAnimation(.smooth(duration: 0.35)) { slide = 0 }
        }
        .onChange(of: isLeaving) { _, leaving in
            guard slides, leaving else { return }
            withAnimation(reduceMotion ? nil : .smooth(duration: 0.35)) { slide = 1 } completion: {
                trail.land(in: appState)
                slide = 0
            }
        }
    }

    private func picture(_ stop: QuietChatTrail.Stop) -> some View {
        QuietTheme.background
            .overlay(alignment: .topLeading) {
                GeometryReader { proxy in
                    // Taken before a fold or a turn, it no longer fits.
                    if let picture = stop.picture, abs(picture.size.width - proxy.size.width) < 1 {
                        Image(uiImage: picture)
                    }
                }
            }
            .clipped()
            .ignoresSafeArea()
            .accessibilityHidden(true)
            // It stands for a chat that is about to be live.
            .allowsHitTesting(true)
    }
}

/// Pushes the open chat over the page its work was opened from.
struct QuietChatPush<Page: View>: ViewModifier {
    let depth: Int
    let isEnabled: Bool
    @ViewBuilder let page: (Int) -> Page

    @ObservedObject private var trail = QuietChatTrail.shared
    /// For its actions only.
    private var appState: AppState { .quiet }

    func body(content: Content) -> some View {
        content.navigationDestination(isPresented: Binding(
            get: { isEnabled && trail.stops.count > depth },
            set: { if !$0 { trail.goBack(to: depth, in: appState) } }
        )) {
            // One page can push the next: a work can link to another.
            AnyView(page(depth + 1).modifier(QuietChatPush(depth: depth + 1, isEnabled: isEnabled, page: page)))
                .onDisappear { trail.land(in: appState) }
        }
    }
}
