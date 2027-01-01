import Foundation

/// Messages on their way to Hermes: their files going up, or Hermes not
/// having said yet that it has them. A Mac's Quit waits for them
/// (`QuietMacQuit`): it cut a large file off after a second and a half.
@MainActor
enum QuietSendsUnderWay {
    private static var count = 0
    static var any: Bool { count > 0 }

    /// Call what it returns once, when the send is over either way.
    static func begin() -> () -> Void {
        count += 1
        var isOver = false
        return {
            guard !isOver else { return }
            isOver = true
            count -= 1
        }
    }

    /// Waits while `isUnderWay`, and no longer than `limit`: what is still
    /// going then comes back as a draft, as it does after a crash.
    static func wait(limit: Duration, every pause: Duration = .milliseconds(200),
                     isUnderWay: () -> Bool) async {
        let end = ContinuousClock.now + limit
        while isUnderWay(), ContinuousClock.now < end {
            guard (try? await Task.sleep(for: pause)) != nil else { return }
        }
    }
}
