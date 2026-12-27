import ActivityKit
import SwiftUI
import WidgetKit

/// A long turn on the Lock Screen and in the Dynamic Island: whose it is,
/// what it is about, and what it is doing. It stands in for upstream's
/// HermesTurnLiveActivity, on the same data.
struct QuietTurnActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: HermesTurnAttributes.self) { context in
            QuietTurnCard(turn: QuietTurn(context))
                .widgetURL(context.attributes.card.link)
        } dynamicIsland: { context in
            let turn = QuietTurn(context)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { turn.face(44).padding(.leading, 4) }
                DynamicIslandExpandedRegion(.trailing) {
                    QuietTurnTime(turn: turn)
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: 72, alignment: .trailing)
                        .padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.center) {
                    QuietTurnWords(turn: turn).frame(maxWidth: .infinity, alignment: .leading)
                }
            } compactLeading: {
                turn.face(22)
                    .accessibilityHidden(false)
                    .accessibilityLabel(Text(verbatim: turn.name))
            } compactTrailing: {
                QuietTurnGlance(turn: turn)
            } minimal: {
                if turn.isAtWork {
                    turn.face(22)
                        .accessibilityHidden(false)
                        .accessibilityLabel(Text(verbatim: "\(turn.name), \(turn.status)"))
                } else {
                    QuietTurnGlance(turn: turn)
                }
            }
            .widgetURL(context.attributes.card.link)
            .keylineTint(QuietWidgetStyle.accent)
        }
    }
}

/// What a card says about its turn.
private struct QuietTurn {
    let attributes: HermesTurnAttributes
    let card: HermesTurnCard
    let state: HermesTurnAttributes.ContentState
    /// Nothing was heard of it for long: it may well have ended.
    let isLost: Bool

    init(_ context: ActivityViewContext<HermesTurnAttributes>) {
        attributes = context.attributes
        card = context.attributes.card
        state = context.state
        isLost = context.isStale && !context.state.turnPhase.isFinished
    }

    private static func trimmed(_ text: String?) -> String? {
        let text = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return text.isEmpty ? nil : text
    }

    var name: String { Self.trimmed(card.profileName) ?? "Hermes" }
    var title: String? { Self.trimmed(card.title) }

    var status: String {
        isLost ? WidgetLocalization.string("Open to see how it went", language: attributes.language)
            : HermesTurnCopy.status(state, language: attributes.language)
    }

    var symbol: String {
        if isLost { return "ellipsis" }
        return switch state.turnPhase {
        case .approval: "hand.raised.fill"
        case .input: "questionmark.bubble.fill"
        case .done: "checkmark"
        case .failed: "exclamationmark.triangle.fill"
        case .stopped: "stop.fill"
        case .thinking, .writing, .tool: "ellipsis"
        }
    }

    /// Under way, with nothing asked of the person.
    var isAtWork: Bool { !isLost && !state.turnPhase.isFinished && !state.turnPhase.waitsOnUser }

    func face(_ size: CGFloat) -> some View {
        QuietWidgetFace(profile: card.profile, dashboardID: card.dashboardID, name: name, size: size)
    }
}

/// The time so far while it works, then a sign of how it stands.
private struct QuietTurnGlance: View {
    let turn: QuietTurn

    var body: some View {
        Group {
            if turn.isAtWork {
                // As wide as the time will be: on its own it takes all there is.
                Text(verbatim: "00:00")
                    .hidden()
                    .overlay { QuietTurnTime(turn: turn) }
                    .font(.caption.weight(.medium).monospacedDigit())
            } else {
                Image(systemName: turn.symbol)
            }
        }
        .foregroundStyle(QuietWidgetStyle.accent)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: turn.status))
    }
}

private struct QuietTurnCard: View {
    let turn: QuietTurn
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            turn.face(48)
            QuietTurnWords(turn: turn, showsTime: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(16)
        .activityBackgroundTint(QuietWidgetStyle.grey(colorScheme))
        .activitySystemActionForegroundColor(QuietWidgetStyle.accent)
        .accessibilityElement(children: .combine)
    }
}

/// The agent, the subject under it, then what goes on.
private struct QuietTurnWords: View {
    let turn: QuietTurn
    /// Beside the name, so the subject has the whole width.
    var showsTime = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(verbatim: turn.name)
                    .font(.headline)
                    .foregroundStyle(.primary)
                if showsTime {
                    Spacer(minLength: 0)
                    QuietTurnTime(turn: turn)
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: 80, alignment: .trailing)
                }
            }
            if let title = turn.title {
                Text(verbatim: title)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(showsTime ? 2 : 1)
            }
            HStack(spacing: 5) {
                if turn.state.turnPhase.waitsOnUser || turn.state.turnPhase.isFinished {
                    Image(systemName: turn.symbol).accessibilityHidden(true)
                }
                Text(verbatim: turn.status)
            }
            .font(.subheadline.weight(.medium))
            .foregroundStyle(turn.isLost ? AnyShapeStyle(.secondary) : AnyShapeStyle(QuietWidgetStyle.accent))
            .padding(.top, 2)
        }
        .lineLimit(1)
        .privacySensitive()
    }
}

/// The time so far, or how long it took. A lost turn's stops counting.
private struct QuietTurnTime: View {
    let turn: QuietTurn

    var body: some View {
        let start = turn.attributes.startedAt
        Group {
            if let ended = turn.state.endDate, ended > start {
                Text(timerInterval: start...ended, pauseTime: ended, countsDown: false)
            } else if !turn.state.turnPhase.isFinished, !turn.isLost {
                Text(timerInterval: start...Date.distantFuture, countsDown: false)
            }
        }
        .multilineTextAlignment(.trailing)
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .environment(\.locale, HermesTurnCopy.locale(turn.attributes.language))
    }
}
