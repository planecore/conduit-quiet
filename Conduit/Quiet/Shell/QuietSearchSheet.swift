import SwiftUI

/// Search over the side chats' titles and, where Hermes supports it, what
/// was said in them.
struct QuietSearchSheet: View {
    let chats: [QuietSidebarContent.SideChat]
    /// Opens a chat by its id.
    let open: (String) -> Void

    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss
    @StateObject private var messages = SessionContentSearchModel()
    @State private var query = ""
    @State private var isFocused = true

    private var trimmed: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var titled: [QuietSidebarContent.SideChat] {
        trimmed.isEmpty ? [] : chats.filter { $0.title.localizedStandardContains(trimmed) }
    }

    private var said: [SessionContentSearchRow] {
        guard !trimmed.isEmpty else { return [] }
        let shown = Set(titled.map(\.id))
        return SessionContentSearch.rows(
            hits: appState.withoutGuestPrivateHits(messages.hits),
            listed: [],
            known: appState.activeProfileSessions + appState.activeProfileCronSessions
        ).filter { !shown.contains($0.openID) }
    }

    var body: some View {
        NavigationStack {
            List {
                if !titled.isEmpty {
                    Section("Side chats") {
                        ForEach(titled) { chat in
                            Button { pick(chat.id) } label: {
                                Text(verbatim: chat.title).lineLimit(1)
                            }
                        }
                    }
                }
                if !said.isEmpty {
                    Section("In messages") {
                        ForEach(said) { row in
                            Button { pick(row.openID) } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(verbatim: row.title).lineLimit(1)
                                    Text(row.hit.snippet.attributed(matchColor: QuietTheme.accent))
                                        .font(.subheadline)
                                        .foregroundStyle(QuietTheme.textSecondary)
                                        .lineLimit(2)
                                }
                            }
                        }
                    }
                }
            }
            .listStyle(.plain)
            .foregroundStyle(QuietTheme.textPrimary)
            .scrollContentBackground(.hidden)
            .background(QuietTheme.background)
            .overlay {
                if !trimmed.isEmpty, titled.isEmpty, said.isEmpty {
                    if messages.isSearching {
                        ProgressView()
                    } else {
                        ContentUnavailableView.search(text: trimmed)
                    }
                }
            }
            .searchable(text: $query, isPresented: $isFocused, placement: .navigationBarDrawer(displayMode: .always))
            .navigationTitle("Search")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                }
            }
        }
        .onChange(of: query) { _, text in
            messages.update(
                query: text,
                context: appState.sessionContentSearchContext(acrossAllProfiles: false)
            )
        }
    }

    private func pick(_ id: String) {
        dismiss()
        open(id)
    }
}
