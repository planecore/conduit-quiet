import SwiftUI

/// What the agent keeps at, and how each of them is going.
struct QuietGoalsPage: View {
    /// The checkbox's or chevron's column, which grows with the text.
    @ScaledMetric(relativeTo: .headline) private var scaledLeadingSize: CGFloat = 32
    private var leadingSize: CGFloat { min(scaledLeadingSize, 44) }
    /// Every mark is centered in one column, and all the words start after it.
    @ScaledMetric(relativeTo: .headline) private var scaledMark: CGFloat = 22
    private var markSize: CGFloat { min(scaledMark, 36) }
    private var wordsStart: CGFloat { markSize + 12 }

    @Binding var showsAll: Bool
    let start: (QuietGoalTopic) -> Void
    let showChat: () -> Void

    private var appState: AppState { .quiet }
    @State private var seen: Facts?
    private var facts: Facts { seen ?? Facts(appState) }

    /// What the page reads of AppState (`quietReads`).
    private struct Facts: Equatable {
        let goals: [QuietGoal]
        let failed: Bool
        let page: String
        let isConnected: Bool

        @MainActor init(_ appState: AppState) {
            goals = appState.quietGoals
            failed = appState.quietJobsFailed
            page = appState.quietPageKey
            isConnected = appState.isConnected
        }
    }
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var kept: Set<String> = []
    @State private var expanded: Set<String> = []
    @State private var busy: Set<String> = []
    @State private var opened: QuietGoal?
    @State private var pendingDeletion: CronJob?
    @State private var hasLoaded = false
    @State private var failed = false

