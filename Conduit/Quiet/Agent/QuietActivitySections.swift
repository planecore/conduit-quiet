import SwiftUI

/// What the agent needs an answer to, does, did and will do: the bot
/// page's activity, drawn only while there is some.
struct QuietActivitySections: View {
    /// What the agent asks comes above everything else on the page.
    enum Part { case needsYou, rest }

    let part: Part
    /// Closes the page the sections are on, before another chat opens.
    let close: () -> Void
    @Binding var opened: QuietGoal?

    @EnvironmentObject private var appState: AppState
    @State private var showsBackground = false

    var body: some View {
        let activity = appState.quietActivity
        switch part {
        case .needsYou: needsYou(activity)
        case .rest:
            now(activity)
            if !activity.next.isEmpty {
                section("Next") { ForEach(activity.next) { row($0) } }
            }
            if !activity.done.isEmpty {
                section("Done") { ForEach(activity.done) { row($0) } }
            }
            background(activity.background)
            waitingMessages
        }
    }

    // MARK: Sections

    @ViewBuilder
    private func needsYou(_ activity: QuietActivity) -> some View {
        if !activity.approvals.isEmpty || !activity.waits.isEmpty {
            section("Needs you") {
                ForEach(activity.approvals) { QuietApprovalRow(approval: $0).padding(.vertical, 6) }
                ForEach(activity.waits) { wait in
                    Button {
                        close()
                        appState.openNeedsYou(wait)
                    } label: {
                        rowLabel(
                            title: wait.title.isEmpty ? wait.kindLine : wait.title,
                            detail: wait.summaryLine.isEmpty ? wait.kindLine : wait.summaryLine,
                            opens: true
                        )
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func now(_ activity: QuietActivity) -> some View {
        if activity.chatIsWorking || !activity.now.isEmpty {
            section("Now") {
                if activity.chatIsWorking {
                    HStack {
                        Text("Answering you")
                        Spacer()
                        Button("Stop") { Task { await appState.cancelCurrent() } }
                            .buttonStyle(.bordered)
                    }
                }
                ForEach(activity.now) { row($0) }
            }
        }
    }

    /// Folded until asked for: it runs all the time and wants nothing.
    @ViewBuilder
    private func background(_ jobs: [QuietGoal]) -> some View {
        if !jobs.isEmpty {
            DisclosureGroup(isExpanded: $showsBackground) {
                ForEach(jobs) { job in
                    Button { opened = job } label: { rowLabel(title: job.title, detail: job.status, opens: true) }
                }
            } label: {
                HStack {
                    Text("Background").font(.body)
                    Spacer(minLength: 0)
                    Text(jobs.count, format: .number).foregroundStyle(QuietTheme.textSecondary)
                }
                .frame(minHeight: 44)
                .accessibilityElement(children: .combine)
            }
            .tint(QuietTheme.textSecondary)
            .quietListRow()
        }
    }

    /// Messages still waiting their turn stay in reach though Quiet has no
    /// queue of its own. Nothing is drawn while none waits.
    @ViewBuilder
    private var waitingMessages: some View {
        VStack(spacing: 0) {
            AuthorityQueueDock(
                store: appState.authorityQueue,
                appState: appState,
                openChatID: appState.activeSessionId
            )
        }
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets())
    }

    // MARK: Rows

    private func section(_ title: LocalizedStringKey, @ViewBuilder content: () -> some View) -> some View {
        Section {
            content()
                .quietListRow()
        } header: {
            Text(title)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(QuietTheme.textSecondary)
                .quietListHeader()
        }
    }

    @ViewBuilder
    private func row(_ row: QuietActivity.Row) -> some View {
        if let chatID = row.chatID {
            Button {
                close()
                if chatID != appState.activeSessionId { QuietChatTrail.shared.willOpen(in: appState) }
                appState.requestOpenSession(chatID)
            } label: { rowLabel(title: row.title, detail: row.detail, opens: true) }
        } else {
            rowLabel(title: row.title, detail: row.detail, opens: false)
        }
    }

    private func rowLabel(title: String, detail: String?, opens: Bool) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title).font(.body)
                if let detail, !detail.isEmpty {
                    Text(verbatim: detail)
                        .font(.subheadline)
                        .foregroundStyle(QuietTheme.textSecondary)
                        .lineLimit(2)
                }
            }
            Spacer(minLength: 0)
            if opens {
                Image(systemName: "chevron.forward")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(QuietTheme.textSecondary)
                    .accessibilityHidden(true)
            }
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }
}
