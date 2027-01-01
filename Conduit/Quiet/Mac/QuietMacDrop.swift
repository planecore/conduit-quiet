import SwiftUI
import UIKit
import WebKit

/// Which drags over the window are the chat's to take (`QuietMacDropShield`).
@MainActor
enum QuietMacDropRule {
    /// `under` is the view a click there would reach.
    static func chatTakes(over under: UIView?, isOwnDrag: Bool) -> Bool {
        // A row of the sidebar on its way to another place, a picture on its
        // way out of a message: whoever began it takes it back.
        if isOwnDrag { return false }
        var view = under
        var isOnAPage = false
        while let here = view {
            // The field takes words as words, and files too.
            if let field = here as? UITextView, field.isEditable { return false }
            if here is UITextField { return false }
            if here is WKWebView { isOnAPage = true }
            // A page in a message is a part of the chat.
            if here is TranscriptCollectionView { return true }
            view = here.superview
        }
        // A Library app has places of its own for a file.
        return !isOnAPage
    }
}

#if targetEnvironment(macCatalyst)
/// Files dropped anywhere in the window go to the chat. Whether a drop
/// reached a target depended on what lay under the pointer: SwiftUI looks
/// for a drag's view in its own way, and over a table, a bubble or the
/// sidebar no target of the chat's was ever given the file, though each was
/// asked and said yes. A clear view over the page takes them all
/// (`QuietMacDropShield`) but what belongs to a field, to a page or to the
/// app itself (`QuietMacDropRule`).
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
        mark.drops.isEnabled = isEnabled
        mark.drops.onDrop = onDrop
        mark.drops.onTarget = onTarget
    }

    static func dismantleUIView(_ mark: Mark, coordinator: ()) { mark.shield.removeFromSuperview() }

    final class Mark: UIView {
        /// The window's own: a file goes to the chat of the window it is
        /// dropped on, not to the one drawn last.
        let drops = QuietMacDrops()
        private(set) lazy var shield = QuietMacDropShield(drops: drops)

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
    private let drops: QuietMacDrops

    init(drops: QuietMacDrops) {
        self.drops = drops
        super.init(frame: .zero)
        backgroundColor = .clear
        accessibilityElementsHidden = true
        addInteraction(UIDropInteraction(delegate: drops))
    }

    required init?(coder: NSCoder) { nil }

    /// UIKit has no public name for a drag's event.
    private static func isDrag(_ event: UIEvent) -> Bool { String(describing: type(of: event)).contains("Drag") }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        guard let event, Self.isDrag(event), let page = superview else { return false }
        return QuietMacDropRule.chatTakes(over: page.hitTest(convert(point, to: page), with: nil),
                                          isOwnDrag: drops.ownDrag != nil)
    }
}

/// What a drop on one of Quiet's targets does, whichever took it.
@MainActor
final class QuietMacDrops: NSObject, UIDropInteractionDelegate {
    var isEnabled = false
    var onDrop: ([NSItemProvider]) -> Void = { _ in }
    var onTarget: (Bool) -> Void = { _ in }

    /// The app's own drag, for as long as it goes on. The shield is asked
    /// where a drag is before it is told whose: the first one it is told
    /// of it turns down, and from then on it lets that drag through.
    private(set) weak var ownDrag: (any UIDragSession)?

    func dropInteraction(_ interaction: UIDropInteraction, canHandle session: any UIDropSession) -> Bool {
        if let own = session.localDragSession {
            ownDrag = own
            return false
        }
        return isEnabled && session.items.contains { AttachmentDrop.takes($0.itemProvider) }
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
