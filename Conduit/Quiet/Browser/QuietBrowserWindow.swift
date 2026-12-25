import SwiftUI

/// Where the browser's window is on the server's screen. The stream is
/// always the whole screen, black around the window, and noVNC can't crop.
struct QuietBrowserWindow: Equatable {
    /// The server's screen, in its own pixels.
    let screen: CGSize
    /// The window on it, toolbar included.
    let frame: CGRect
    /// Nothing is drawn yet, so `frame` is only the whole screen.
    let isBlank: Bool

    /// Before anything is drawn: the whole of Camofox's usual screen.
    static let unknown = QuietBrowserWindow(
        screen: CGSize(width: 1920, height: 1080), frame: CGRect(x: 0, y: 0, width: 1920, height: 1080),
        isBlank: true
    )

    init(screen: CGSize, frame: CGRect, isBlank: Bool = false) {
        self.screen = screen
        self.frame = frame
        self.isBlank = isBlank
    }

    /// The page's answer: the screen's width and height, then the window's
    /// edges. Nothing drawn, or too little to be a window, is all of it.
    init?(_ numbers: [Double]) {
        guard numbers.count == 6, numbers[0] >= 100, numbers[1] >= 100 else { return nil }
        let whole = CGRect(x: 0, y: 0, width: numbers[0], height: numbers[1])
        let found = CGRect(
            x: numbers[2], y: numbers[3], width: numbers[4] - numbers[2], height: numbers[5] - numbers[3]
        ).intersection(whole)
        let isBlank = found.width < 100 || found.height < 100
        self.init(screen: whole.size, frame: isBlank ? whole : found, isBlank: isBlank)
    }

    var shape: CGFloat { frame.width / frame.height }

    /// The whole screen's size and place for the window to be `width` wide
    /// at the origin.
    func placed(width: CGFloat) -> CGRect {
        let scale = width / frame.width
        return CGRect(
            x: -frame.minX * scale, y: -frame.minY * scale,
            width: screen.width * scale, height: screen.height * scale
        )
    }
}

/// Follows the window as it is seen. One that reaches further, in any
/// direction, shows at once, as does the first on a blank screen. A smaller
/// one has to last, since a page can be black for a moment too.
struct QuietBrowserWindowFinder {
    private(set) var window: QuietBrowserWindow?
    private var smaller: QuietBrowserWindow?
    private var looks = 0

    static let looksNeeded = 6

    /// `isHeld` while a finger may be on the page: it doesn't shrink then,
    /// unless it was asked to (`isExpected`).
    mutating func see(_ seen: QuietBrowserWindow, isHeld: Bool, isExpected: Bool = false) {
        if let window, window.screen == seen.screen, !window.isBlank, seen.isBlank { return }
        guard let window, window.screen == seen.screen, !window.isBlank, !isExpected, window != seen,
              window.frame.contains(seen.frame) else {
            window = seen
            smaller = nil
            return
        }
        looks = smaller == seen ? looks + 1 : 1
        smaller = seen
        if looks >= Self.looksNeeded, !isHeld {
            self.window = seen
            smaller = nil
        }
    }
}

/// The browser's window alone, `width` wide. The web view holds the whole
/// screen at that scale and only the window's part of it shows, so noVNC
/// still maps every touch by itself.
struct QuietBrowserWindowView: View {
    let viewer: QuietBrowserViewer
    let window: QuietBrowserWindow
    let width: CGFloat

    var body: some View {
        let whole = window.placed(width: width)
        QuietBrowserScreen(viewer: viewer)
            .frame(width: whole.width, height: whole.height)
            .offset(x: whole.minX, y: whole.minY)
            .frame(width: width, height: width / window.shape, alignment: .topLeading)
            .clipped()
            .contentShape(Rectangle())
            .environment(\.layoutDirection, .leftToRight)
    }
}
