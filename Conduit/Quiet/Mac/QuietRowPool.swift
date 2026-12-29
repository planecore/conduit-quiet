import SwiftUI
import UIKit

/// The built views of rows that scrolled out of sight on a Mac, kept for
/// when they scroll back.
///
/// A transcript's cell is reused for whichever row comes on screen next, and
/// upstream has the cell's one hosting controller draw the new row in place
/// of the old: SwiftUI takes the old row's views down and builds the new
/// row's from nothing, measures them and sets their text, all inside the
/// frame the row appears in. A Mac's profile of someone swiping up and down
/// a chat (2026-12-29) had a hundred frames late in forty seconds for it,
/// four seconds in all, the worst a sixth of a second.
///
/// Here the row leaving a cell takes its hosting controller with it, and a
/// row coming back takes its own again: built, measured and drawn already.
/// Only a row seen for the first time is built. The rows kept are the latest
/// few screens of them; the oldest are let go.
@MainActor
final class QuietRowPool {
    static var isUsed: Bool { QuietPreference.isOn && QuietMac.isMac }

    typealias Hosting = UIHostingController<TranscriptCellRoot>

    /// Oldest first.
    private var kept: [(id: String, hosting: Hosting)] = []
    /// A row's layers stay in memory while it is kept: so many rows, and no
    /// more than so many points of them one under another.
    static let mostRows = 96
    static let mostHeight: CGFloat = 30_000

    var count: Int { kept.count }

    func has(_ id: String) -> Bool { kept.contains { $0.id == id } }

    /// Room for rows built ahead of their turn, short of what the rows that
    /// were on screen may take.
    var hasRoomAhead: Bool {
        kept.count < Self.mostRows - 12 && kept.reduce(0) { $0 + $1.hosting.view.bounds.height } < Self.mostHeight * 0.8
    }

    /// `hosting` was built for a row near the screen before the row was
    /// scrolled to (`buildAheadSoon`): the first to go when room runs out.
    func keepAhead(_ hosting: Hosting, for id: String) {
        guard !has(id) else { return discard(hosting) }
        kept.insert((id, hosting), at: 0)
    }

    // MARK: Building ahead

    /// The rows near the screen are built and measured while the chat stands
    /// still, a row at a time with the main thread given back between them,
    /// the ones the reader is heading for first: a row scrolled to for the
    /// first time is then there already. What was left of the stutter once
    /// rows were kept was these first visits: a row is measured once each
    /// time its chat opens, which cost as much as building it, inside the
    /// swipe that brought it up. A row there is no room to keep is still
    /// measured, and let go.
    private var ahead: Task<Void, Never>?
    static let settles: Duration = .milliseconds(200)
    /// How far from the screen rows are built, in rows.
    static let reach = 40

    /// `next` builds one row and says whether there may be another.
    func buildAheadSoon(_ next: @escaping @MainActor () -> Bool) {
        ahead?.cancel()
        ahead = Task { @MainActor in
            try? await Task.sleep(for: Self.settles)
            while !Task.isCancelled, next() {
                try? await Task.sleep(for: .milliseconds(8))
            }
        }
    }

    /// `hosting` drew the row `id` in a cell that now shows another.
    func keep(_ hosting: Hosting, for id: String) {
        hosting.view.removeFromSuperview()
        for old in kept where old.id == id { discard(old.hosting) }
        kept.removeAll { $0.id == id }
        kept.append((id, hosting))
        trim()
    }

    /// The row's own hosting controller, if it is kept: the caller shows it.
    func take(_ id: String) -> Hosting? {
        guard let index = kept.firstIndex(where: { $0.id == id }) else { return nil }
        return kept.remove(at: index).hosting
    }

    /// The transcript's rows are now these: the others' views go.
    func keepOnly(_ ids: Set<String>) {
        for old in kept where !ids.contains(old.id) { discard(old.hosting) }
        kept.removeAll { !ids.contains($0.id) }
    }

    func empty() {
        ahead?.cancel()
        for old in kept { discard(old.hosting) }
        kept = []
    }

    private func trim() {
        var height = kept.reduce(0) { $0 + $1.hosting.view.bounds.height }
        while kept.count > Self.mostRows || (height > Self.mostHeight && kept.count > 1) {
            let old = kept.removeFirst()
            height -= old.hosting.view.bounds.height
            discard(old.hosting)
        }
    }

    private func discard(_ hosting: Hosting) {
        hosting.willMove(toParent: nil)
        hosting.view.removeFromSuperview()
        hosting.removeFromParent()
    }
}
