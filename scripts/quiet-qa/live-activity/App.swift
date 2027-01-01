import ActivityKit
import SwiftUI

/// Shows its Live Activity as it opens.
@main
struct QuietLiveApp: App {
    @State private var status = "…"

    var body: some Scene {
        WindowGroup {
            Text(status).onAppear {
                guard Activity<QuietLiveAttributes>.activities.isEmpty else { return status = "showing" }
                do {
                    _ = try Activity.request(attributes: QuietLiveAttributes(),
                                             content: .init(state: .init(end: .now.addingTimeInterval(3 * 3600)), staleDate: nil))
                    status = "showing"
                } catch { status = "\(error)" }
            }
        }
    }
}
