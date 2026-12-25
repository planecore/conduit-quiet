import SwiftUI

extension EnvironmentValues {
    /// The agent's browser is open over everything; nil where it can't be.
    @Entry var quietBrowserIsOpen: Binding<Bool>?
}

extension View {
    /// Under a turn's "Worked for" line, what it did in the browser.
    func quietBrowserCard(_ group: ChatStepGroup, isLive: Bool) -> some View {
        modifier(QuietBrowserCardHost(group: group, isLive: isLive))
    }
}

private struct QuietBrowserCardHost: ViewModifier {
    let group: ChatStepGroup
    let isLive: Bool

    @Environment(\.chatRowActions) private var rowActions

    private var work: QuietBrowserWork? {
        guard group.members.contains(where: { QuietBrowserWork.isBrowser($0.toolName) }),
              let appState = rowActions?.appState else { return nil }
        let ids = Set(group.members.map(\.messageID))
        return QuietBrowserWork.make(appState.messages.filter { ids.contains($0.id) }, isLive: isLive)
    }

    func body(content: Content) -> some View {
        if QuietPreference.isOn, let work, let appState = rowActions?.appState {
            VStack(alignment: .leading, spacing: 8) {
                content
                QuietBrowserCard(work: work, appState: appState)
            }
        } else {
            content
        }
    }
}

/// The page the agent has open: live while it works, then as it left it.
struct QuietBrowserCard: View {
    let work: QuietBrowserWork
    let appState: AppState

    @State private var picture: UIImage?
    @State private var live = QuietBrowserViewer.Phase.connecting
    @Environment(\.quietBrowserIsOpen) private var opensBrowser
    @Environment(\.openURL) private var openURL

    @AppStorage(QuietBrowserAddress.key) private var address = ""

    static let maxWidth: CGFloat = 372
    /// How tall for its width the card's picture may be.
    static let tallest: CGFloat = 1

    /// One view watches the stream at a time.
    private var browserIsOpen: Bool { opensBrowser?.wrappedValue ?? false }
    private var viewer: URL? { opensBrowser == nil ? nil : QuietBrowserAddress.url(address) }
    /// Hermes closes the page with the turn, so then there is nothing to open.
    private var canOpen: Bool { viewer == nil ? work.page != nil : work.state == .working }

    var body: some View {
        QuietAgentRow {
            VStack(alignment: .leading, spacing: 0) {
                heading
                view.padding(.top, hasPicture ? 14 : 0)
                if canOpen { button.padding(.top, 14) }
            }
            .frame(maxWidth: Self.maxWidth, alignment: .leading)
        }
        .task(id: "\(work.id)|\(work.screenshot ?? "")|\(work.state == .working)") { await loadPicture() }
    }