    var body: some View {
        let goals = facts.goals
        let shown = QuietGoal.shown(goals, kept: kept, showsAll: showsAll)
        QuietPageList(title: "Goals") {
            if !goals.isEmpty {
                if shown.rows.contains(where: { !$0.isTicked || kept.contains($0.id) }) {
                    tracking.quietRow(top: 6, bottom: 14)
                } else {
                    // Only finished ones: nothing is being tracked.
                    Text("Nothing in progress right now.")
                        .font(.subheadline)
                        .foregroundStyle(QuietTheme.textSecondary)
                        .quietRow(top: 2, bottom: 10)
                }
                ForEach(shown.rows) { goal in
                    row(goal).quietRow(bottom: 20)
                    if expanded.contains(goal.id) {
                        ForEach(goal.steps) { step($0).quietRow(bottom: 18) }
                    }
                }
                if shown.hidden > 0 {
                    Button { withAnimation(QuietTheme.motion(reduceMotion: reduceMotion)) { showsAll = true } } label: {
                        Label(shown.rows.isEmpty ? "Show \(shown.hidden) finished" : "Show \(shown.hidden) more",
                              systemImage: shown.rows.isEmpty ? "checkmark.circle" : "circle.grid.3x3")
                            .font(.subheadline)
                            .foregroundStyle(QuietTheme.textSecondary)
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .quietRow()
                }
            } else if facts.failed {
                ContentUnavailableView {
                    Label("Couldn't get your goals", systemImage: "wifi.exclamationmark")
                } actions: {
                    Button("Try again") { Task { await load() } }
                }
                .quietRow(top: 24)
            } else if hasLoaded {
                ContentUnavailableView {
                    Label("No goals yet", systemImage: "checkmark.square")
                } description: {
                    Text("Pick something below, and I'll keep at it with you.")
                }
                .quietRow(top: 8)
            } else if facts.isConnected {
                // Being read: the page was its heading alone until then.
                ProgressView().frame(maxWidth: .infinity).quietRow(top: 32)
            } else {
                ContentUnavailableView {
                    Label("Couldn't get your goals", systemImage: "wifi.exclamationmark")
                } description: {
                    Text("Can't reach Hermes")
                }
                .quietRow(top: 24)
            }
            if hasLoaded || !goals.isEmpty { newGoal }
        }
        .refreshable { await load() }
        .quietReads($seen, Facts.init)
        .task(id: facts.page) { await load() }
        .sheet(item: $opened) { goal in
            QuietGoalDetail(appState: appState, kept: goal, openChat: {
                opened = nil
                open($0)
            })
        }
        .confirmationDialog(
            "Delete this goal?",
            isPresented: Binding(get: { pendingDeletion != nil }, set: { if !$0 { pendingDeletion = nil } }),
            titleVisibility: .visible, presenting: pendingDeletion
        ) { job in
            Button("Delete", role: .destructive) { Task { failed = await !appState.deleteCronJob(job) } }
        } message: { job in
            Text("“\(job.displayName)” stops for good. Its past runs stay in Hermes.")
        }
        .alert("Couldn't do that", isPresented: $failed) {} message: { Text("Check your connection and try again.") }
    }

    private func load() async {
        await appState.quietLoadGoals()
        if !Task.isCancelled, appState.isConnected { hasLoaded = true }
    }

    private var tracking: some View {
        HStack(spacing: 0) {
            Circle()
                .fill(QuietTheme.positive.opacity(0.2))
                .frame(width: 22, height: 22)
                .overlay { Circle().fill(QuietTheme.positive).frame(width: 9, height: 9) }
                .frame(width: markSize)
                .frame(width: wordsStart, alignment: .leading)
                .accessibilityHidden(true)
            Text("Tracking")
                .font(.headline)
                .foregroundStyle(contrast == .increased ? QuietTheme.textPrimary : QuietTheme.positive)
        }
        .accessibilityAddTraits(.isHeader)
    }

    // MARK: Rows

    private func row(_ goal: QuietGoal) -> some View {
        HStack(alignment: .top, spacing: 0) {
            if goal.steps.isEmpty { box(goal) } else { disclosure(goal) }
            Button { opened = goal } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: goal.title)
                        .font(.headline)
                        .foregroundStyle(goal.isTicked ? QuietTheme.textSecondary : QuietTheme.textPrimary)
                        .quietNaturalSide(of: goal.title)
                    Text(verbatim: goal.status)
                        .font(.subheadline)
                        .foregroundStyle(QuietTheme.textSecondary)
                        .lineLimit(2)
                        .quietNaturalSide(of: goal.status, under: goal.title)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Menu { QuietMenuItems { actions(goal) } } label: {
                Image(systemName: "ellipsis")
                    .rotationEffect(.degrees(90))
                    .foregroundStyle(QuietTheme.textSecondary)
                    // The dots stand at the end of the row, not their box.
                    .frame(width: 4)
                    .frame(width: 32, height: leadingSize, alignment: .trailing)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(Text("More for \(goal.title)"))
        }
    }

    private func box(_ goal: QuietGoal) -> some View {
        Button { toggle(goal) } label: {
            QuietCheckbox(isOn: goal.isTicked)
                .opacity(busy.contains(goal.id) || !goal.canTick ? 0.5 : 1)
                .frame(width: wordsStart, height: leadingSize, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!goal.canTick || !busy.isEmpty)
        .accessibilityLabel(goal.isTicked ? Text("Take up \(goal.title) again") : Text("Tick off \(goal.title)"))
        .accessibilityAddTraits(goal.isTicked ? .isSelected : [])
    }

    private func disclosure(_ goal: QuietGoal) -> some View {
        let isOpen = expanded.contains(goal.id)
        return Button {
            withAnimation(QuietTheme.motion(reduceMotion: reduceMotion)) {
                if isOpen { expanded.remove(goal.id) } else { expanded.insert(goal.id) }
            }
        } label: {
            Image(systemName: "chevron.forward")
                .font(.body.weight(.medium))
                .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                .foregroundStyle(QuietTheme.textSecondary)
                .rotationEffect(.degrees(isOpen ? 90 : 0))
                .frame(width: markSize)
                .frame(width: wordsStart, height: leadingSize, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isOpen ? Text("Hide steps") : Text("Show steps"))
    }

    private func step(_ step: QuietGoal.Step) -> some View {
        HStack(alignment: .top, spacing: 12) {
            QuietCheckbox(isOn: step.isDone)
            Text(verbatim: step.text)
                .font(.subheadline)
                .foregroundStyle(step.isDone ? QuietTheme.textSecondary : QuietTheme.textPrimary)
                .quietNaturalSide(of: step.text)
        }
        .padding(.leading, wordsStart)
        .accessibilityElement(children: .combine)
        .accessibilityValue(step.isDone ? Text("Done") : Text(verbatim: ""))
    }

    @ViewBuilder
    private func actions(_ goal: QuietGoal) -> some View {
        QuietGoalActions(appState: appState, goal: goal, toggle: { toggle(goal) }, run: { run(goal) }, openChat: {
            if let chat = goal.chat { open(chat) }
        }, delete: {
            if case .job(let job) = goal.origin { pendingDeletion = job }
        })
    }

    // MARK: Create a goal

    @ViewBuilder
    private var newGoal: some View {
        VStack(alignment: .leading, spacing: 0) {
            QuietHairline()
            Text("Create a goal")
                .font(.title2.bold())
                .padding(.top, 20)
                .padding(.bottom, 6)
                .accessibilityAddTraits(.isHeader)
        }
        .quietRow(top: 12)
        if QuietMac.isMac {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 12)], spacing: 12) {
                ForEach(QuietGoalTopic.allCases) { topic in
                    Button { start(topic) } label: {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(verbatim: topic.emoji).font(.system(size: 28)).accessibilityHidden(true)
                            Text(verbatim: topic.title).font(.headline)
                        }
                        .quietMacCard(topic.cover.opacity(0.75))
                    }
                    .buttonStyle(.plain)
                }
            }
            .quietRow(top: 4, bottom: 20)
        } else {
            ForEach(QuietGoalTopic.allCases) { topic in
                Button { start(topic) } label: {
                    HStack(spacing: 0) {
                        Text(verbatim: topic.emoji)
                            .font(.title3)
                            .fixedSize()
                            .frame(width: markSize)
                            .frame(width: wordsStart, alignment: .leading)
                            .accessibilityHidden(true)
                        Text(verbatim: topic.title).font(.body)
                        Spacer(minLength: 0)
                    }
                    .frame(minHeight: 48)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .quietRow()
            }
        }
    }

