import Foundation

/// How long a folded turn worked, where Hermes gave no duration of its own.
/// Upstream takes the time from the turn's first step to its last: a line
/// that folds a job's report with the turn before it read "Worked for 9h
/// 5m 12s". A long wait between two steps is not work, so it isn't counted.
enum QuietWorkedTime {
    /// The longest pause between two steps that still counts as the same
    /// piece of work: the model thinking, a slow answer from the host.
    static let longestPause: TimeInterval = 10 * 60

    /// `whole` is the turn's own start to its end, when it has both.
    static func worked(whole: TimeInterval?, steps: [(start: Date, duration: TimeInterval)]) -> TimeInterval? {
        guard let active = active(steps) else { return whole }
        guard let whole else { return active }
        // The turn's own times, unless they hold a pause no step accounts for.
        return whole - active > longestPause ? active : whole
    }

    /// The steps' own time and the short pauses between them.
    static func active(_ steps: [(start: Date, duration: TimeInterval)]) -> TimeInterval? {
        let steps = steps.sorted { $0.start < $1.start }
        guard var end = steps.first.map({ $0.start.addingTimeInterval(max(0, $0.duration)) }) else { return nil }
        var total = max(0, steps[0].duration)
        for step in steps.dropFirst() {
            let pause = step.start.timeIntervalSince(end)
            if pause > 0, pause <= longestPause { total += pause }
            let stepEnd = step.start.addingTimeInterval(max(0, step.duration))
            if stepEnd > end {
                total += stepEnd.timeIntervalSince(max(end, step.start))
                end = stepEnd
            }
        }
        return total
    }
}