    private var heading: some View {
        HStack(spacing: 12) {
            Image(systemName: work.state == .failed ? "exclamationmark.circle" : "globe")
                .font(.title3)
                .foregroundStyle(work.state == .failed ? QuietTheme.negative : QuietTheme.textPrimary)
                .frame(width: 44, height: 44)
                .background(
                    work.state == .failed ? QuietTheme.negative.opacity(0.14) : QuietTheme.background,
                    in: Circle()
                )
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Browser")
                    .font(.body.weight(.medium))
                    .foregroundStyle(QuietTheme.textPrimary)
                Text(verbatim: status)
                    .font(.subheadline)
                    .foregroundStyle(QuietTheme.textSecondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    private var status: String {
        let state = switch work.state {
        case .working: String(localized: "Working")
        case .done: String(localized: "Done")
        case .failed: String(localized: "Failed")
        }
        // Isolated, so a Hebrew title doesn't turn the line around.
        return work.place.map { "\(state) · \u{2068}\($0)\u{2069}" } ?? state
    }

    @ViewBuilder
    private var view: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        ZStack {
            if work.state == .working, !browserIsOpen, let viewer {
                QuietLiveBrowser(base: viewer, phase: $live) {
                    QuietBrowserPictures.keep($0, for: work.id)
                    picture = $0
                }
                .opacity(isStreaming ? 1 : 0)
                .overlay { if live == .connecting, picture == nil { ProgressView() } }
                .frame(maxHeight: hasPicture ? nil : 0)
            }
            if !isStreaming, let picture {
                Color.clear
                    .aspectRatio(max(picture.size.width / max(1, picture.size.height), Self.tallest), contentMode: .fit)
                    .overlay(alignment: .top) { Image(uiImage: picture).resizable().scaledToFill() }
                    .clipped()
            }
        }
        .clipShape(shape)
        .overlay { shape.strokeBorder(QuietTheme.separator, lineWidth: 1).opacity(hasPicture ? 1 : 0) }
        .contentShape(shape)
        .onTapGesture(perform: open)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("What the browser shows"))
        .accessibilityAddTraits(.isImage)
        .accessibilityHidden(!hasPicture)
    }

    private var watches: Bool { work.state == .working && !browserIsOpen && viewer != nil }
    private var isStreaming: Bool { watches && live == .live }
    /// Its room is kept while it connects, so the chat doesn't jump.
    private var hasPicture: Bool { picture != nil || watches && [.connecting, .live].contains(live) }

    private var button: some View {
        Button(action: open) {
            Text(viewer != nil ? "Open browser" : "Open page")
                .font(.body.weight(.medium))
                .foregroundStyle(QuietTheme.textPrimary)
                .frame(maxWidth: .infinity, minHeight: 46)
                .background(QuietTheme.background.opacity(0.6), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private func open() {
        guard canOpen else { return }
        if viewer != nil {
            Haptics.light()
            opensBrowser?.wrappedValue = true
        } else if let page = work.page {
            openURL(page)
        }
    }

    private func loadPicture() async {
        if let kept = QuietBrowserPictures.picture(for: work.id) {
            picture = kept
            return
        }
        guard let path = work.screenshot else { return }
        let files = appState.gatewayMediaResolver(for: appState.composerOwnerProfile)
        guard let text = await files.dataURL(for: path),
              let data = GroupRoomPictures.imageData(fromDataURL: text),
              let image = await UIImage(data: data)?.byPreparingThumbnail(ofSize: CGSize(width: 1280, height: 1280))
        else { return }
        picture = image
    }
}

/// The browser's last picture of each turn, for as long as the app runs.
/// Never written down: a page can show anything the person signed in to.
@MainActor
enum QuietBrowserPictures {
    private static let pictures: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 12
        return cache
    }()

    static func picture(for id: String) -> UIImage? { pictures.object(forKey: id as NSString) }
    static func keep(_ picture: UIImage, for id: String) { pictures.setObject(picture, forKey: id as NSString) }
}

/// The browser's screen as it changes, to look at only.
private struct QuietLiveBrowser: View {
    @StateObject private var viewer: QuietBrowserViewer
    @Binding var phase: QuietBrowserViewer.Phase
    let keep: (UIImage) -> Void

    init(base: URL, phase: Binding<QuietBrowserViewer.Phase>, keep: @escaping (UIImage) -> Void) {
        _viewer = StateObject(wrappedValue: QuietBrowserViewer(base: base))
        _phase = phase
        self.keep = keep
    }

    var body: some View {
        Color.clear
            // A window as tall as a phone shows its top.
            .aspectRatio(max(viewer.window.shape, QuietBrowserCard.tallest), contentMode: .fit)
            .overlay(alignment: .top) {
                GeometryReader { proxy in
                    QuietBrowserWindowView(viewer: viewer, window: viewer.window, width: proxy.size.width)
                }
            }
            .clipped()
            .allowsHitTesting(false)
            .onAppear { viewer.open() }
            .onDisappear {
                phase = .connecting
                viewer.close()
            }
            .task(id: viewer.phase) {
                phase = viewer.phase
                while viewer.phase == .live, !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(2))
                    guard !Task.isCancelled, let picture = await viewer.picture() else { continue }
                    keep(picture)
                }
            }
    }
}
