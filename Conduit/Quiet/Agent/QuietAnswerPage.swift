import SwiftUI

/// What a scheduled job wrote, to read without opening the run's own chat.
struct QuietAnswerPage: View {
    let answer: QuietJobAnswer
    let openChat: () -> Void

    @EnvironmentObject private var appState: AppState
    @State private var words: String?
    @State private var outcome = Outcome.reading

    private enum Outcome { case reading, read, nothing, failed }

    private var profile: String { answer.profile ?? appState.activeProfile }
    private var title: String { appState.quietJobTitle(answer) ?? answer.title ?? String(localized: "Scheduled job") }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: title)
                    .font(.title2.bold())
                    .quietNaturalSide(of: title)
                    .accessibilityAddTraits(.isHeader)
                if let date = answer.date {
                    Text(date, format: .dateTime.weekday().day().month().hour().minute())
                        .font(.subheadline)
                        .foregroundStyle(QuietTheme.textSecondary)
                        .quietNaturalSide(of: title)
                        .padding(.top, 4)
                }
                content.padding(.top, 20)
            }
            .frame(maxWidth: 680, alignment: .leading)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .background(QuietTheme.background)
        .navigationBarTitleDisplayMode(.inline)
        .quietSheetToolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Open chat", systemImage: "bubble.left", action: openChat)
                    .help("Open chat")
                    .tint(nil)
            }
        }
        .task(id: "\(answer.id)|\(appState.quietPageKey)") { await read() }
    }

    @ViewBuilder
    private var content: some View {
        if let words {
            MarkdownText(source: words).frame(maxWidth: .infinity, alignment: .leading)
        } else {
            switch outcome {
            case .reading, .read: ProgressView().frame(maxWidth: .infinity).padding(.top, 40)
            case .nothing:
                Text("This run ended without an answer.").foregroundStyle(QuietTheme.textSecondary)
            case .failed:
                VStack(alignment: .leading, spacing: 12) {
                    Text("Couldn't get the answer.").foregroundStyle(QuietTheme.textSecondary)
                    Button("Try again") { Task { await read() } }.buttonStyle(.bordered)
                }
            }
        }
    }

    private func read() async {
        guard words == nil else { return }
        #if DEBUG
        if let sample = QuietUITestFixture.answer(answer.id) {
            words = sample
            return appState.quietSaw(answer)
        }
        #endif
        // It comes as the app connects: this is asked again then.
        outcome = .reading
        guard appState.isConnected, let bridge = appState.dashboardTicketBridge else { return }
        let result = await appState.persistedTranscriptOutcome(sessionId: answer.id, profile: profile, using: bridge)
        guard !Task.isCancelled else { return }
        switch result {
        case .hydrated(let transcript):
            let reply = transcript.messages.last(where: \.isAssistantReply)?.content
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            words = reply.isEmpty ? nil : reply
            outcome = reply.isEmpty ? .nothing : .read
            appState.quietSaw(answer)
        default: outcome = .failed
        }
    }
}
