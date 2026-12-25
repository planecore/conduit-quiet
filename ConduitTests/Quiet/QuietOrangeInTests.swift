import SwiftUI

/// Tests see both SwiftUI's `.orange` and the app's (QuietOrange.swift). This
/// one stands in front of both, so upstream's tests compile unchanged.
extension ShapeStyle where Self == Color {
    static var orange: Color { Color(uiColor: .systemOrange) }
}

extension Color {
    static var orange: Color { Color(uiColor: .systemOrange) }
}
