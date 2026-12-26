import SwiftUI

extension View {
    /// A sheet's buttons, once it is on the screen. Before that it has no bar
    /// of its own, and iOS puts them in the bar of the page that opens it.
    func quietSheetToolbar(@ToolbarContentBuilder _ items: @escaping () -> some ToolbarContent) -> some View {
        modifier(QuietSheetToolbar(items: items))
    }
}

private struct QuietSheetToolbar<Items: ToolbarContent>: ViewModifier {
    @ToolbarContentBuilder let items: () -> Items

    @State private var isOnScreen = !QuietPreference.isOn

    func body(content: Content) -> some View {
        content
            .toolbar { if isOnScreen { items() } }
            .background {
                if !isOnScreen { WindowProbe { isOnScreen = true }.accessibilityHidden(true) }
            }
    }
}

/// Says when it comes into a window.
private struct WindowProbe: UIViewRepresentable {
    let arrived: () -> Void

    func makeUIView(context: Context) -> Probe { Probe(arrived: arrived) }
    func updateUIView(_ view: Probe, context: Context) {}

    final class Probe: UIView {
        private let arrived: () -> Void

        init(arrived: @escaping () -> Void) {
            self.arrived = arrived
            super.init(frame: .zero)
            isUserInteractionEnabled = false
        }

        required init?(coder: NSCoder) { nil }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil else { return }
            DispatchQueue.main.async(execute: arrived)
        }
    }
}
