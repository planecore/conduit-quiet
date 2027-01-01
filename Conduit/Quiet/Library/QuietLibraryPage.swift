import SwiftUI

/// Everything the agent made: apps on the person's site, Live Pages, files.
struct QuietLibraryPage: View {
    enum Part: String, CaseIterable, Identifiable {
        case apps, pages, files
        var id: String { rawValue }
        var title: LocalizedStringKey {
            switch self {
            case .apps: "Apps"
            case .pages: "Pages"
            case .files: "Files"
            }
        }
    }

    @ObservedObject var apps: QuietAppsModel
    @ObservedObject var spaces: QuietSpaces
    let open: (QuietSpace) -> Void
    let showChat: () -> Void
    /// Where the site's address is typed in.
    let addSite: () -> Void

    @EnvironmentObject private var appState: AppState
    @Environment(\.quietUsesNavigationTitles) private var usesNavigationTitles
    @StateObject private var pages = PagesListModel()
    @SceneStorage("quiet.library.part") private var part = Part.apps
    @State private var openedPage: PageRow?
    @State private var showsSite = false

    var body: some View {
        Group {
            switch part {
            case .apps: appsList
            case .pages: pagesList
            case .files: files
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .modifier(QuietTopBar {
            VStack(alignment: .leading, spacing: 0) {
                if !usesNavigationTitles {
                    Text("Library").font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 24)
                }
                Picker("Show", selection: $part) {
                    ForEach(Part.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                // The system's is see-through, and covers scroll under it.
                .background(QuietTheme.background, in: Capsule())
                .quietSegments()
                .padding(.vertical, 12)
            }
            .padding(.horizontal, QuietTheme.pageMargin)
        })
        .foregroundStyle(QuietTheme.textPrimary)
        .quietNavigationTitle(Text("Library"))
        .readableChatColumn()
        .sheet(isPresented: $apps.asksSignIn) {
            if let base = apps.base {
                QuietSiteSignIn(base: base) { cookie in Task { await apps.signedIn(cookie) } }
            }
        }
        .sheet(item: $openedPage) { appState.pageViewer($0) }
        .sheet(isPresented: $showsSite) {
            NavigationStack {
                Group { if let base = apps.base { 
                    QuietSiteWebView(url: base, onSignedOut: {
                        showsSite = false
                        apps.asksSignIn = true
                    })
                } }
                    .ignoresSafeArea(edges: .bottom)
                    .navigationTitle("Artifacts")
                    .navigationBarTitleDisplayMode(.inline)
                    .quietSheetToolbar { ToolbarItem(placement: .topBarTrailing) { QuietDoneButton { showsSite = false } } }
            }
        }
    }

    // MARK: Apps

    private var appsList: some View {
        QuietAppsGrid(apps: apps.apps, spaces: spaces, open: open) { showsSite = true }
        .overlay {
            if apps.apps.isEmpty {
                switch apps.phase {
                case .loading: ProgressView()
                case .ready: ContentUnavailableView("No apps yet", systemImage: "globe")
                case .noAddress:
                    ContentUnavailableView {
                        Label("No Artifacts site yet", systemImage: "globe")
                    } description: {
                        Text("With the Artifacts plugin your bot publishes pages and small apps on a site of yours, and they show up here.")
                    } actions: {
                        QuietArtifactsSetup(showChat: showChat)
                        Button("Add address", action: addSite)
                            .buttonStyle(.bordered)
                            .buttonBorderShape(.capsule)
                            .tint(QuietTheme.textSecondary)
                    }
                case .signedOut, .failed:
                    ContentUnavailableView {
                        Label("Couldn't get your apps", systemImage: "globe")
                    } description: {
                        Text(apps.phase == .signedOut ? "Your Artifacts site needs you to sign in."
                             : "Check your connection, or sign in again.")
                    } actions: {
                        Button("Sign in") { apps.asksSignIn = true }
                    }
                }
            }
        }
        .refreshable { await apps.load() }
        .task {
            await apps.load()
            spaces.refresh(with: apps.apps.map(QuietSpace.init))
        }
        .quietPaintsCovers(of: QuietAppCovers.order(apps.apps, pinned: spaces.pinned.compactMap(\.url)), isReady: apps.phase == .ready)
    }

    // MARK: Pages

    private var pagesList: some View {
        list {
            ForEach(pages.rows) { page in
                row(QuietSpace(page, dashboard: appState.activeDashboardID), detail: page.page.description,
                    date: page.page.updatedAt) { openedPage = page }
            }
        }
        .overlay {
            if pages.rows.isEmpty {
                if case .failed = pages.phase {
                    ContentUnavailableView {
                        Label("Couldn't get your pages", systemImage: "macwindow")
                    } actions: {
                        Button("Try again") { Task { await loadPages() } }
                    }
                } else if pages.phase == .loaded {
                    ContentUnavailableView("No pages yet", systemImage: "macwindow",
                                           description: Text("Ask me to build one, and it shows up here."))
                }
            }
        }
        .refreshable { await loadPages() }
        .task(id: appState.quietPageKey) { await loadPages() }
    }

    private func loadPages() async {
        guard appState.isConnected else { return }
        await pages.reloadAvailablePages(in: appState)
        spaces.refresh(with: pages.rows.map { QuietSpace($0, dashboard: appState.activeDashboardID) })
    }

    // MARK: Files

    @ViewBuilder
    private var files: some View {
        if appState.supportsArtifacts {
            BotArtifactsList(profile: appState.activeProfile, willShowInChat: showChat)
        } else {
            ContentUnavailableView("No files yet", systemImage: "doc")
        }
    }

    // MARK: Rows

    private func list(@ViewBuilder _ content: () -> some View) -> some View {
        List { content() }
            .listStyle(.plain)
            .environment(\.defaultMinListRowHeight, 1)
            .scrollContentBackground(.hidden)
    }

    private func row(_ space: QuietSpace, detail: String, date: Date?,
                     action: @escaping () -> Void) -> some View {
        VStack(spacing: 0) {
            Button(action: action) {
                QuietItemLayout(emoji: space.emoji, symbol: space.symbol) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(verbatim: space.name).font(.headline).quietNaturalSide(of: space.name)
                        if spaces.isPinned(space) {
                            Image(systemName: "pin")
                                .font(.footnote)
                                .foregroundStyle(QuietTheme.textSecondary)
                                .accessibilityLabel(Text("Pinned"))
                        }
                    }
                    if !detail.isEmpty {
                        Text(verbatim: detail)
                            .font(.subheadline)
                            .foregroundStyle(QuietTheme.textSecondary)
                            .lineLimit(2)
                            .quietNaturalSide(of: detail)
                    }
                    if let date {
                        Text(verbatim: QuietRelativeTime.text(date))
                            .font(.footnote)
                            .foregroundStyle(QuietTheme.textSecondary)
                            .quietNaturalSide(of: QuietRelativeTime.text(date), under: space.name)
                    }
                }
                .padding(.vertical, 14)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .contextMenu {
                QuietMenuItems {
                    Button(spaces.isPinned(space) ? "Unpin" : "Pin",
                           systemImage: spaces.isPinned(space) ? "pin.slash" : "pin") { spaces.toggle(space) }
                }
            }
            QuietHairline()
        }
        .quietRow()
    }
}
