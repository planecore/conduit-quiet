import SwiftUI

/// The agent's floating face at the top of the chat, its name on a glass
/// pill over the face's foot, and the status line. Tapping it opens the
/// activity sheet.
struct QuietAvatarHeader: View {
    let header: QuietShellModel.Header
    let showActivity: () -> Void

    @EnvironmentObject private var appState: AppState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let diameter: CGFloat = 68

    /// What is going on, else which side chat this is.
    private var line: String? { header.status.text ?? header.chatTitle }

    var body: some View {
        if let identity = header.identity {
            Button(action: showActivity) {
                VStack(spacing: 0) {
                    face(identity)
                        .clipShape(Circle())
                        .zIndex(1)
                    Text(verbatim: identity.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(QuietTheme.textPrimary)
                        .lineLimit(1)
                        .padding(.horizontal, 14)
                        .padding(.top, 16)
                        .padding(.bottom, 7)
                        .quietGlass(in: Capsule(), interactive: false)
                        .padding(.top, -10)
                    if let line {
                        Text(verbatim: line)
                            .font(.footnote)
                            .foregroundStyle(QuietTheme.textSecondary)
                            .lineLimit(1)
                            .padding(.top, 6)
                            .transition(.opacity)
                    }
                }
                .frame(maxWidth: 260)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
            .animation(QuietTheme.motion(reduceMotion: reduceMotion), value: line)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: identity.name))
            .accessibilityValue(Text(verbatim: line ?? ""))
            .accessibilityHint(Text("Shows what is going on"))
            .accessibilityAddTraits(.isButton)
            .task(id: appState.quietMainBot?.name) {
                if let bot = appState.quietMainBot { await appState.loadBotAvatarRetrying(bot) }
            }
        }
    }

    @ViewBuilder
    private func face(_ identity: ConversationAgentIdentity) -> some View {
        if let bot = identity.botFace {
            BotAvatarView(
                name: bot.name,
                label: identity.name,
                colorString: bot.colorString,
                image: bot.image,
                size: Self.diameter,
                face: bot.starterFace.map(StarterFaces.face),
                round: true
            )
        } else {
            ProfileAvatarView(
                profile: identity.profile,
                displayName: identity.name,
                url: identity.photoURL,
                size: Self.diameter
            )
        }
    }
}
