import SwiftUI

/// The buttons of an upstream card, in Quiet's style: the one that stands
/// out, the others quiet, a wait in the button, a check on what was chosen,
/// and a line under them when a tap didn't arrive.
struct QuietCardButtons: View {
    struct Item: Identifiable {
        let id: Int
        let button: RichButton
        /// Nil where there is no chat to answer.
        let key: String?
        /// The whole card's.
        let cardKey: String?
        let state: RichCardTapMemory.State?
        let isOff: Bool
    }

    let card: RichCard
    let items: [Item]
    let tap: (Int) -> Void

    @Environment(\.quietCardRow) private var row
    @ObservedObject private var taps = QuietCardTaps.shared

    var body: some View {
        let main = items.first { $0.button.style == .primary }
        VStack(alignment: .leading, spacing: 10) {
            QuietAnswerButtons {
                ForEach(items.filter { $0.id != main?.id }) { view($0) }
            } main: {
                if let main { view(main) }
            }
            if items.contains(where: { $0.key.map(taps.failed.contains) ?? false }) {
                QuietMailNote(text: Text("That didn't reach your Hermes. Tap again to retry."), isSerious: true)
            }
        }
    }

    private func view(_ item: Item) -> some View {
        let button = item.button
        let isHeld = item.key.map(taps.held.contains) ?? false
        // While one answer is on its way the card's others wait.
        let waits = (button.action == .tap || button.action == .send)
            && (item.cardKey.map(taps.held.contains) ?? false || items.contains { $0.state == .sending })
        let isChosen = item.state == .sent || button.action != .open && row?.answers[card.normalizedJSON] == button.label
        let isSending = item.state == .sending || isHeld
        return Button { tap(item.id) } label: {
            HStack(spacing: 6) {
                if let symbol = isChosen ? "checkmark" : button.symbol {
                    Image(systemName: symbol).font(.subheadline.weight(.semibold)).accessibilityHidden(true)
                }
                Text(verbatim: button.label)
            }
        }
        .buttonStyle(QuietAnswerButtonStyle(kind: kind(button), isSending: isSending))
        .disabled(item.isOff || isHeld || waits)
        .accessibilityValue(isSending ? Text("Sending") : isChosen ? Text("Sent") : Text(verbatim: ""))
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    private func kind(_ button: RichButton) -> QuietAnswerButtonStyle.Kind {
        switch button.style {
        case .primary: .primary
        case .destructive: .destructive
        case .plain: .plain
        }
    }
}

/// A card's menu of choices under its label, which a Mac would write a
/// second time beside it. An iPhone's menu begins 12 points in.
struct QuietCardPicker: ViewModifier {
    func body(content: Content) -> some View {
        if QuietPreference.isOn {
            content.labelsHidden()
                .fixedSize(horizontal: QuietMac.isMac, vertical: false)
                .padding(.leading, QuietMac.isMac ? 0 : -12)
        } else {
            content
        }
    }
}
