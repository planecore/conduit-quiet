import SwiftUI

/// Upstream marks what waits or warns in orange all over the app. These two
/// stand in front of SwiftUI's own names inside this target, so those views
/// take Quiet's accent without an edit in each of them; in the full UI they
/// are SwiftUI's orange. A color somebody picks, and a chart's palette, ask
/// for `systemOrange` by name.
extension ShapeStyle where Self == Color {
    static var orange: Color { QuietPreference.isOn ? QuietTheme.accent : Color(uiColor: .systemOrange) }
}

extension Color {
    static var orange: Color { QuietPreference.isOn ? QuietTheme.accent : Color(uiColor: .systemOrange) }
}
