import SwiftUI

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
