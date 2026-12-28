import SwiftUI

/// The feeds a person's own scripts and services post reports to (a backup,
/// a server check, Home Assistant). Hermes' plugin keeps them. Upstream makes
/// and sets them from its Inbox, a page Quiet doesn't have, so Quiet could
/// show a feed's reports (its Feed tab, and Pulse's critical ones) but had
/// no way to make one.
///
/// Listed here; made and set in upstream's own sheets, so the address, the
/// token and the line to try it with are the ones upstream shows.
struct QuietFeedsPage: View {
    @EnvironmentObject private var appState: AppState

    var body: some View {
        QuietFeedsList(appState: appState, model: appState.feedsList,
                       canMake: appState.isConnected && appState.supportsFeeds,
                       isServed: appState.supportsFeeds)
    }
}

/// The page in a sheet of its own, from the Feed tab.
struct QuietFeedsSheet: View {
    let close: () -> Void

    var body: some View {
        NavigationStack {
            QuietFeedsPage()
                .quietSheetToolbar {
                    ToolbarItem(placement: .topBarTrailing) { QuietDoneButton(action: close) }
                }
        }
        .tint(QuietTheme.accent)
    }
}

private struct QuietFeedsList: View {
    let appState: AppState
    @ObservedObject var model: FeedsListModel
    /// Connected to a Hermes whose plugin keeps feeds.
    let canMake: Bool
    let isServed: Bool

    @State private var makes = false
    @State private var opened: FeedRow?

    var body: some View {
        Form {
            if !model.rows.isEmpty {
                Section {
                    ForEach(model.rows) { feed in
                        Button { opened = feed } label: { row(feed) }.buttonStyle(.plain)
                    }
                }
            }
            Section {
                Button("New feed", systemImage: "plus") { makes = true }
                    .disabled(!canMake)
            } footer: {
                Text(verbatim: footer)
            }
            if case .failed(let reason) = model.phase {
                Section {
                    Label {
                        Text(verbatim: reason)
                    } icon: {
                        Image(systemName: "exclamationmark.triangle")
                    }
                    .font(.footnote)
                    .foregroundStyle(QuietTheme.textSecondary)
                    Button("Try again") { Task { await appState.refreshFeeds() } }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(QuietTheme.background)
        .overlay {
            if model.rows.isEmpty, model.phase == .loading { ProgressView() }
        }
        .navigationTitle("Feeds")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $makes) {
            V2FeedCreateSheet(appState: appState, model: model).tint(QuietTheme.accent)
        }
        .sheet(item: $opened) { feed in
            V2FeedSettingsSheet(appState: appState, model: model, row: feed).tint(QuietTheme.accent)
        }
        .refreshable { await appState.refreshFeeds() }
        .task { await appState.refreshFeeds() }
    }

    private var footer: String {
        if !isServed { return String(localized: "Update the Conduit plugin on your Hermes host to use feeds.") }
        return String(localized: """
        A feed takes reports from your own scripts and services, such as a backup or a server check. \
        They show in your Feed, and Pulse brings up the critical ones. You can also ask your bot to set one up.
        """)
    }

    private func row(_ feed: FeedRow) -> some View {
        LabeledContent {
            HStack(spacing: 8) {
                if feed.feed.unread > 0 {
                    Text(verbatim: feed.feed.unread.formatted())
                        .accessibilityLabel(Text("\(feed.feed.unread) unread"))
                }
                Image(systemName: "chevron.forward").font(.footnote.weight(.semibold))
                    .accessibilityHidden(true)
            }
            .foregroundStyle(QuietTheme.textSecondary)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: feed.feed.name).foregroundStyle(QuietTheme.textPrimary)
                if let detail = QuietFeedWordsOfAFeed.detail(group: feed.feed.group, muted: feed.feed.muted) {
                    Text(verbatim: detail).font(.footnote).foregroundStyle(QuietTheme.textSecondary)
                }
            }
        }
        .contentShape(Rectangle())
    }
}

enum QuietFeedWordsOfAFeed {
    /// Its folder, and that it is muted, when either says something.
    static func detail(group: String, muted: Bool) -> String? {
        let folder = group.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = [folder.isEmpty ? nil : folder, muted ? String(localized: "Muted") : nil].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}
