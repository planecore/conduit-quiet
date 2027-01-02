import SwiftUI

enum QuietComposerMetrics {
    /// The composer's foot and the tab rail's stand this far above the
    /// screen's edge: into the home indicator's margin, as the system's own
    /// floating bars do.
    static let edgeMargin: CGFloat = 24
    /// Over the keyboard.
    static let keyboardMargin: CGFloat = 8
    /// Over a regular iPhone's tab bar.
    static let tabBarMargin: CGFloat = 8

    /// More than any home indicator: the keyboard is up.
    private static let keyboardMinimum: CGFloat = 100

    static func railFoot(safeArea: CGFloat) -> CGFloat {
        safeArea > 0 ? edgeMargin : QuietLayout.railMargin
    }

    /// The composer's padding under it, from the safe area it stands on.
    static func composerFoot(safeArea: CGFloat) -> CGFloat {
        safeArea > keyboardMinimum ? keyboardMargin : railFoot(safeArea: safeArea) - safeArea
    }
}

private struct QuietComposerFootKey: EnvironmentKey {
    static let defaultValue: CGFloat = 10
}

extension EnvironmentValues {
    var quietComposerFoot: CGFloat {
        get { self[QuietComposerFootKey.self] }
        set { self[QuietComposerFootKey.self] = newValue }
    }
}

/// The composer's body: glass in Quiet, upstream's solid card otherwise.
struct QuietComposerChrome: ViewModifier {
    let foundation: Color
    let stroke: Color

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: QuietPreference.isOn ? 24 : 30, style: .continuous)
        if QuietPreference.isOn {
            content.quietGlass(in: shape, interactive: false)
        } else {
            content
                .background(foundation, in: shape)
                .overlay { shape.strokeBorder(stroke, lineWidth: 1) }
        }
    }
}

extension View {
    /// A composer control's face: plain on Quiet's one glass capsule.
    @ViewBuilder
    func quietPlainOrGlass(cornerRadius: CGFloat, tint: Color) -> some View {
        if QuietPreference.isOn {
            self
        } else {
            conduitGlassControl(cornerRadius: cornerRadius, tint: tint, interactive: false)
        }
    }
}

extension Color {
    /// On a filled accent: upstream's near black, white on Quiet's blue.
    static var quietOnAccent: Color { QuietPreference.isOn ? .white : .black.opacity(0.82) }
}

/// A field full of lines scrolls them inside itself: the one leaving at the
/// top touched the field's edge. They fade over its last few points instead.
/// A line at rest starts further in than that, so nothing still is dimmed.
///
/// The field's own layer has the mask. As a SwiftUI mask round it, the first
/// other change there (hidden under a recording) had iOS move the field to
/// another view, which ends the typing: the keyboard closed as the mic was
/// held.
@MainActor
enum QuietFieldFade {
    static let length: CGFloat = 7

    /// From the field's `layoutSubviews`, which runs as it scrolls too.
    static func lay(over field: UIView) {
        guard QuietPreference.isOn, field.bounds.height > 2 * length else { return field.layer.mask = nil }
        let mask = field.layer.mask as? CAGradientLayer ?? {
            let mask = CAGradientLayer()
            mask.colors = [UIColor.clear, .black, .black, .clear].map(\.cgColor)
            return mask
        }()
        let edge = length / field.bounds.height
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        mask.frame = field.bounds
        mask.locations = [0, edge, 1 - edge, 1].map { NSNumber(value: Double($0)) }
        if field.layer.mask !== mask { field.layer.mask = mask }
        CATransaction.commit()
    }
}
