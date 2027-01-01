import SwiftUI

/// The agent's floating face at the top of the chat, its name on a glass
/// pill over the face's foot, and the status line. Tapping it opens the
/// agent's page, and holding it switches to another.
struct QuietAvatarHeader: View {
    let model: QuietShellModel
    private var header: QuietShellModel.Header { model.header }
    let showAgent: () -> Void
    /// Over the chat. Over another tab the side chat's name says nothing
    /// about the page under it, and only what is going on shows.
    var isOverChat = true

    private var appState: AppState { .quiet }
    /// The bot whose picture this loads.
    @State private var seenBot: BotName?
    private struct BotName: Equatable {
        let name: String?
        @MainActor init(_ appState: AppState) { name = appState.quietMainBot?.name }
    }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let diameter: CGFloat = 68
    /// Moves the face up between a navigation bar's buttons.
    static let navigationBarLift: CGFloat = -50
    /// The same, on an open Duo held upright.
    static let uprightLift: CGFloat = -56

    /// What is going on, else which side chat this is.
    private var line: String? { header.status.text ?? (isOverChat ? header.chatTitle : nil) }

    var body: some View {
        if let identity = header.identity {
            // The button lies over the face, not around it: iOS makes one
            // piece of glass of a menu's whole label, the face with the pill.
            QuietAvatarLabel(identity: identity, line: line, diameter: Self.diameter)
            .accessibilityHidden(true)
            .overlay {
                QuietBotButton(action: showAgent) { Color.clear.contentShape(Rectangle()) }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(verbatim: identity.name))
                    .accessibilityValue(Text(verbatim: line ?? ""))
                    .accessibilityHint(Text("Shows what is going on and the model. Touch and hold to switch bots."))
            }
            .frame(maxWidth: 260)
            .modifier(QuietClearsBarItems())
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
            .animation(QuietTheme.motion(reduceMotion: reduceMotion), value: line)
            .task(id: (seenBot ?? BotName(appState)).name) {
                if let bot = appState.quietMainBot { await appState.loadBotAvatarRetrying(bot) }
            }
            .quietReads($seenBot, BotName.init)
        }
    }
}

/// The face and the pill. The line comes and goes (a chat opening, a turn
/// starting), so the pill grows over the chat, which stays where it is.
private struct QuietAvatarLabel: View {
    let identity: ConversationAgentIdentity
    let line: String?
    let diameter: CGFloat

    @ScaledMetric(relativeTo: .footnote) private var lineHeight: CGFloat = 18

    var body: some View {
        VStack(spacing: 0) {
            QuietAgentFace(identity: identity, diameter: diameter)
                .zIndex(1)
            // The line shares the name's glass: on its own it would
            // run into the messages scrolling under it.
            VStack(spacing: 0) {
                Text(verbatim: identity.name)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(QuietTheme.textPrimary)
                if let line {
                    Text(verbatim: line)
                        .font(.footnote)
                        .foregroundStyle(QuietTheme.textSecondary)
                        .frame(height: lineHeight)
                        .transition(.opacity)
                }
            }
            .lineLimit(1)
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .quietGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous), interactive: false)
            .padding(.top, -5)
        }
        .padding(.bottom, line == nil ? 0 : -lineHeight)
    }
}

/// The face as a plain picture: iOS stands only those in a Duo's strip.
struct QuietAgentPicture: View {
    let identity: ConversationAgentIdentity?
    let diameter: CGFloat

    @Environment(\.displayScale) private var displayScale
    @Environment(\.colorScheme) private var colorScheme
    @State private var picture: UIImage?

    private struct Look: Equatable {
        let identity: ConversationAgentIdentity?
        let isDark: Bool
    }

    var body: some View {
        Group {
            if let picture {
                Image(uiImage: picture).renderingMode(.original)
            } else {
                Image(systemName: "message")
            }
        }
        .onChange(of: Look(identity: identity, isDark: colorScheme == .dark), initial: true) {
            guard let identity else { return picture = nil }
            let renderer = ImageRenderer(
                content: QuietAgentFace(identity: identity, diameter: diameter).environment(\.colorScheme, colorScheme)
            )
            renderer.scale = displayScale
            picture = renderer.uiImage
        }
    }
}

/// The agent's face in a circle. A picture can be see-through, so a quiet
/// grey stands behind it.
struct QuietAgentFace: View {
    let identity: ConversationAgentIdentity
    let diameter: CGFloat

    var body: some View {
        Group {
            if let bot = identity.botFace {
                BotAvatarView(
                    name: bot.name,
                    label: identity.name,
                    colorString: bot.colorString,
                    image: bot.image,
                    size: diameter,
                    face: bot.starterFace.map(StarterFaces.face),
                    round: true
                )
            } else {
                ProfileAvatarView(
                    profile: identity.profile,
                    displayName: identity.name,
                    url: identity.photoURL,
                    // Its outline is a rounded square's: left outside the circle.
                    size: diameter + 2
                )
                .frame(width: diameter, height: diameter)
            }
        }
        .background(QuietTheme.faceBackground)
        .clipShape(Circle())
    }
}

/// The room the face and the name take over a chat.
enum QuietHeaderRoom {
    /// The name's second line at the usual text size, which grows down over
    /// the chat without moving it.
    static let line: CGFloat = 18
    /// The room the header keeps under the name's pill.
    static let foot: CGFloat = 8
    /// What stays free between that line and a sent message's first.
    static let gap: CGFloat = 16

    /// Where a sent message stops under the header. It grows with the text
    /// as the line does: fixed at the usual size's, a sent message's first
    /// line stood behind the name at the large sizes.
    nonisolated static var clearance: CGFloat {
        UIFontMetrics(forTextStyle: .footnote).scaledValue(for: line) - foot + gap
    }
}
