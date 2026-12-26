import SwiftUI

/// Closes a sheet: a plain X. Conduit's own interface keeps its "Done".
struct QuietDoneButton: View {
    let action: () -> Void

    var body: some View {
        if QuietPreference.isOn {
            Button("Close", systemImage: "xmark", action: action)
                .labelStyle(.iconOnly)
                .tint(QuietTheme.textPrimary)
        } else {
            Button("Done", action: action)
        }
    }
}
