import SwiftUI

/// The buttons of a card in the chat: one that stands out, the others quiet.
/// A press shows at once, and while it is on its way the words make room for
/// a spinner without the button changing size.
struct QuietAnswerButtonStyle: ButtonStyle {
    enum Kind { case primary, plain, destructive }

    var kind = Kind.plain
    var isSending = false

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.quietAnswerHugs) private var hugs

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(kind == .primary ? .semibold : .regular))
            .multilineTextAlignment(.center)
            .foregroundStyle(foreground)
            .opacity(isSending ? 0 : 1)
            .overlay { if isSending { ProgressView().tint(foreground) } }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .frame(maxWidth: hugs ? nil : .infinity, minHeight: 44)
            .background(background.opacity(configuration.isPressed ? 0.7 : 1), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .opacity(isEnabled || isSending ? 1 : 0.45)
            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .hoverEffect(.highlight)
    }

    private var foreground: Color {
        switch kind {
        case .primary: .white
        case .plain: QuietTheme.textPrimary
        case .destructive: QuietTheme.negative
        }
    }

    private var background: Color {
        kind == .primary ? QuietTheme.accent : QuietTheme.textSecondary.opacity(0.16)
    }
}

extension EnvironmentValues {
    /// Beside others an answer is as wide as its words.
    @Entry var quietAnswerHugs = false
}

/// A card's answers, side by side, or under each other once their words no
/// longer fit. The one that stands out is last, by the thumb, and first when
/// they stand in a column.
struct QuietAnswerButtons<Main: View, Others: View>: View {
    @ViewBuilder let others: Others
    @ViewBuilder let main: Main

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if typeSize.isAccessibilitySize { column } else {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    others.lineLimit(1).fixedSize().environment(\.quietAnswerHugs, true)
                    main.lineLimit(1)
                }
                column
            }
        }
    }

    private var column: some View {
        VStack(spacing: 10) { main; others }
    }
}

/// An answered card, folded to one line that opens it again.
struct QuietReceipt: View {
    let symbol: String
    let title: String
    var detail = ""
    let isOpen: Bool
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: symbol)
                    .foregroundStyle(QuietTheme.textSecondary)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: title).foregroundStyle(QuietTheme.textPrimary)
                    if !detail.isEmpty {
                        Text(verbatim: detail).font(.footnote).foregroundStyle(QuietTheme.textSecondary).lineLimit(isOpen ? nil : 1)
                    }
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 4)
                Image(systemName: "chevron.forward")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(QuietTheme.textSecondary)
                    .rotationEffect(.degrees(isOpen ? 90 : 0))
                    .accessibilityHidden(true)
            }
            .font(.subheadline)
            .frame(minHeight: 32)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint(isOpen ? Text("Folds it") : Text("Opens it"))
    }
}
