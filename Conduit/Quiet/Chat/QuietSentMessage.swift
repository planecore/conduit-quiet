import UIKit

/// A sent message coming into the chat: a short fade as it rises the last few
/// points to its place.
@MainActor
enum QuietSentMessage {
    static let duration: CFTimeInterval = 0.18
    static let rise: CGFloat = 10

    static func arrive(_ cell: UIView, reduceMotion: Bool) {
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        let rise = CABasicAnimation(keyPath: "transform.translation.y")
        rise.fromValue = Self.rise
        rise.toValue = 0
        let arrival = CAAnimationGroup()
        arrival.animations = reduceMotion ? [fade] : [fade, rise]
        arrival.duration = duration
        arrival.timingFunction = CAMediaTimingFunction(name: .easeOut)
        // The key the drip hides a row with, which a cell given to another
        // row is cleared of.
        cell.layer.add(arrival, forKey: SentBubbleFlight.awayKey)
    }
}
