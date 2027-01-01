#if targetEnvironment(macCatalyst)
import SwiftUI
import UIKit

/// Files dropped anywhere in the window go to the chat. Whether a drop
/// reached a target depended on what lay under the pointer: SwiftUI looks
/// for a drag's view in its own way, and over a table, a bubble or the
/// sidebar no target of the chat's was ever given the file, though each was
/// asked and said yes. A clear view over the page takes them all
/// (`QuietMacDropShield`); only an editable field keeps its own.
struct QuietMacDropTarget: ViewModifier {
    let isEnabled: Bool
    let onDrop: ([NSItemProvider]) -> Void

    @State private var isTargeted = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .background {
                QuietMacDropCatcher(isEnabled: isEnabled, onDrop: onDrop) { isTargeted = $0 }
                    .accessibilityHidden(true)
            }
            // A drag that ends on the field never tells the window it left.
            .onReceive(NotificationCenter.default.publisher(for: .attachmentDragEnded)) { _ in isTargeted = false }
            .overlay {
                if isTargeted && isEnabled {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(QuietTheme.accent, style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
                        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(QuietTheme.accent.opacity(0.06)))
                        .overlay {
                            Label(AppLocalization.string("Drop to attach", table: .chat), systemImage: "paperclip")
                                .font(.headline)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 10)
                                .background(.regularMaterial, in: Capsule())
                        }
                        .padding(8)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                        .transition(.opacity)
                }
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.15), value: isTargeted && isEnabled)
    }
}

/// Puts the shield over the window's page, and says what a drop on it does.
struct QuietMacDropCatcher: UIViewRepresentable {
    let isEnabled: Bool
    let onDrop: ([NSItemProvider]) -> Void
    /// A drag that can be dropped came over the window, or left it.
    let onTarget: (Bool) -> Void

    func makeUIView(context: Context) -> Mark {
        let mark = Mark()
        mark.isUserInteractionEnabled = false
        return mark
    }

    func updateUIView(_ mark: Mark, context: Context) {
        QuietMacDrops.shared.isEnabled = isEnabled
        QuietMacDrops.shared.onDrop = onDrop
        QuietMacDrops.shared.onTarget = onTarget
    }

    static func dismantleUIView(_ mark: Mark, coordinator: ()) { mark.shield.removeFromSuperview() }

    final class Mark: UIView {
        let shield = QuietMacDropShield()

        override func didMoveToWindow() {
            super.didMoveToWindow()
            // Beside the page, not in it: SwiftUI's own view passes over a
            // view it didn't make.
            guard let page = window?.rootViewController?.view, let stand = page.superview else { return shield.removeFromSuperview() }
            shield.frame = stand.bounds
            shield.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            stand.insertSubview(shield, aboveSubview: page)
        }
    }
}

/// Over everything on the page, and there for a drag alone: a click, a
/// scroll or a key never meets it. A sheet stands above it.
final class QuietMacDropShield: UIView {
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        accessibilityElementsHidden = true
        addInteraction(UIDropInteraction(delegate: QuietMacDrops.shared))
    }

    required init?(coder: NSCoder) { nil }

    /// UIKit has no public name for a drag's event.
    private static func isDrag(_ event: UIEvent) -> Bool { String(describing: type(of: event)).contains("Drag") }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        guard let event, Self.isDrag(event), let page = superview else { return false }
        // The field takes words as words, and files too.
        var under = page.hitTest(convert(point, to: page), with: nil)
        while let view = under {
            if let field = view as? UITextView, field.isEditable { return false }
            if view is UITextField { return false }
            under = view.superview
        }
        return true
    }
}

/// What a drop on one of Quiet's targets does, whichever took it.
@MainActor
final class QuietMacDrops: NSObject, UIDropInteractionDelegate {
    static let shared = QuietMacDrops()

    var isEnabled = false
    var onDrop: ([NSItemProvider]) -> Void = { _ in }
    var onTarget: (Bool) -> Void = { _ in }

    func dropInteraction(_ interaction: UIDropInteraction, canHandle session: any UIDropSession) -> Bool {
        isEnabled && session.items.contains { AttachmentDrop.takes($0.itemProvider) }
    }

    func dropInteraction(_ interaction: UIDropInteraction, sessionDidUpdate session: any UIDropSession) -> UIDropProposal {
        UIDropProposal(operation: isEnabled ? .copy : .forbidden)
    }

    func dropInteraction(_ interaction: UIDropInteraction, sessionDidEnter session: any UIDropSession) { onTarget(true) }
    func dropInteraction(_ interaction: UIDropInteraction, sessionDidExit session: any UIDropSession) { onTarget(false) }
    func dropInteraction(_ interaction: UIDropInteraction, sessionDidEnd session: any UIDropSession) { onTarget(false) }

    func dropInteraction(_ interaction: UIDropInteraction, performDrop session: any UIDropSession) {
        onTarget(false)
        _ = AttachmentDrop.take(session.items.map(\.itemProvider), isEnabled: isEnabled, onDrop: onDrop)
    }
}
#endif
