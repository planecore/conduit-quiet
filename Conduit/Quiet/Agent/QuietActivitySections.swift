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
    let read: (QuietJobAnswer) -> Void

    @EnvironmentObject private var appState: AppState
    @ObservedObject private var news = QuietNews.shared
    @State private var showsBackground = false

    var body: some View {
        let activity = appState.quietActivity
        switch part {
        case .needsYou:
            needsYou(activity)
            answers("New answers", activity.newAnswers, isNew: true)
        case .rest:
            now(activity)
            answers("Answers", activity.answers, isNew: false)
            if !activity.next.isEmpty {
                section("Next") { ForEach(activity.next) { row($0) } }
            }
            if !activity.done.isEmpty {
                section("Done") { ForEach(activity.done) { row($0) } }
            }
            background(activity.background)
            QuietWaitingMessages(store: appState.authorityQueue, appState: appState)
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

    /// What scheduled jobs wrote, each to read where it is.
    @ViewBuilder
    private func answers(_ title: LocalizedStringKey, _ answers: [QuietJobAnswer], isNew: Bool) -> some View {
        if !answers.isEmpty {
            section(title) {
                ForEach(answers) { answer in
                    Button { read(answer) } label: {
                        rowLabel(title: answer.title ?? String(localized: "Scheduled job"), detail: detail(answer),
                                 opens: true, isNew: isNew)
                    }
                }
            }
        }
    }

    private func detail(_ answer: QuietJobAnswer) -> String? {
        if let opening = answer.opening?.trimmingCharacters(in: .whitespacesAndNewlines), !opening.isEmpty { return opening }
        return answer.date.map { CronScheduleText.runTimeText($0) }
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

    /// The jobs on a schedule, folded until asked for.
    @ViewBuilder
    private func background(_ jobs: [QuietGoal]) -> some View {
        if !jobs.isEmpty {
            DisclosureGroup(isExpanded: $showsBackground) {
                ForEach(jobs) { job in
                    Button { opened = job } label: { rowLabel(title: job.title, detail: job.status, opens: true) }
                }
            } label: {
                HStack {
                    Text("Scheduled").font(.body)
                    Spacer(minLength: 0)
                    Text(jobs.count, format: .number).foregroundStyle(QuietTheme.textSecondary)
                }
                // The Mac's arrow stands right against it.
                .padding(.leading, QuietMac.isMac ? 8 : 0)
                .accessibilityElement(children: .combine)
            }
            .tint(QuietTheme.textSecondary)
        }
    }

    // MARK: Rows

    private func section(_ title: LocalizedStringKey, @ViewBuilder content: () -> some View) -> some View {
        Section(title) { content().buttonStyle(.plain) }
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

    private func rowLabel(title: String, detail: String?, opens: Bool, isNew: Bool = false) -> some View {
        HStack(spacing: 12) {
            if isNew {
                Circle().fill(QuietTheme.accent).frame(width: 8, height: 8).accessibilityLabel(Text("Unread"))
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: QuietJobName.readable(title)).font(QuietMac.isMac ? .headline : .body)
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
        .padding(.vertical, QuietMac.isMac ? 6 : 0)
        .contentShape(Rectangle())
    }
}

/// Upstream's list of messages still to be sent, and no row without any.
private struct QuietWaitingMessages: View {
    @ObservedObject var store: AuthorityQueueStore
    let appState: AppState

    var body: some View {
        if !store.isEmpty {
            AuthorityQueueDock(store: store, appState: appState, openChatID: appState.activeSessionId)
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
        }
    }
}
