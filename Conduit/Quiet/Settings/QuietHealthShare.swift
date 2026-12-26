import SwiftUI

/// Everything Conduit can share from Apple Health: each kind of data, every
/// single reading, and as far back as Health goes.
enum QuietHealthShare {
    static let categories = Set(HealthCategory.allCases)
    static let detailed = categories.filter(\.hasDetailedReadings)
    static let history = HealthHistoryDepth.all

    static func isEverything(categories: Set<HealthCategory>, detailed: Set<HealthCategory>, history: HealthHistoryDepth) -> Bool {
        categories == Self.categories && detailed.isSuperset(of: Self.detailed) && history == Self.history
    }

    static func isEverything(_ preferences: HealthSyncPreferences) -> Bool {
        preferences.isOn && isEverything(categories: preferences.categories, detailed: preferences.detailed, history: preferences.history)
    }
}

/// "Allow all", where a choice of kinds is asked.
struct QuietHealthAllowAll: View {
    let isEverything: Bool
    let allow: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button("Allow all", systemImage: "checkmark.circle", action: allow)
                .frame(minHeight: 44)
                .disabled(isEverything)
                .accessibilityIdentifier("settings.health.allow-all")
            Text("Every kind of data below, each reading, and all of your history.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}