    // MARK: Doing

    private func toggle(_ goal: QuietGoal) {
        guard busy.isEmpty else { return }
        Haptics.selection()
        busy.insert(goal.id)
        kept.insert(goal.id)
        Task {
            if await !appState.quietToggle(goal) { failed = true }
            busy.remove(goal.id)
        }
    }

    private func run(_ goal: QuietGoal) {
        // One run for one tap: each is a turn of the bot's, and a second
        // tap while the first was on its way started a second.
        guard case .job(let job) = goal.origin, busy.isEmpty else { return }
        busy.insert(goal.id)
        Task {
            failed = await !appState.performCronAction(.trigger, for: job)
            busy.remove(goal.id)
        }
    }

    private func open(_ chat: String) {
        guard !chat.isEmpty else { return }
        QuietChatTrail.shared.willOpen(in: appState)
        appState.openWorkstream(session: chat, profile: appState.activeProfile)
        showChat()
    }
}

struct QuietCheckbox: View {
    let isOn: Bool

    @ScaledMetric(relativeTo: .headline) private var scaledSize: CGFloat = 22
    private var size: CGFloat { min(scaledSize, 36) }

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
            .strokeBorder(QuietTheme.textSecondary.opacity(isOn ? 0 : 0.6), lineWidth: 1.5)
            .background {
                if isOn {
                    RoundedRectangle(cornerRadius: size * 0.28, style: .continuous).fill(QuietTheme.positive)
                }
            }
            .overlay {
                if isOn {
                    Image(systemName: "checkmark").font(.system(size: size * 0.55, weight: .bold)).foregroundStyle(.white)
                }
            }
            .frame(width: size, height: size)
    }
}

/// The one menu a goal has, in its row and on its page.
struct QuietGoalActions: View {
    let appState: AppState
    let goal: QuietGoal
    let toggle: () -> Void
    let run: () -> Void
    let openChat: () -> Void
    let delete: () -> Void

