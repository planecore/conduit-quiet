#if targetEnvironment(macCatalyst)
import SwiftUI
import UIKit

/// Files dropped anywhere in the window go to the chat. SwiftUI's own drop
/// target around a Mac's chat says it will take a drop and then gives it to
/// nobody: a picture dropped on the transcript or the sidebar was turned
/// away, and only the field, which has a target of its own, took it. The
/// deepest target under the pointer wins, so the transcript has one of its
/// own (`QuietMacDrops.watch`), and the window has one for everywhere else;
/// the field still takes its own first.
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

/// The window's drop target: it sets what every one of Quiet's targets does.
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

    static func dismantleUIView(_ mark: Mark, coordinator: ()) { mark.leave() }

    final class Mark: UIView {
        private weak var host: UIWindow?
        private var interaction: UIDropInteraction?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window !== host else { return }
            leave()
            guard let window else { return }
            interaction = QuietMacDrops.shared.watch(window)
            host = window
        }

        func leave() {
            if let interaction { host?.removeInteraction(interaction) }
            interaction = nil
            host = nil
        }
    }
}

/// What a drop on one of Quiet's targets does, whichever took it.
@MainActor
final class QuietMacDrops: NSObject, UIDropInteractionDelegate {
    static let shared = QuietMacDrops()

    var isEnabled = false
    var onDrop: ([NSItemProvider]) -> Void = { _ in }
    var onTarget: (Bool) -> Void = { _ in }

    /// Makes the view a target. The transcript asks for one: it is what a
    /// picture is most often dropped on, and it stands under SwiftUI's own.
    @discardableResult
    func watch(_ view: UIView) -> UIDropInteraction {
        let interaction = UIDropInteraction(delegate: self)
        view.addInteraction(interaction)
        return interaction
    }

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
