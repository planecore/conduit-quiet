import QuickLook
import SwiftUI

/// An email the agent wrote, in the chat: all of it, and the only place it
/// can be sent from.
struct QuietMailCard: View {
    let message: ChatMessage
    let row: QuietMailRow

    @Environment(\.chatRowsKeptChat) private var keptChat

    var body: some View { QuietMailCardView(message: message, row: row, keptChat: keptChat) }
}

private struct QuietMailCardView: View {
    let message: ChatMessage
    let row: QuietMailRow
    /// The chat it is drawn in, when that isn't the open one. Its draft is
    /// read there, and what becomes of it is told there.
    let keptChat: BackgroundChat?

    @Environment(\.chatRowActions) private var rowActions
    @Environment(\.chatRowState) private var rowState
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var outbox = QuietMailOutbox.shared
    @ObservedObject private var identity = QuietMailIdentity.shared
    @ObservedObject private var model: QuietMailCardModel
    @State private var edits = false
    @State private var setsUp = false
    @State private var asksAgain = false

    init(message: ChatMessage, row: QuietMailRow, keptChat: BackgroundChat?) {
        self.message = message
        self.row = row
        self.keptChat = keptChat
        let key: String = switch row {
        case .draft(let id): id
        case .newest: message.id
        }
        _model = ObservedObject(wrappedValue: QuietMailCardModel.of(key, besideOpenChat: keptChat != nil))
    }

    private var host: QuietMailHost? { rowActions?.appState.quietMailHost(in: keptChat) }

    private var standing: QuietMailStanding? {
        model.shown.map {
            .of($0, record: outbox.records[$0.id], isBusy: outbox.busy.contains($0.id), device: outbox.device)
        }
    }