    var body: some View {
        switch goal.origin {
        case .job(let job):
            if job.isActive { Button("Run now", systemImage: "play", action: run) }
            if !job.isFinished {
                Button(job.isActive ? "Pause" : "Resume", systemImage: job.isActive ? "pause" : "arrow.clockwise",
                       action: toggle)
            }
            let isBackground = QuietBackgroundJob.holds(job)
            Button(isBackground ? "Show in Goals" : "Remove from Goals",
                   systemImage: isBackground ? "checkmark.square" : "minus.square") {
                appState.quietMove(job, toBackground: !isBackground)
            }
            // A place rule goes with its place: the agent, or Settings > Location, removes both.
            if QuietBackgroundJob.placeRule(job) == nil {
                Button("Delete", systemImage: "trash", role: .destructive, action: delete).tint(.red)
            }
        case .work(let item):
            if !item.sessionID.isEmpty { Button("Open chat", systemImage: "bubble", action: openChat) }
            if goal.canTick {
                Button(goal.isTicked ? "Take up again" : "Mark as done",
                       systemImage: goal.isTicked ? "arrow.uturn.backward" : "checkmark", action: toggle)
            }
        case .chat(let chatGoal):
            Button("Open chat", systemImage: "bubble", action: openChat)
            Button("Remove from Goals", systemImage: "minus.square") { appState.quietForget(chatGoal) }
        }
    }
}

/// A goal by itself: how it goes, and what each run came to.
struct QuietGoalDetail: View {
    // On a Mac the goal sheet can open without the presenting view's environment.
    @ObservedObject var appState: AppState
    let kept: QuietGoal
    let openChat: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var asksDelete = false
    @State private var hasBar = false
    @State private var failed = false
    @State private var isRunning = false

    private var goal: QuietGoal {
        (appState.quietGoals + appState.quietBackgroundJobs).first { $0.id == kept.id } ?? kept
    }

    private var isBackground: Bool {
        if case .job(let job) = goal.origin { QuietBackgroundJob.holds(job) } else { false }
    }

    var body: some View {
        let goal = goal
        NavigationStack {
            List {
                VStack(alignment: .leading, spacing: 8) {
                    Text(verbatim: goal.title).font(.title2.bold()).quietNaturalSide(of: goal.title)
                    Text(verbatim: goal.status)
                        .foregroundStyle(QuietTheme.textSecondary)
                        .quietNaturalSide(of: goal.status, under: goal.title)
                }
                .quietRow(bottom: 20)
                switch goal.origin {
                case .job(let job): details(job)
                case .work(let item): details(item, goal: goal)
                case .chat: steps(of: goal)
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .environment(\.defaultMinListRowHeight, 1)
            .quietSheetMargins()
            .background(QuietTheme.background)
            .onGeometryChange(for: Bool.self) { $0.safeAreaInsets.top > 30 } action: { hasBar = $0 }
            .quietSheetToolbar {
                // Last in a bar, first in a Duo's strip: always at the corner.
                if !hasBar {
                    ToolbarItem(placement: .topBarTrailing) { QuietDoneButton { dismiss() } }
                    if #available(iOS 26, *) { ToolbarSpacer(.fixed, placement: .topBarTrailing) }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu("More", systemImage: "ellipsis") {
                        QuietMenuItems {
                            QuietGoalActions(appState: appState, goal: goal, toggle: toggle, run: run, openChat: {
                                if let chat = goal.chat { openChat(chat) }
                            }, delete: { asksDelete = true })
                        }
                    }
                }
                if hasBar {
                    if #available(iOS 26, *) { ToolbarSpacer(.fixed, placement: .topBarTrailing) }
                    ToolbarItem(placement: .topBarTrailing) { QuietDoneButton { dismiss() } }
                }
            }
        }
        .foregroundStyle(QuietTheme.textPrimary)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .task { if case .job(let job) = goal.origin { await appState.loadCronRuns(for: job) } }
        .confirmationDialog(isBackground ? "Delete this job?" : "Delete this goal?",
                            isPresented: $asksDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                guard case .job(let job) = self.goal.origin else { return }
                Task { if await appState.deleteCronJob(job) { dismiss() } else { failed = true } }
            }
        } message: {
            Text("“\(goal.title)” stops for good. Its past runs stay in Hermes.")
        }
        .alert("Couldn't do that", isPresented: $failed) {} message: { Text("Check your connection and try again.") }
    }

