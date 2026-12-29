import UIKit

/// A trackpad's swipe on a Mac, measured by the app itself.
///
/// UIKit works out how fast a swipe was from the scroll events it is handed.
/// When the app is busy as a swipe starts (a row with a table in it is being
/// drawn), the trackpad's events wait, and macOS hands them over as one: a
/// few hundred points within a millisecond or two. UIKit took that for a
/// flick ten times as fast as the fingers were and sent the chat to its top
/// or its end, sometimes within a frame. A quick swipe felt like a snap
/// there, the more so the heavier the chat.
///
/// The transcript tells this when fingers come down, of every scrolled frame
/// and when they lift. From those it knows how far the chat really moved in
/// how long, the wait included, and where a flick that fast would come to
/// rest. A glide UIKit aims far past that is brought back to it.
@MainActor
final class QuietFlick {
    static var isUsed: Bool { QuietPreference.isOn && QuietMac.isMac }

    struct Sample: Equatable {
        /// When, in seconds.
        var at: CFTimeInterval
        var y: CGFloat
    }

    private var samples: [Sample] = []
    private static let kept = 48
    /// Where the chat was as the fingers came down, and when.
    private var touch: Sample?
    /// The fingers lifted, or only rested on the trackpad and moved on.
    private var lifted: (at: CFTimeInterval, moved: Bool)?
    /// Fingers that rest on the trackpad before they swipe begin twice: the
    /// second beginning within this long belongs to the first.
    private static let sameTouch: CFTimeInterval = 0.25

    func began(at y: CGFloat) {
        QuietMainThreadRests.shared.watch()
        let now = CACurrentMediaTime()
        if let lifted, !lifted.moved, now - lifted.at < Self.sameTouch, touch != nil {
            self.lifted = nil
            return
        }
        lifted = nil
        // Events that waited for the main thread were made when the wait
        // began, not when they are read.
        touch = Sample(at: min(now, QuietMainThreadRests.shared.lastWoke), y: y)
    }

    func ended(moved: Bool) {
        lifted = (CACurrentMediaTime(), moved)
    }

    func scrolled(to y: CGFloat) {
        samples.append(Sample(at: CACurrentMediaTime(), y: y))
        if samples.count > Self.kept { samples.removeFirst(samples.count - Self.kept) }
    }

    /// Where the glide should end instead of `proposed`, or nil to leave it.
    /// `velocity` is UIKit's, in points a millisecond.
    func rest(from y: CGFloat, velocity: CGFloat, proposed: CGFloat, within range: ClosedRange<CGFloat>) -> CGFloat? {
        guard let touch else { return nil }
        let honest = Self.velocity(at: Sample(at: CACurrentMediaTime(), y: y), since: touch, samples: samples)
        return Self.rest(from: y, velocity: velocity, honest: honest, proposed: proposed, within: range)
    }

    // MARK: The sums, apart from the clock

    /// A longer swipe is measured over its last stretch: it may have sped up.
    static let window: CFTimeInterval = 0.07
    /// No swipe is taken for shorter than a frame.
    static let shortest: CFTimeInterval = 0.016

    /// How fast the chat moved, in points a millisecond: over the whole swipe
    /// while that is short, over its last stretch otherwise. The time between
    /// two frames counts whole, however long: that is where a wait is.
    static func velocity(at now: Sample, since touch: Sample, samples: [Sample]) -> CGFloat {
        var from = touch
        if now.at - touch.at > window,
           let before = samples.last(where: { $0.at >= touch.at && $0.at <= now.at - window }) {
            from = before
        }
        return (now.y - from.y) / CGFloat(max(now.at - from.at, shortest) * 1_000)
    }

    /// UIKit's own glide for a flick, measured on a Mac: it goes further for
    /// each point a millisecond the faster the flick is.
    static func glide(at velocity: CGFloat) -> CGFloat {
        velocity * (190 + 14 * abs(velocity))
    }

    /// The flick UIKit read may be this much faster than the one measured
    /// before it is doubted: a swipe speeds up towards its end, and the
    /// measure is an average. Only a reading out of all proportion is
    /// brought back: an ordinary flick keeps the glide UIKit gives it.
    static let leeway: CGFloat = 2.5
    /// A doubted flick glides as one this much faster than was measured.
    static let benefit: CGFloat = 2
    /// No trackpad swipe is faster than this: the fastest measured without a
    /// wait were around 12.
    static let fastest: CGFloat = 14

    static func rest(from y: CGFloat, velocity: CGFloat, honest: CGFloat, proposed: CGFloat,
                     within range: ClosedRange<CGFloat>) -> CGFloat? {
        guard abs(velocity) > 1 else { return nil }
        // A chat past one of its ends is UIKit's to bring back, unless the
        // swipe heads back in: from a bounce at the end, the worst of these
        // crossed the whole chat.
        let headsIn = (y > range.upperBound && velocity < 0) || (y < range.lowerBound && velocity > 0)
        guard range.contains(y) || headsIn else { return nil }
        // Going the way UIKit says, as fast as was measured; a chat that in
        // truth went the other way, or nowhere, hardly glides at all.
        let measured = honest * velocity > 0 ? abs(honest) : 0
        guard abs(velocity) > measured * leeway + 2 else { return nil }
        let allowed = (velocity < 0 ? -1 : 1) * min(measured * benefit + 0.5, fastest)
        let start = min(max(y, range.lowerBound), range.upperBound)
        let rest = min(max(start + glide(at: allowed), range.lowerBound), range.upperBound)
        // Never further than UIKit would have gone.
        guard abs(rest - y) < abs(proposed - y) - 1 else { return nil }
        return rest
    }
}

/// When the main thread last woke from a rest. A swipe's first frame that
/// comes long after it waited for the thread; one that comes right after it
/// did not. Costs nothing while the app idles: it is told only as the thread
/// wakes.
@MainActor
final class QuietMainThreadRests {
    static let shared = QuietMainThreadRests()

    private(set) var lastWoke = CACurrentMediaTime()
    private var observer: CFRunLoopObserver?

    func watch() {
        guard observer == nil else { return }
        let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.afterWaiting.rawValue, true, 0) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.lastWoke = CACurrentMediaTime() }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        self.observer = observer
    }
}
