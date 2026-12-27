import SwiftUI

/// A Mac's toolbar keeps a button dimmed that was disabled when it came up,
/// even once it can be used. Such a button stays enabled there, shows by its
/// own look that it can't be used, and does nothing when pressed.
/// An X on a sheet of upstream's that has none: on a phone it is swiped
/// away, and on a Mac only Escape would close it.
struct QuietMacSheetClose: ViewModifier {
    let close: () -> Void

    func body(content: Content) -> some View {
        if QuietMacToolbar.keepsButtonsEnabled {
            content
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .topBarTrailing) { QuietDoneButton(action: close) } }
        } else {
            content
        }
    }
}

enum QuietMacToolbar {
    static var keepsButtonsEnabled: Bool {
        #if targetEnvironment(macCatalyst)
        QuietPreference.isOn
        #else
        false
        #endif
    }
}
