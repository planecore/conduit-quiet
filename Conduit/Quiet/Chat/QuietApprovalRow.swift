import SwiftUI

/// One thing to allow or not, answered where it is read.
struct QuietApprovalRow: View {
    let approval: QuietActivity.Approval

    @EnvironmentObject private var appState: AppState
    /// A Mac panel's chat, which its answers go to.
    @Environment(\.chatRowsKeptChat) private var keptChat
    @State private var isSending = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(verbatim: approval.title).font(.body)
            if !approval.command.isEmpty { QuietCommand(text: approval.command) }
            let isSending = isSending || approval.isSending
            QuietAnswerButtons {
                if approval.canDeny {
                    Button("Don't allow") { answer(allow: false) }.buttonStyle(QuietAnswerButtonStyle())
                }
            } main: {
                if approval.canAllow {
                    Button("Allow once") { answer(allow: true) }
                        .buttonStyle(QuietAnswerButtonStyle(kind: .primary, isSending: isSending))
                        .accessibilityValue(isSending ? Text("Sending") : Text(verbatim: ""))
                }
            }
            .disabled(isSending)
            if let error = approval.error, !error.isEmpty {
                Text(verbatim: error)
                    .font(.footnote)
                    .foregroundStyle(QuietTheme.textSecondary)
            }
        }
    }

    private func answer(allow: Bool) {
        isSending = true
        let keptChat = keptChat
        Task {
            await appState.quietAnswer(approval, allow: allow, inPanel: keptChat)
            isSending = false
        }
    }
}

/// The very command, as it will run.
struct QuietCommand: View {
    let text: String

    var body: some View {
        ScrollView {
            Text(verbatim: text)
                .font(.footnote.monospaced())
                .foregroundStyle(QuietTheme.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
        }
        .frame(maxHeight: 160)
        .fixedSize(horizontal: false, vertical: true)
        .environment(\.layoutDirection, .leftToRight)
    }
}

/// An approval that was answered, in one line that opens what it was about.
struct QuietApprovalReceipt: View {
    let message: ChatMessage
    let approval: ApprovalActivity

    @Environment(\.chatRowDisclosure) private var disclosure
    @State private var isOpen = false

    private var title: String { ApprovalDisplayText.revealingHidden(HermesApprovalText.description(approval.description)) }

    var body: some View {
        QuietAgentRow {
            VStack(alignment: .leading, spacing: 10) {
                QuietReceipt(
                    symbol: approval.status == .approved ? "checkmark" : approval.status == .rejected ? "xmark" : "clock",
                    title: QuietApprovalMessage.outcome(approval), detail: title, isOpen: isOpen
                ) {
                    disclosure?.willToggle(nil, row: message.id, to: !isOpen)
                    isOpen.toggle()
                }
                let command = ApprovalDisplayText.revealingHidden(HermesApprovalText.command(approval.command))
                if isOpen, !command.isEmpty { QuietCommand(text: command) }
            }
            .frame(maxWidth: QuietBubbleMetrics.cardWidth, alignment: .leading)
        }
    }
}