    var body: some View {
        QuietAgentRow {
            VStack(alignment: .leading, spacing: 14) {
                if let draft = model.shown, let standing {
                    card(draft, standing)
                } else if model.failure == .gone, let time = outbox.sentHere(row) {
                    Label(Self.sent(time, here: true), systemImage: "checkmark")
                        .font(.subheadline)
                        .foregroundStyle(QuietTheme.textSecondary)
                } else if let failure = model.failure {
                    unavailable(failure)
                } else if let preview = QuietMailRow.preview(message.tool) {
                    QuietMailPaper(draft: preview, sender: identity.sender, senders: [], known: nil, files: [:], showsAll: .constant(false)) {}
                    QuietAnswerButtons {
                        Button("Edit") {}.buttonStyle(QuietAnswerButtonStyle())
                    } main: {
                        Button("Send") {}.buttonStyle(QuietAnswerButtonStyle(kind: .primary))
                    }
                    .disabled(true)
                } else {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 120)
                }
            }
            .frame(maxWidth: QuietBubbleMetrics.cardWidth, alignment: .leading)
            // As tall as its words: a row a moment behind would cut them short.
            .fixedSize(horizontal: false, vertical: true)
        }
        .animation(QuietTheme.motion(reduceMotion: reduceMotion), value: standing)
        .task(id: "\(message.id) \(scenePhase == .active) \(rowState.isBusy)") {
            // The chat's own from here on: another may be open by the next one.
            guard scenePhase == .active, let host else { return }
            await load(from: host)
            // Another device has the turn: it ends there, and shows here.
            while standing == .sendingElsewhere, (try? await Task.sleep(for: .seconds(10))) != nil { await load(from: host) }
        }
        .sheet(isPresented: $edits) {
            if let draft = model.shown, let host {
                QuietMailEditor(draft: draft, host: host) { saved in Task { await model.edited(saved, from: host) } }
            }
        }
        .sheet(isPresented: $setsUp) { QuietMailSettingsSheet() }
    }

    @ViewBuilder
    private func card(_ draft: QuietMailDraft, _ standing: QuietMailStanding) -> some View {
        switch standing {
        case .waiting, .sending, .sendingElsewhere:
            paper(draft)
            notes(draft)
            if standing == .sendingElsewhere {
                Label("It's being sent from another of your devices.", systemImage: "arrow.up.circle")
                    .font(.footnote).foregroundStyle(QuietTheme.textSecondary)
            } else {
                answers(draft, isSending: standing == .sending)
            }
        case .sent(let time, let here):
            QuietReceipt(
                symbol: "checkmark", title: Self.sent(time, here: here),
                detail: Self.summary(draft), isOpen: model.isOpen
            ) { toggle() }
            if here, outbox.records[draft.id]?.isKept == false {
                note("It went out, but couldn't be added to your Sent folder.")
            }
            if model.isOpen { paper(draft) }
        case .declined:
            QuietReceipt(
                symbol: "xmark", title: String(localized: "Not sent"), detail: Self.summary(draft), isOpen: model.isOpen
            ) { toggle() }
            if model.isOpen {
                paper(draft)
                notes(draft)
                answers(draft, isSending: false)
            }
        case .uncertain:
            Label("This may have been sent.", systemImage: "questionmark.circle").font(.headline)
            note("The connection was lost at the very end, so nobody knows. Look in your Sent folder, or ask them, before you send it again.")
            paper(draft)
            notes(draft)
            QuietAnswerButtons {
                if let letter = model.letter(from: identity.sender) {
                    Button("Send again…") { asksAgain = true }
                        .buttonStyle(QuietAnswerButtonStyle())
                        .confirmationDialog("Send it again?", isPresented: $asksAgain, titleVisibility: .visible) {
                            Button("Send again") { send(letter, again: true) }
                        } message: {
                            Text("They may get it twice.")
                        }
                }
            } main: {
                Button("It did arrive") { arrived(draft) }
                    .buttonStyle(QuietAnswerButtonStyle())
            }
            .disabled(outbox.busy.contains(draft.id))
        }
    }

    private func paper(_ draft: QuietMailDraft) -> some View {
        // A sent one is a record: nothing to pick, or to be warned of, any more.
        let isSent = if case .sent = standing { true } else { false }
        return QuietMailPaper(
            draft: draft, sender: isSent ? nil : identity.sender, senders: isSent ? [] : identity.senders,
            known: isSent ? nil : outbox.known, files: model.files,
            // While it can be answered, the big button asks for the rest.
            showsAll: $model.showsAll, offersAll: standing != .waiting && standing != .declined || identity.isMissing
        ) { toggled { model.showsAll = true } }
    }

    /// What to know before Send.
    @ViewBuilder
    private func notes(_ draft: QuietMailDraft) -> some View {
        if !draft.unreadable.isEmpty {
            note("This can't be sent until you put right who it goes to: \(draft.unreadable.map(\.text).joined(separator: ", "))", isSerious: true)
        }
        if let begun = draft.begun { note(verbatim: begun.words, isSerious: false) }
        if draft.hidden > 0 {
            note("There were \(draft.hidden) characters in it that don't show. They were taken out.")
        }
        if let id = draft.answered?.messageID, id.count > 150 {
            // The bot says what it is, and it goes along.
            note("The id of the email this answers goes along, and is unusually long. Open what it answers to see it.")
        }
        if QuietMailText.hasLongGap(draft.content.body) {
            note("There is a long empty stretch in the text, with more under it.")
        }
        if model.newer != nil {
            VStack(alignment: .leading, spacing: 10) {
                note("This draft was changed since. What you see here can't be sent any more.")
                Button("Show the new version") {
                    guard let host else { return }
                    Task { await model.showNewer(from: host) }
                }
                .buttonStyle(QuietAnswerButtonStyle())
            }
        }
        if model.filesFailed {
            Button("A file couldn't be fetched. Try again") {
                guard let host else { return }
                Task { await model.fetchFiles(from: host) }
            }
            .font(.footnote)
            .frame(minHeight: 32)
        }
        if let problem = outbox.problems[draft.id] {
            note(verbatim: problem.words, isSerious: problem != .notConfirmed)
        } else if model.failure != nil {
            note("Your Hermes can't be reached right now.")
        }
    }

    @ViewBuilder
    private func answers(_ draft: QuietMailDraft, isSending: Bool) -> some View {
        if model.newer == nil {
            let isLong = QuietMailPaper.isLong(draft.content) && !model.showsAll
            QuietAnswerButtons {
                if standing != .declined {
                    Button("Don't send") {
                        guard let host else { return }
                        let chat = chat
                        Haptics.selection()
                        rowDisclosure?.willToggle(nil, row: message.id, to: false)
                        Task {
                            await outbox.decline(draft, in: chat, through: host)
                            await load(from: host)
                        }
                    }
                    .buttonStyle(QuietAnswerButtonStyle())
                }
                Button("Edit") { edits = true }
                    .buttonStyle(QuietAnswerButtonStyle())
            } main: {
                if identity.isMissing {
                    Button("Set up Mail") { setsUp = true }
                        .buttonStyle(QuietAnswerButtonStyle(kind: .primary))
                } else if isLong {
                    // All of it is read before any of it is sent.
                    Button("Show all") { toggled { model.showsAll = true } }
                        .buttonStyle(QuietAnswerButtonStyle(kind: .primary))
                } else {
                    // The letter of this very drawing: what is on the screen
                    // as the finger comes down is what goes.
                    let letter = model.letter(from: identity.sender)
                    Button("Send") { if let letter, model.canBeSeen() { send(letter) } }
                        .buttonStyle(QuietAnswerButtonStyle(kind: .primary, isSending: isSending))
                        .disabled(letter == nil)
                        .accessibilityLabel(isSending ? Text("Sending") : Text("Send"))
                }
            }
            .disabled(isSending || outbox.busy.contains(draft.id))
        }
    }

    @Environment(\.chatRowDisclosure) private var rowDisclosure

    private func unavailable(_ failure: QuietMailHostFailure) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            switch failure {
            case .gone: Label("This email draft is no longer on your Hermes.", systemImage: "envelope")
            case .elsewhere: Label("This email draft belongs to another chat. Open that chat to read or send it.", systemImage: "envelope")
            case .noPlugin: Label("Your Hermes' dashboard doesn't have the mail plugin, so this draft can't be shown. Settings > Mail says what to do.", systemImage: "envelope")
            default:
                Label("This email draft can't be reached right now.", systemImage: "envelope")
                Button("Try again") { if let host { Task { await load(from: host) } } }.buttonStyle(QuietAnswerButtonStyle())
            }
        }
        .font(.subheadline)
        .foregroundStyle(QuietTheme.textSecondary)
    }

    private func note(_ words: LocalizedStringKey, isSerious: Bool = false) -> some View {
        QuietMailNote(text: Text(words), isSerious: isSerious)
    }

    private func note(verbatim words: String, isSerious: Bool) -> some View {
        QuietMailNote(text: Text(verbatim: words), isSerious: isSerious)
    }

    private func toggle() { toggled { model.isOpen.toggle() } }

    private func toggled(_ change: () -> Void) {
        rowDisclosure?.willToggle(nil, row: message.id, to: true)
        change()
    }

    /// The chat this card is in, as its words to the agent are kept for it.
    private func arrived(_ draft: QuietMailDraft) {
        guard let host else { return }
        let chat = chat
        Haptics.selection()
        rowDisclosure?.willToggle(nil, row: message.id, to: false)
        Task {
            await outbox.arrived(draft, in: chat, through: host)
            await load(from: host)
        }
    }

    private var chat: String? { rowActions?.appState.quietMailChat(in: keptChat) }

    private func load(from host: QuietMailHost) async {
        await model.load(row, row: message.id, from: host)
    }

    private func send(_ letter: QuietMailLetter, again: Bool = false) {
        // Both as they are at the tap: another chat may be open when it ends.
        guard let host else { return }
        let chat = chat
        Haptics.selection()
        // Its own task: leaving the chat doesn't stop it half way.
        Task {
            await outbox.send(letter, in: chat, through: host, again: again)
            if outbox.records[letter.draft]?.stage == .sent { Haptics.success() } else if outbox.problems[letter.draft] != nil { Haptics.error() }
            await load(from: host)
        }
    }

    private static func sent(_ time: Date?, here: Bool) -> String {
        let when = time.map { $0.formatted(date: Calendar.current.isDateInToday($0) ? .omitted : .abbreviated, time: .shortened) } ?? ""
        if here { return String(localized: "Sent \(when)") }
        return String(localized: "Sent from another device \(when)")
    }

    private static func summary(_ draft: QuietMailDraft) -> String {
        let people = draft.content.everyone.map { $0.name.isEmpty ? $0.address : $0.name }.formatted(.list(type: .and))
        return [draft.content.subject, people].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

struct QuietMailNote: View {
    let text: Text
    var isSerious = false

    var body: some View {
        Label { text } icon: {
            Image(systemName: isSerious ? "exclamationmark.triangle" : "info.circle").accessibilityHidden(true)
        }
        .font(.footnote)
        .foregroundStyle(isSerious ? QuietTheme.negative : QuietTheme.textSecondary)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// The email itself: who it is from and goes to, in full, and every word.
struct QuietMailPaper: View {
    let draft: QuietMailDraft
    let sender: QuietMailAddress?
    let senders: [QuietMailAddress]
    /// Addresses written to before; nil says nothing about them.
    let known: Set<String>?
    let files: [Int: Data]
    @Binding var showsAll: Bool
    var offersAll = true
    let showAll: () -> Void

    @State private var previewed: URL?

    private static let foldedLines = 12
    private static let foldedPeople = 4

    /// More than a card shows at once, of the text or of who it goes to.
    static func isLong(_ content: QuietMailContent) -> Bool {
        isLong(content.body) || [content.to, content.cc, content.bcc].contains { folds($0) }
    }

    private static func folds(_ people: [QuietMailAddress]) -> Bool { people.count > foldedPeople + 2 }

    static func isLong(_ body: String) -> Bool {
        body.count > 900 || body.reduce(0, { $0 + ($1.isNewline ? 1 : 0) }) > 16
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let answered = draft.answered { QuietMailAnsweredView(answered: answered) }
            VStack(alignment: .leading, spacing: 8) {
                if senders.count > 1 { from } else if let sender { line("From") { address(sender, warnings: []) } }
                people("To", draft.content.to)
                people("Cc", draft.content.cc)
                people("Bcc", draft.content.bcc)
            }
            QuietHairline()
            Group {
                if draft.content.subject.isEmpty {
                    Text("No subject").foregroundStyle(QuietTheme.textSecondary)
                } else {
                    Text(verbatim: draft.content.subject).quietNaturalSide(of: draft.content.subject)
                }
            }
            .font(.headline)
            .accessibilityAddTraits(.isHeader)
            words
            if !draft.content.attachments.isEmpty {
                QuietHairline()
                ForEach(draft.content.attachments) { file in attachment(file) }
            }
        }
        .quickLookPreview($previewed)
    }

    @ViewBuilder
    private var words: some View {
        let text = draft.content.body
        if text.isEmpty {
            Text("No text").foregroundStyle(QuietTheme.textSecondary)
        } else if Self.isLong(text), !showsAll {
            paragraphs(text.components(separatedBy: "\n").prefix(Self.foldedLines).joined(separator: "\n"))
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxHeight: 260, alignment: .top)
                .clipped()
                .mask { LinearGradient(stops: [.init(color: .black, location: 0.7), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom) }
        } else {
            paragraphs(text)
        }
        if offersAll, !showsAll, Self.isLong(draft.content) {
            Button("Show all") { showAll() }
                .font(.subheadline.weight(.medium))
                .frame(minHeight: 32)
        }
    }

    /// Each line on the side it reads from, as it will arrive.
    private func paragraphs(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(text.components(separatedBy: "\n").enumerated()), id: \.offset) { _, line in
                Text(verbatim: line.isEmpty ? " " : line).quietNaturalSide(of: line)
            }
        }
        .textSelection(.enabled)
    }

    private var from: some View {
        line("From") {
            Menu {
                ForEach(senders, id: \.self) { one in
                    Button { QuietMailIdentity.shared.chosen = one } label: {
                        if one == sender { Label(one.address, systemImage: "checkmark") } else { Text(verbatim: one.address) }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(verbatim: sender?.address ?? "").multilineTextAlignment(.leading)
                    Image(systemName: "chevron.up.chevron.down").font(.caption2).accessibilityHidden(true)
                }
            }
            .tint(QuietTheme.textPrimary)
        }
    }

    @ViewBuilder
    private func people(_ title: LocalizedStringKey, _ list: [QuietMailAddress]) -> some View {
        if !list.isEmpty {
            let isFolded = Self.folds(list) && !showsAll
            line(title) {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(isFolded ? Array(list.prefix(Self.foldedPeople)) : list, id: \.self) { person in
                        address(person, warnings: known.map { QuietMailWarning.of(person, known: $0, answering: draft.answered) } ?? [])
                    }
                    if isFolded {
                        Text("and \(list.count - Self.foldedPeople) more").foregroundStyle(QuietTheme.textSecondary)
                    }
                }
            }
        }
    }

    private func line(_ title: LocalizedStringKey, @ViewBuilder _ content: () -> some View) -> some View {
        QuietMailLine(title: title, content: content())
    }

    private func address(_ person: QuietMailAddress, warnings: [QuietMailWarning]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if !person.name.isEmpty { Text(verbatim: person.name) }
            // Never cut: the end of an address is the part that matters.
            Text(verbatim: person.address)
                .foregroundStyle(person.name.isEmpty ? QuietTheme.textPrimary : QuietTheme.textSecondary)
                .environment(\.layoutDirection, .leftToRight)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(warnings, id: \.self) { warning in
                QuietMailNote(text: Text(verbatim: warning.words(for: person)), isSerious: warning.isSerious)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func attachment(_ file: QuietMailAttachment) -> some View {
        let data = files[file.index]
        return Button {
            guard let data else { return }
            // By its real name in a folder of its own, gone with the caches.
            let folder = URL.temporaryDirectory.appending(path: "QuietMail/\(file.sha256.prefix(16))", directoryHint: .isDirectory)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = folder.appending(path: file.name)
            guard (try? data.write(to: url, options: [.atomic, .completeFileProtection])) != nil else { return }
            previewed = url
        } label: {
            HStack(spacing: 10) {
                // In the clip's place, so the row's height stays while it loads.
                let isLoading = data == nil && draft.state == .draft
                Image(systemName: "paperclip").foregroundStyle(QuietTheme.textSecondary).opacity(isLoading ? 0 : 1)
                    .overlay { if isLoading { ProgressView().controlSize(.small) } }
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: file.name).quietNaturalSide(of: file.name)
                    Text(verbatim: "\(file.kind) · \(Int64(file.size).formatted(.byteCount(style: .file)))")
                        .font(.footnote).foregroundStyle(QuietTheme.textSecondary)
                    if let data, file.isOtherThanNamed(data) {
                        QuietMailNote(text: Text("There is something else in it than its name says. Open it first."), isSerious: true)
                    }
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                if data != nil {
                    Text("Open").fontWeight(.medium).foregroundStyle(QuietTheme.accent)
                }
            }
            .font(.subheadline)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(data == nil)
    }
}

/// What a reply answers: who wrote, when, and their words, folded.
private struct QuietMailAnsweredView: View {
    let answered: QuietMailAnswered

    @State private var showsQuote = false

    var body: some View {
        let hasMore = !answered.quote.isEmpty || answered.messageID != nil
        let title = answered.toAll ? String(localized: "Answer to everyone on") : String(localized: "Answer to")
        Button { showsQuote = true } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: answered.toAll ? "arrowshape.turn.up.left.2" : "arrowshape.turn.up.left").accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: title)
                    Text(verbatim: answered.subject.isEmpty ? answered.from : answered.subject).foregroundStyle(QuietTheme.textPrimary)
                    Text(verbatim: [answered.subject.isEmpty ? "" : answered.from, answered.date].filter { !$0.isEmpty }.joined(separator: " · "))
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 4)
                if hasMore {
                    Image(systemName: "chevron.forward").font(.caption.weight(.semibold)).accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!hasMore)
        .font(.footnote)
        .foregroundStyle(QuietTheme.textSecondary)
        .accessibilityHint(hasMore ? Text("Opens what they wrote") : Text(verbatim: ""))
        .sheet(isPresented: $showsQuote) {
            QuietStepSheet(title: answered.subject.isEmpty ? String(localized: "Their email") : answered.subject) {
                // In a sheet of its own, so it can't pass for a part of the draft.
                Text("As your bot read it. It isn't sent along.").font(.footnote).foregroundStyle(QuietTheme.textSecondary)
                Text(verbatim: answered.from).font(.subheadline)
                if answered.hidden > 0 {
                    Text("There were \(answered.hidden) characters in it that don't show. They were taken out.")
                        .font(.footnote).foregroundStyle(QuietTheme.textSecondary)
                }
                Text(verbatim: answered.quote).quietNaturalSide(of: answered.quote).textSelection(.enabled)
                if let id = answered.messageID {
                    Text("Only the id of their email goes along, so that yours joins the conversation:").font(.footnote).foregroundStyle(QuietTheme.textSecondary)
                    Text(verbatim: id).font(.footnote.monospaced()).textSelection(.enabled)
                }
            }
        }
    }
}

/// A header's name beside what it holds, or over it in very large type.
private struct QuietMailLine<Content: View>: View {
    let title: LocalizedStringKey
    let content: Content

    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .subheadline) private var width: CGFloat = 44

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 10))
        layout {
            Text(title)
                .foregroundStyle(QuietTheme.textSecondary)
                .frame(minWidth: typeSize.isAccessibilitySize ? 0 : width, alignment: .leading)
            content.frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.subheadline)
    }
}
