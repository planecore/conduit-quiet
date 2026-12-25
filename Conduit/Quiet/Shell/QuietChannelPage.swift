import SwiftUI

/// A channel's conversations, newest first.
struct QuietChannelPage: View {
    let source: SessionSource
    let open: (SessionSummary) -> Void

    @EnvironmentObject private var appState: AppState
    @Environment(\.quietUsesNavigationTitles) private var usesNavigationTitles

    private let rowInsets = EdgeInsets(
        top: 6, leading: QuietTheme.pageMargin, bottom: 6, trailing: QuietTheme.pageMargin
    )

    private var chats: [SessionSummary] {
        appState.chatListRows.sessions.filter { !$0.isArchived && appState.sessionCategory(for: $0) == source }
    }

    var body: some View {
        List {
            if !usesNavigationTitles {
                Text(verbatim: source.label)
                    .font(.largeTitle.bold())
                    .padding(.top, 24)
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                    .listRowInsets(rowInsets)
                    .accessibilityAddTraits(.isHeader)
            }
            ForEach(chats) { chat in
                Button { open(chat) } label: {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: chat.title).font(.body).lineLimit(1)
                            if let preview = chat.preview, !preview.isEmpty {
                                Text(verbatim: preview)
                                    .font(.subheadline)
                                    .foregroundStyle(QuietTheme.textSecondary)
                                    .lineLimit(1)
                            }
                        }
                        Spacer(minLength: 0)
                        if appState.isSessionUnread(chat) {
                            Circle().fill(QuietTheme.accent).frame(width: 8, height: 8)
                                .accessibilityLabel(Text("Unread"))
                        }
                    }
                    .frame(minHeight: 48)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .listRowSeparatorTint(QuietTheme.separator)
                .listRowBackground(Color.clear)
                .listRowInsets(rowInsets)
            }
        }
        .listStyle(.plain)
        .foregroundStyle(QuietTheme.textPrimary)
        .scrollContentBackground(.hidden)
        .quietNavigationTitle(Text(verbatim: source.label))
        .overlay {
            if chats.isEmpty { ContentUnavailableView("No chats yet", systemImage: source.iconName) }
        }
    }
}
