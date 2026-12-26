import SwiftUI

/// The words and the icon every settings row starts with.
struct QuietSettingLabel: View {
    let title: LocalizedStringKey
    let symbol: String

    var body: some View {
        Label { Text(title) } icon: {
            Image(systemName: symbol).foregroundStyle(QuietTheme.textPrimary)
        }
    }
}

/// A settings row that opens something, with what it is set to.
struct QuietSettingRow<Content: View>: View {
    var value = ""
    var isBusy = false
    let open: () -> Void
    @ViewBuilder let label: Content

    var body: some View {
        Button(action: open) {
            LabeledContent {
                HStack(spacing: 8) {
                    if isBusy { ProgressView() }
                    if !value.isEmpty { Text(verbatim: value).multilineTextAlignment(.trailing) }
                    Image(systemName: "chevron.forward")
                        .font(.footnote.weight(.semibold))
                        .accessibilityHidden(true)
                }
                .foregroundStyle(QuietTheme.textSecondary)
            } label: {
                label
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

extension QuietSettingRow where Content == QuietSettingLabel {
    init(_ title: LocalizedStringKey, symbol: String, value: String = "", isBusy: Bool = false,
         open: @escaping () -> Void) {
        self.init(value: value, isBusy: isBusy, open: open) { QuietSettingLabel(title: title, symbol: symbol) }
    }
}

extension View {
    /// Behind a form's rows, a shade off them so each group shows.
    func quietFormBackground() -> some View {
        scrollContentBackground(.hidden).background(QuietTheme.formBackground)
    }

    /// The pencil on a picture that can be changed.
    func quietPencil() -> some View {
        overlay(alignment: .bottomTrailing) {
            Image(systemName: "pencil")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(QuietTheme.textPrimary)
                .frame(width: 32, height: 32)
                .background(QuietTheme.background, in: Circle())
                .overlay { Circle().stroke(QuietTheme.separator, lineWidth: 1) }
        }
    }
}
