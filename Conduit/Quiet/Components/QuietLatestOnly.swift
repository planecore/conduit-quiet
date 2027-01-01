import Foundation

/// One piece of work at a time, in the order asked for, and of those that
/// waited only the last: each sets the same thing at the host.
@MainActor
final class QuietLatestOnly {
    private var last: Task<Void, Never>?
    private var asks = 0

    /// Nil when a later one was asked for while this one waited its turn.
    func run<Result: Sendable>(_ work: @escaping @MainActor () async -> Result) async -> Result? {
        asks += 1
        let ask = asks
        let before = last
        let task = Task { () -> Result? in
            await before?.value
            guard ask == self.asks else { return nil }
            return await work()
        }
        last = Task { _ = await task.value }
        return await task.value
    }
}
