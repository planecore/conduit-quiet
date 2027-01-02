import SwiftUI

/// A comparison as a short list: each option's name and first facts, and the
/// rest of it in a sheet that can choose it.
struct QuietComparison: View {
    let card: RichCard

    @State private var opened: Opened?

    private struct Opened: Identifiable { let id: Int }

    var body: some View {
        RichInfoCardFrame(title: card.title, source: card.source) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(card.options.enumerated()), id: \.offset) { index, option in
                    if index > 0 { QuietHairline() }
                    Button { opened = Opened(id: index) } label: { QuietOptionRow(option: option, title: card.title) }
                        .buttonStyle(.plain)
                        .accessibilityHint(Text("Opens the details"))
                }
            }
        }
        .sheet(item: $opened) { opened in
            if card.options.indices.contains(opened.id) { QuietOptionSheet(card: card, option: card.options[opened.id]) }
        }
    }
}

/// The word for what the bot would pick, in the one accent.
struct QuietRecommendedTag: View {
    var body: some View {
        Text("Recommended")
            .font(.caption.weight(.medium))
            .foregroundStyle(QuietTheme.accent)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(QuietTheme.accent.opacity(0.12), in: Capsule())
    }
}

private struct QuietOptionRow: View {
    let option: RichOption
    let title: String?

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                if option.recommended { QuietRecommendedTag() }
                Text(verbatim: option.name).font(.body.weight(.medium)).quietNaturalSide(of: option.name, under: title)
                let facts = option.facts.prefix(3).map(\.value).joined(separator: " · ")
                if !facts.isEmpty {
                    Text(verbatim: facts).font(.subheadline).foregroundStyle(QuietTheme.textSecondary).quietNaturalSide(of: facts, under: title)
                } else if let summary = option.summary {
                    Text(verbatim: summary).font(.subheadline).foregroundStyle(QuietTheme.textSecondary).lineLimit(2).quietNaturalSide(of: summary, under: title)
                }
            }
            .multilineTextAlignment(.leading)
            Image(systemName: "chevron.forward")
                .font(.caption.weight(.semibold))
                .foregroundStyle(QuietTheme.textSecondary)
                .accessibilityHidden(true)
        }
        .padding(.vertical, 12)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// One option, all of it. Choosing it sends the person's choice to the bot
/// and does nothing else.
private struct QuietOptionSheet: View {
    let card: RichCard
    let option: RichOption

    @Environment(\.richCardActions) private var context
    @Environment(\.quietCardRow) private var row
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        QuietStepSheet(title: option.name) {
            if option.recommended { QuietRecommendedTag() }
            if let summary = option.summary { Text(verbatim: summary).quietNaturalSide(of: summary) }
            if !option.facts.isEmpty {
                VStack(spacing: 0) {
                    ForEach(Array(option.facts.enumerated()), id: \.offset) { index, fact in
                        if index > 0 { QuietHairline() }
                        LabeledContent {
                            Text(verbatim: fact.value).foregroundStyle(QuietTheme.textPrimary).multilineTextAlignment(.trailing)
                        } label: {
                            Text(verbatim: fact.label).foregroundStyle(QuietTheme.textSecondary)
                        }
                        .padding(.vertical, 11)
                    }
                }
            }
            if !option.pros.isEmpty || !option.cons.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(option.pros.enumerated()), id: \.offset) { point($0.element, isPro: true) }
                    ForEach(Array(option.cons.enumerated()), id: \.offset) { point($0.element, isPro: false) }
                }
            }
        }
        // Always in reach, however long the option.
        .safeAreaInset(edge: .bottom, spacing: 0) { foot }
    }

    @ViewBuilder
    private var foot: some View {
        if let message = QuietCardAnswers.choice(option, in: card), let context {
            let isChosen = row?.answers[card.normalizedJSON] == option.name
            Group {
                if let composer = context.composer {
                    RichDraftGate(composer: composer) { choose(message, isChosen: isChosen, can: context.canSend && $0) }
                } else {
                    choose(message, isChosen: isChosen, can: context.canSend)
                }
            }
            .padding(.horizontal, QuietTheme.pageMargin)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(QuietTheme.background)
        }
    }

    private func point(_ text: String, isPro: Bool) -> some View {
        Label {
            Text(verbatim: text).quietNaturalSide(of: text)
        } icon: {
            Image(systemName: isPro ? "plus" : "minus").foregroundStyle(QuietTheme.textSecondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(isPro ? Text("Pro: \(text)") : Text("Con: \(text)"))
    }

    private func choose(_ message: String, isChosen: Bool, can: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                // For the whole card: one option is chosen, not two.
                let key = QuietCardTaps.key(card, chat: context?.chat ?? "")
                guard QuietCardTaps.shared.begins(key, on: key, row?.tap(message, on: card)) else { return }
                Haptics.selection()
                dismiss()
                context?.send(message)
            } label: {
                isChosen ? Text("Chosen") : Text("Choose")
            }
            .buttonStyle(QuietAnswerButtonStyle(kind: .primary))
            .disabled(isChosen || !can)
            (can || isChosen ? Text("Tells your bot. Nothing is bought or booked.") : Text("You can choose once your bot is free and the message field is empty."))
                .font(.footnote)
                .foregroundStyle(QuietTheme.textSecondary)
        }
    }
}
