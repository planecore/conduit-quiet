import SwiftUI

/// What shows only once it has been needed for a moment. The composer's
/// "Sending…" line is up for a quarter of a second at most sends: there and
/// gone, it made the field a line taller and shorter each time.
struct QuietPatient<Content: View>: View {
    var after: Duration = .milliseconds(900)
    @ViewBuilder let content: Content

    @State private var isDue = false

    var body: some View {
        ZStack { if isDue { content } }
            .task {
                guard (try? await Task.sleep(for: after)) != nil else { return }
                isDue = true
            }
    }
}