    private func toggle() { Task { failed = await !appState.quietToggle(goal) } }

    private func run() {
        guard case .job(let job) = goal.origin, !isRunning else { return }
        isRunning = true
        Task {
            failed = await !appState.performCronAction(.trigger, for: job)
            isRunning = false
        }
    }

    @ViewBuilder
    private func details(_ job: CronJob) -> some View {
        // A place rule's schedule never comes; its line says what it waits for.
        if QuietBackgroundJob.placeRule(job) == nil,
           let when = CronScheduleText.describe(job, zoneLabel: nil) ?? job.scheduleDisplay {
            label("When", Text(verbatim: when))
        }
        if let prompt = job.prompt, !prompt.isEmpty {
            label("What I do", Text(verbatim: prompt), side: prompt)
        }
        Text("History").font(.headline).quietRow(top: 8, bottom: 10).accessibilityAddTraits(.isHeader)
        if appState.cronRunsJobID == job.id, appState.cronRunsLoaded {
            if appState.cronRuns.isEmpty {
                Text("Nothing yet.").foregroundStyle(QuietTheme.textSecondary).quietRow()
            }
            ForEach(appState.cronRuns) { timeline($0) }
        } else if appState.cronRunsFailure != nil {
            Text("Couldn't get the history.").foregroundStyle(QuietTheme.textSecondary).quietRow()
        }
    }

    private func timeline(_ run: CronRun) -> some View {
        // A script's run has no chat behind it.
        let opens = run.source != "cron_output"
        return Button { if opens { openChat(run.id) } } label: {
            HStack(alignment: .top, spacing: 14) {
                Circle().fill(QuietTheme.textSecondary.opacity(0.5)).frame(width: 8, height: 8).padding(.top, 6)
                VStack(alignment: .leading, spacing: 2) {
                    if let started = run.startedAt {
                        Text(Date(timeIntervalSince1970: TimeInterval(started)),
                             format: .dateTime.weekday().day().month().hour().minute())
                            .font(.subheadline.weight(.medium))
                    }
                    if let words = run.preview ?? run.title, !words.isEmpty {
                        Text(verbatim: words)
                            .font(.subheadline)
                            .foregroundStyle(QuietTheme.textSecondary)
                            .lineLimit(3)
                            .quietNaturalSide(of: words)
                    }
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!opens)
        .quietRow(bottom: 16)
    }

    @ViewBuilder
    private func details(_ item: BotWorkItem, goal: QuietGoal) -> some View {
        if !item.goal.isEmpty, item.goal != goal.title { label("Goal", Text(verbatim: item.goal), side: item.goal) }
        steps(of: goal)
        if !item.result.isEmpty { label("Result", Text(verbatim: item.result), side: item.result) }
    }

    private func steps(of goal: QuietGoal) -> some View {
        ForEach(goal.steps) { step in
            HStack(alignment: .top, spacing: 12) {
                QuietCheckbox(isOn: step.isDone)
                Text(verbatim: step.text).quietNaturalSide(of: step.text)
            }
            .accessibilityElement(children: .combine)
            .accessibilityValue(step.isDone ? Text("Done") : Text(verbatim: ""))
            .quietRow(bottom: 18)
        }
    }

    private func label(_ title: LocalizedStringKey, _ value: Text, side: String = "") -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.footnote.weight(.semibold)).foregroundStyle(QuietTheme.textSecondary)
            value.font(.body).lineLimit(8).quietNaturalSide(of: side)
        }
        .quietRow(bottom: 18)
    }
}

/// The same page while it shows as much: its actions are the shell's own,
/// made anew each time the shell is drawn, and do the same thing.
extension QuietGoalsPage: @MainActor Equatable {
    static func == (old: QuietGoalsPage, new: QuietGoalsPage) -> Bool { old.showsAll == new.showsAll }
}
