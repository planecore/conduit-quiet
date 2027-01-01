import SwiftUI

/// Changes a draft before it is sent. Saved to the host first, so the other
/// devices and the agent have the same one, and the card shows it again
/// before it can be sent.
struct QuietMailEditor: View {
    let draft: QuietMailDraft
    let host: QuietMailHost
    let saved: (QuietMailDraft) -> Void

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var identity = QuietMailIdentity.shared
    @State private var to: String
    @State private var cc: String
    @State private var bcc: String
    @State private var subject: String
    @State private var text: String
    @State private var files: [QuietMailAttachment]
    @State private var isSaving = false
    @State private var failure: String?
    @State private var asksToLeave = false

    init(draft: QuietMailDraft, host: QuietMailHost, saved: @escaping (QuietMailDraft) -> Void) {
        self.draft = draft
        self.host = host
        self.saved = saved
        let content = draft.content
        // What couldn't be read is put where it can be put right.
        _to = State(initialValue: (content.to.map(\.typed) + draft.unreadable).joined(separator: ", "))
        _cc = State(initialValue: content.cc.map(\.typed).joined(separator: ", "))
        _bcc = State(initialValue: content.bcc.map(\.typed).joined(separator: ", "))
        _subject = State(initialValue: content.subject)
        _text = State(initialValue: content.body)
        _files = State(initialValue: content.attachments)
    }

    /// Nil while an address can't be read.
    private var edited: QuietMailContent? {
        guard let to = QuietMailAddress.list(to), let cc = QuietMailAddress.list(cc), let bcc = QuietMailAddress.list(bcc) else { return nil }
        var content = draft.content
        content.to = to
        content.cc = cc
        content.bcc = bcc
        content.subject = subject.components(separatedBy: .newlines).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        content.body = text
        content.attachments = files
        return content
    }

    private var isChanged: Bool { edited != draft.content || !draft.unreadable.isEmpty }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if identity.senders.count > 1 {
                        Picker("From", selection: Binding(get: { identity.sender }, set: { identity.chosen = $0 })) {
                            ForEach(identity.senders, id: \.self) { Text(verbatim: $0.address).tag(Optional($0)) }
                        }
                    }
                    people("To", $to)
                    people("Cc", $cc)
                    people("Bcc", $bcc)
                } footer: {
                    Text("Put a comma between addresses.")
                }
                Section {
                    TextField("Subject", text: $subject, axis: .vertical)
                        .quietNaturalSide(of: subject)
                    TextField("Text", text: $text, axis: .vertical)
                        .lineLimit(8...)
                        .quietNaturalSide(of: text)
                }
                if !files.isEmpty {
                    Section("Files") {
                        ForEach(files) { file in
                            HStack {
                                Text(verbatim: file.name)
                                Spacer(minLength: 8)
                                Text(verbatim: Int64(file.size).formatted(.byteCount(style: .file))).foregroundStyle(QuietTheme.textSecondary)
                                Button("Remove \(file.name)", systemImage: "minus.circle") { files.removeAll { $0.index == file.index } }
                                    .labelStyle(.iconOnly)
                                    .foregroundStyle(QuietTheme.negative)
                                    .buttonStyle(.borderless)
                            }
                        }
                    }
                }
                if let failure {
                    Section { QuietMailNote(text: Text(verbatim: failure), isSerious: true) }
                }
            }
            .listSectionSpacing(.compact)
            .quietFormBackground()
            .disabled(isSaving)
            .navigationTitle("Edit email")
            .navigationBarTitleDisplayMode(.inline)
            .quietSheetToolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { if isChanged { asksToLeave = true } else { dismiss() } }
                        .confirmationDialog("Leave your changes?", isPresented: $asksToLeave, titleVisibility: .visible) {
                            Button("Discard changes", role: .destructive) { dismiss() }
                        }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if isSaving { ProgressView() } else {
                        Button("Save") { save() }.disabled(edited == nil || !isChanged)
                    }
                }
            }
        }
        .tint(QuietTheme.accent)
        .interactiveDismissDisabled(isChanged)
    }

    private func people(_ title: LocalizedStringKey, _ value: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(title).foregroundStyle(QuietTheme.textSecondary)
                TextField(title, text: value, prompt: Text(verbatim: ""), axis: .vertical)
                    .keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
            if QuietMailAddress.list(value.wrappedValue) == nil {
                Text("One of these isn't a whole address.").font(.footnote).foregroundStyle(QuietTheme.negative)
            }
        }
    }

    private func save() {
        guard let content = edited else { return }
        isSaving = true
        failure = nil
        Task {
            do {
                saved(try await host.edit(draft, to: content))
                dismiss()
            } catch {
                failure = switch error as? QuietMailHostFailure {
                case .conflict: String(localized: "The draft was changed or sent meanwhile. Copy what you need, then close this to see it.")
                case .refused(let why): why
                default: String(localized: "Your Hermes can't be reached right now.")
                }
            }
            isSaving = false
        }
    }
}
