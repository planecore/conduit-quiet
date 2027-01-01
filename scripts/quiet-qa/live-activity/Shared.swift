import ActivityKit
import Foundation

struct QuietLiveAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable { var end: Date }
}
