import SwiftUI

/// Search over the side chats' titles and, where Hermes supports it, what
/// was said in them.
struct QuietSearchSheet: View {
    let chats: [QuietSidebarContent.SideChat]
    /// Opens a chat by its id.
    let open: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var isFocused = true

    var body: some View {
        NavigationStack {
            QuietSearchResults(query: query, chats: chats) { id in
                dismiss()
                open(id)
            }
            .listStyle(.plain)
            .foregroundStyle(QuietTheme.textPrimary)
            .scrollContentBackground(.hidden)
            .background(QuietTheme.background)
            .searchable(text: $query, isPresented: $isFocused, placement: .navigationBarDrawer(displayMode: .always))
            .navigationTitle("Search")
            .navigationBarTitleDisplayMode(.inline)
            // The field's own X closes the page: it ended the search alone,
            // and left an empty page with a second X to find. While the
            // field has its X the page shows no other.
            .onChange(of: isFocused) { _, isSearching in
                if !isSearching { dismiss() }
            }
            .quietSheetToolbar {
                if !isFocused {
                    ToolbarItem(placement: .topBarTrailing) {
                        QuietDoneButton { dismiss() }
                    }
                }
            }
        }
    }
}

/// The list of what `query` finds.
struct QuietSearchResults: View {
    let query: String
    let chats: [QuietSidebarContent.SideChat]
    let open: (String) -> Void

    @EnvironmentObject private var appState: AppState
    @StateObject private var messages = SessionContentSearchModel()

    private var trimmed: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var titled: [QuietSidebarContent.SideChat] {
        trimmed.isEmpty ? [] : chats.filter { $0.title.localizedStandardContains(trimmed) }
    }

    private var said: [QuietSearchTidy.Row] {
        guard !trimmed.isEmpty else { return [] }
        let shown = Set(titled.map(\.id))
        return QuietSearchTidy.rows(SessionContentSearch.rows(
            hits: appState.withoutGuestPrivateHits(messages.hits),
            listed: [],
            known: appState.activeProfileSessions + appState.activeProfileCronSessions
        ).filter { !shown.contains($0.openID) }, prompts: Dictionary(
            appState.cronJobs.compactMap { job in job.prompt.map { (job.id, $0) } }, uniquingKeysWith: { first, _ in first }
        ))
    }

    var body: some View {
        List {
            if !titled.isEmpty {
                Section("Side chats") {
                    ForEach(titled) { chat in
                        Button { open(chat.id) } label: {
                            Text(verbatim: chat.title).lineLimit(1)
                        }
                    }
                }
            }
            if !said.isEmpty {
                Section("In messages") {
                    ForEach(said) { row in
                        Button { open(row.openID) } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: row.title).lineLimit(1)
                                if let snippet = row.snippet {
                                    Text(snippet.attributed(matchColor: QuietTheme.accent))
                                        .font(.subheadline)
                                        .foregroundStyle(QuietTheme.textSecondary)
                                        .lineLimit(2)
                                }
                            }
                            // A Mac's list sets one result right against the next.
                            .padding(.vertical, QuietMac.isMac ? 4 : 0)
                        }
                    }
                }
            }
        }
        .overlay {
            if !trimmed.isEmpty, titled.isEmpty, said.isEmpty {
                if messages.isSearching {
                    ProgressView()
                } else {
                    ContentUnavailableView.search(text: trimmed)
                }
            }
        }
        .onChange(of: query, initial: true) { _, text in
            messages.update(
                query: text,
                context: appState.sessionContentSearchContext(acrossAllProfiles: false)
            )
        }
    }
}
