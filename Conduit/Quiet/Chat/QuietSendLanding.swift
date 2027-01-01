import QuartzCore
import UIKit

/// A send is one move. The keyboard goes at the tap, as upstream's does, and
/// the chat keeps still under it until the message is in it; then the chat
/// takes the message to the top (TranscriptScroller's landing), on the
/// keyboard's own curve (`QuietGlide`). Upstream follows the chat's end
/// meanwhile: down with the keyboard, up for "typing", up for the message,
/// and only then to the top.
@MainActor
final class QuietSendLanding {
    static let shared = QuietSendLanding()

    /// A send was tapped and its message isn't at the top yet. Not for long:
    /// one that brings no message leaves the chat to its usual ways.
    private var comingUntil: Date?
    var isComing: Bool { holds > 0 || (comingUntil.map { $0 > Date() } ?? false) }
    static let patience: TimeInterval = 0.7
    /// Sends still waiting on something before their message is made.
    private var holds = 0
    /// Told as each send begins, before its message is made: the scroller
    /// notes the chat's last message then (`quietSendBegan`).
    var began: (() -> Void)?

    func sendBegan() {
        if !isComing { began?() }
        comingUntil = Date(timeIntervalSinceNow: Self.patience)
    }

    /// A send that has to wait before its message is made (someone named in
    /// it is shared first, for up to three seconds) is coming for as long:
    /// the clock alone ran out, the chat went back to its end with room
    /// kept for a keyboard that had gone, and the message came up in the
    /// middle of it.
    func waiting<Result>(_ work: () async -> Result) async -> Result {
        holds += 1
        defer {
            holds -= 1
            comingUntil = Date(timeIntervalSinceNow: Self.patience)
        }
        return await work()
    }

    /// The chat is taking the sent message to the top.
    func landed() { comingUntil = nil }
}

/// The transcript's own move to a place, frame by frame, on the curve the
/// keyboard leaves by: UIKit's animated scroll has another, and is cut short
/// when the keyboard changes the insets under it.
@MainActor
final class QuietGlide: NSObject {
    /// Within TranscriptScroller.latestAnimationDuration, which pins once it
    /// is over, with a frame or two to spare for a late start.
    static let duration: TimeInterval = 0.35
    static var isUsed: Bool { QuietPreference.isOn && !QuietMac.isMac }

    private var link: CADisplayLink?
    private var from: CGFloat = 0
    private var to: CGFloat = 0
    private var began: CFTimeInterval = 0
    private var step: ((CGFloat) -> Void)?

    func start(from: CGFloat, to: CGFloat, step: @escaping (CGFloat) -> Void) {
        stop()
        self.from = from
        self.to = to
        self.step = step
        began = 0
        let link = CADisplayLink(target: self, selector: #selector(tick))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    /// On its way to that very place: it gets there by itself.
    func isHeading(to place: CGFloat) -> Bool { link != nil && abs(to - place) < 0.5 }

    func stop() {
        link?.invalidate()
        link = nil
        step = nil
    }

    @objc private func tick(_ link: CADisplayLink) {
        // From the first frame drawn: a busy one before it isn't lost time.
        if began == 0 { began = link.timestamp }
        let part = (link.targetTimestamp - began) / Self.duration
        guard part < 1 else {
            let step = step
            stop()
            step?(to)
            return
        }
        step?(from + (to - from) * Self.progress(max(0, part)))
    }

    /// The keyboard's spring (mass 3, stiffness 1000, damping 500, which is
    /// critically damped), ending on the dot.
    static func progress(_ part: Double) -> Double {
        guard part < 1 else { return 1 }
        let rate = (1000.0 / 3).squareRoot() * duration
        func spring(_ time: Double) -> Double { 1 - (1 + rate * time) * exp(-rate * time) }
        return spring(part) / spring(1)
    }
}
