import SwiftUI

/// What the agent is doing, did and will do, and what it needs an answer to.
struct QuietActivitySheet: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var showsBackground = false
    @State private var opened: QuietGoal?

    var body: some View {
        let activity = appState.quietActivity
        NavigationStack {
            List {
                if activity.isEmpty, !activity.background.isEmpty {
                    Text("Nothing going on")
                        .foregroundStyle(QuietTheme.textSecondary)
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                }
                needsYou(activity)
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
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(QuietTheme.background)
            .overlay {
                if activity.isEmpty, activity.background.isEmpty {
                    if appState.quietJobsFailed {
                        ContentUnavailableView("Couldn't check what's going on", systemImage: "wifi.exclamationmark")
                    } else {
                        ContentUnavailableView("Nothing going on", systemImage: "checklist")
                    }
                }
            }
            .navigationTitle("Activity")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .foregroundStyle(QuietTheme.textPrimary)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .sheet(item: $opened) { goal in
            QuietGoalDetail(goalID: goal.id, kept: goal) { chat in
                opened = nil
                dismiss()
                QuietChatTrail.shared.willOpen(in: appState)
                appState.openWorkstream(session: chat, profile: appState.activeProfile)
            }
        }
        .task { await appState.loadCronJobs() }
        .task { await appState.refreshNeedsYou() }
        .task { await appState.refreshBotWork(profile: appState.activeProfile) }
    }

    // MARK: Sections

    @ViewBuilder
    private func needsYou(_ activity: QuietActivity) -> some View {
        if !activity.approvals.isEmpty || !activity.waits.isEmpty {
            section("Needs you") {
                ForEach(activity.approvals) { QuietApprovalRow(approval: $0).padding(.vertical, 6) }
                ForEach(activity.waits) { wait in
                    Button {
                        dismiss()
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
            .listRowBackground(Color.clear)
            .listRowSeparatorTint(QuietTheme.separator)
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
                .listRowBackground(Color.clear)
                .listRowSeparatorTint(QuietTheme.separator)
        } header: {
            Text(title)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(QuietTheme.textSecondary)
        }
    }

    @ViewBuilder
    private func row(_ row: QuietActivity.Row) -> some View {
        if let chatID = row.chatID {
            Button {
                dismiss()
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

/// One thing to allow or not, answered where it is read.
struct QuietApprovalRow: View {
    let approval: QuietActivity.Approval

    @EnvironmentObject private var appState: AppState
    @State private var isSending = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(verbatim: approval.title).font(.body)
            if !approval.command.isEmpty {
                ScrollView {
                    Text(verbatim: approval.command)
                        .font(.footnote.monospaced())
                        .foregroundStyle(QuietTheme.textSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }
                .frame(maxHeight: 160)
                .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 10) {
                if approval.canDeny {
                    Button { answer(allow: false) } label: {
                        Text("Don't allow")
                            .foregroundStyle(QuietTheme.textPrimary)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .tint(QuietTheme.textSecondary)
                }
                if approval.canAllow {
                    Button { answer(allow: true) } label: {
                        Text("Allow")
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .opacity(isSending || approval.isSending ? 0 : 1)
                            .overlay { if isSending || approval.isSending { ProgressView() } }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(QuietTheme.accent)
                }
            }
            .buttonBorderShape(.capsule)
            .controlSize(.large)
            .disabled(isSending || approval.isSending)
            if let error = approval.error, !error.isEmpty {
                Text(verbatim: error)
                    .font(.footnote)
                    .foregroundStyle(QuietTheme.textSecondary)
            }
        }
    }

    private func answer(allow: Bool) {
        isSending = true
        Task {
            await appState.quietAnswer(approval, allow: allow)
            isSending = false
        }
    }
}
