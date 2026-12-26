import Combine
import SwiftUI

/// A page pinned beside the chats: one of the site's apps or a Live Page.
struct QuietSpace: Codable, Hashable, Identifiable {
    enum Kind: String, Codable { case app, livePage }

    let kind: Kind
    /// The site's name for an app, the page's id for a Live Page.
    let ref: String
    /// A Live Page's profile and dashboard: two may keep pages of one id.
    var profile: String?
    var dashboard: String?
    var title: String
    var url: URL?
    var isPublic = false

    var id: String { "\(kind.rawValue)|\(dashboard ?? "")|\(profile ?? "")|\(ref)" }

    static func == (left: QuietSpace, right: QuietSpace) -> Bool { left.id == right.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }

    init(_ app: QuietSiteApp) {
        kind = .app
        ref = app.name
        title = app.title
        url = app.url
        isPublic = app.isPublic
    }

    init(_ row: PageRow, dashboard: UUID?) {
        kind = .livePage
        ref = row.page.id
        profile = row.source.profile
        self.dashboard = (row.source.dashboardID ?? dashboard)?.uuidString
        title = row.page.title
    }

    var emoji: String? { QuietEmoji.first(in: title) }
    /// The title without the emoji that stands beside it.
    var name: String {
        guard let emoji else { return title }
        let rest = title.replacingOccurrences(of: emoji, with: "").trimmingCharacters(in: .whitespaces)
        return rest.isEmpty ? title : rest
    }
    var symbol: String { kind == .app ? "globe" : "macwindow" }

    var askPrompt: String {
        [String(localized: "About my page “\(title)”:"), url?.absoluteString, ""].compactMap(\.self).joined(separator: "\n\n")
    }
}

/// The spaces, in the person's order.
@MainActor
final class QuietSpaces: ObservableObject {
    static let key = "quiet.spaces.v1"
    /// Posted once another device's are stored here.
    static let arrived = Notification.Name("quiet.spaces.arrived")

    @Published private(set) var pinned: [QuietSpace]
    /// Grows when the open one is asked to reload.
    @Published var reloads = 0
    private let defaults: UserDefaults
    private var arrivals: AnyCancellable?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        pinned = Self.stored(defaults)
        arrivals = NotificationCenter.default.publisher(for: Self.arrived).sink { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.pinned = Self.stored(self.defaults)
            }
        }
    }

    private static func stored(_ defaults: UserDefaults) -> [QuietSpace] {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode([QuietSpace].self, from: $0) } ?? []
    }

    func isPinned(_ space: QuietSpace) -> Bool { pinned.contains(space) }

    func toggle(_ space: QuietSpace) {
        if isPinned(space) { pinned.removeAll { $0 == space } } else { pinned.append(space) }
        save()
    }

    func move(from: IndexSet, to: Int) {
        pinned.move(fromOffsets: from, toOffset: to)
        save()
    }

    /// Titles and addresses as the lists have them now.
    func refresh(with known: [QuietSpace]) {
        let byID = Dictionary(known.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let next = pinned.map { byID[$0.id] ?? $0 }
        guard zip(next, pinned).contains(where: { $0.title != $1.title || $0.url != $1.url || $0.isPublic != $1.isPublic })
        else { return }
        pinned = next
        save()
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(pinned) else { return }
        defaults.set(data, forKey: Self.key)
    }
}

/// A space's page, edge to edge between the sidebar and the rail.
struct QuietSpacePage: View {
    let space: QuietSpace
    @ObservedObject var spaces: QuietSpaces
    @ObservedObject var apps: QuietAppsModel

    @EnvironmentObject private var appState: AppState

    var body: some View {
        Group {
            switch space.kind {
            case .app: QuietAppSpace(space: space, reloads: spaces.reloads, apps: apps)
            case .livePage: livePage
            }
        }
        .id(space.id)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityLabel(Text(verbatim: space.name))
    }

    @ViewBuilder
    private var livePage: some View {
        let dashboard = space.dashboard.flatMap(UUID.init(uuidString:))
        let far = dashboard == appState.activeDashboardID ? nil : dashboard
        let source = PageSource(profile: space.profile ?? appState.activeProfile, label: nil, dashboardID: far)
        QuietLivePage(id: space.ref, title: space.title, client: appState.pagesClient(for: source), reloads: spaces.reloads)
    }
}

