import SwiftUI

extension View {
    /// Room over a sheet's first words where no bar stands above them: on a Duo
    /// the sheet's buttons go in the strip, and the page starts at its edge.
    func quietSheetMargins() -> some View { modifier(QuietSheetMargins()) }
}

private struct QuietSheetMargins: ViewModifier {
    @State private var hasBar = true

    func body(content: Content) -> some View {
        content
            .contentMargins(.top, hasBar ? 0 : 24, for: .scrollContent)
            .onGeometryChange(for: Bool.self) { $0.safeAreaInsets.top > 30 } action: { hasBar = $0 }
    }
}
