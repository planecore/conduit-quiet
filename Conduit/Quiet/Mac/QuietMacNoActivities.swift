#if targetEnvironment(macCatalyst)
import Foundation

// ActivityKit as the Mac app sees it: the system's needs a newer macOS than
// this app does, and upstream shows no Lock Screen cards on a Mac anyway
// (`LiveTurnActivities.isAvailable`). These names win over the framework's
// inside the module, so upstream's file builds as it is. Nothing makes one.

protocol ActivityAttributes: Codable, Sendable {
    associatedtype ContentState: Codable, Hashable, Sendable
}

enum ActivityState: Sendable { case active, stale, ended, dismissed }

struct ActivityUIDismissalPolicy: Sendable {
    static let immediate = Self()
    static let `default` = Self()
    static func after(_ date: Date) -> Self { Self() }
}

struct ActivityContent<State: Codable & Hashable & Sendable>: Sendable {
    let state: State
    let staleDate: Date?
    var relevanceScore = 0.0
}

struct ActivityAuthorizationInfo {
    let areActivitiesEnabled = false
}

struct PushType: Sendable { static let token = Self() }

final class Activity<Attributes: ActivityAttributes>: Identifiable, Sendable {
    struct Unavailable: Error {}

    let id = UUID().uuidString
    let attributes: Attributes
    let content: ActivityContent<Attributes.ContentState>
    var activityState: ActivityState { .ended }
    var pushToken: Data? { nil }

    private init(attributes: Attributes, content: ActivityContent<Attributes.ContentState>) {
        self.attributes = attributes
        self.content = content
    }

    static var activities: [Activity] { [] }
    static var activityUpdates: AsyncStream<Activity> { .init { $0.finish() } }
    static var pushToStartTokenUpdates: AsyncStream<Data> { .init { $0.finish() } }
    var pushTokenUpdates: AsyncStream<Data> { .init { $0.finish() } }
    var activityStateUpdates: AsyncStream<ActivityState> { .init { $0.finish() } }

    static func request(attributes: Attributes, content: ActivityContent<Attributes.ContentState>,
                        pushType: PushType? = nil) throws -> Activity { throw Unavailable() }
    func update(_ content: ActivityContent<Attributes.ContentState>) async {}
    func end(_ content: ActivityContent<Attributes.ContentState>?, dismissalPolicy: ActivityUIDismissalPolicy) async {}
}
#endif