private struct QuietAppSpace: View {
    let space: QuietSpace
    let reloads: Int
    @ObservedObject var apps: QuietAppsModel

    @State private var isWaiting = true
    @State private var signedOut = false
    @State private var failed = false
    @State private var asksSignIn = false
    @State private var visits = 0

    var body: some View {
        if let url = space.url {
            QuietSiteWebView(url: url, reloads: reloads + visits,
                             onSignedOut: { signedOut = true },
                             onFailed: { failed = $0; isWaiting = false })
                .ignoresSafeArea(edges: .vertical)
                .overlay {
                    if signedOut || failed {
                        ContentUnavailableView {
                            Label(signedOut ? "Sign in to see this page" : "Couldn't open this page",
                                  systemImage: signedOut ? "person.crop.circle" : "wifi.exclamationmark")
                        } actions: {
                            if signedOut {
                                Button("Sign in") { asksSignIn = true }
                            } else {
                                Button("Try again") { visits += 1 }
                            }
                        }
                        .background(QuietTheme.background)
                    } else if isWaiting {
                        ProgressView()
                    }
                }
                .sheet(isPresented: $asksSignIn) {
                    if let base = apps.base {
                        QuietSiteSignIn(base: base) { cookie in
                            asksSignIn = false
                            signedOut = false
                            visits += 1
                            Task { await apps.signedIn(cookie) }
                        }
                    }
                }
        }
    }
}

/// A Live Page through upstream's own reader and web view.
private struct QuietLivePage: View {
    let reloads: Int
    @StateObject private var model: PageViewerModel
    @Environment(\.colorScheme) private var colorScheme

    init(id: String, title: String, client: PagesClient, reloads: Int) {
        self.reloads = reloads
        _model = StateObject(wrappedValue: PageViewerModel(id: id, client: client, title: title))
    }

    var body: some View {
        Group {
            if let html = model.html {
                HTMLPreviewWebView(
                    html: HTMLPreviewPage.framed(html, theme: HTMLPreviewTheme(light: colorScheme == .light),
                                                 presentation: .fullScreen, storage: true),
                    interactive: true,
                    storage: model.storage
                )
                .id(model.reloads)
                .ignoresSafeArea(edges: .vertical)
            } else if model.card != nil {
                ScrollView { KeptCardView(model: model).padding(16) }
            } else if model.failure != nil || model.isGone {
                ContentUnavailableView {
                    Label(model.isGone ? "This page is gone" : "Couldn't open this page", systemImage: "macwindow")
                } actions: {
                    if !model.isGone { Button("Try again") { Task { await model.load() } } }
                }
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task { if !model.isDrawn { await model.load() } }
        .onChange(of: reloads) { Task { await model.load(reloading: true) } }
    }
}

/// Share, saying who can open the link when not everyone can.
struct QuietShareLink: View {
    let url: URL
    let isPrivate: Bool

    var body: some View {
        ShareLink(item: url) {
            Text("Share link")
            if isPrivate { Text("Only people you gave access can open it") }
            Image(systemName: "square.and.arrow.up")
        }
    }
}

/// What the ⋯ of a space offers.
struct QuietSpaceMenu: View {
    let space: QuietSpace
    @ObservedObject var spaces: QuietSpaces
    let ask: () -> Void

    var body: some View {
        Menu("More", systemImage: "ellipsis") {
            QuietMenuItems {
                Button("Reload", systemImage: "arrow.clockwise") { spaces.reloads += 1 }
                if let url = space.url {
                    Button("Open in Safari", systemImage: "safari") { QuietLinks.outside(url) }
                    QuietShareLink(url: url, isPrivate: !space.isPublic)
                }
                Button(spaces.isPinned(space) ? "Unpin" : "Pin", systemImage: spaces.isPinned(space) ? "pin.slash" : "pin") {
                    spaces.toggle(space)
                }
                Button("Ask about this page", systemImage: "bubble", action: ask)
            }
        }
    }
}
