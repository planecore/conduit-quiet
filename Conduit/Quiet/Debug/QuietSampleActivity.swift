#if DEBUG
import ActivityKit
import Foundation

/// `-QUIET_UI_TEST_ACTIVITY running` (or `finished`): the Lock Screen's
/// card for a made-up turn.
@MainActor enum QuietSampleActivity {
    static func show() {
        guard QuietUITestFixture.isEnabled, let kind = UserDefaults.standard.string(forKey: "QUIET_UI_TEST_ACTIVITY") else { return }
        Task {
            for activity in Activity<HermesTurnAttributes>.activities { await activity.end(nil, dismissalPolicy: .immediate) }
            // Its face is kept a few seconds after the app opens.
            try? await Task.sleep(for: .seconds(6))
            let dashboard = QuietUITestFixture.dashboardID.uuidString
            let start = Date().addingTimeInterval(-134)
            let attributes = HermesTurnAttributes(
                chatTitle: "Compare every ferry to Orkney that takes a bike", startedAt: start, language: "en",
                link: URL(string: "conduit://session/sample?profile=default&dashboard=\(dashboard)")!, sessionIDs: ["sample"],
                profileName: "Juniper", dashboardID: dashboard
            )
            let running = HermesTurnAttributes.ContentState(phase: .tool, tool: .web, tools: 7)
            let activity = try? Activity.request(attributes: attributes, content: .init(state: running, staleDate: nil))
            guard kind == "finished" else { return }
            await activity?.end(.init(state: .init(phase: .done, tools: 9, endedAt: .now), staleDate: nil), dismissalPolicy: .default)
        }
    }
}
#endif
