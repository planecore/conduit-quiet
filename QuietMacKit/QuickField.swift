import AppKit

/// Where the words go: it grows with them, and takes files and pictures by
/// paste as the panel does by drop.
final class QuickField: NSTextView {
    var placeholder = "" {
        didSet {
            guard placeholder != oldValue else { return }
            needsDisplay = true
            setAccessibilityLabel(placeholder)
            setAccessibilityPlaceholderValue(placeholder)
        }
    }
    var tookFiles: (([QuietKitFile]) -> Void)?

    static func make() -> QuickField {
        // Its layout made by AppKit: with one made here the words weren't
        // drawn in a Catalyst process, and the cursor moved alone.
        let field = QuickField(frame: .zero)
        field.textContainer?.widthTracksTextView = true
        field.textContainer?.lineFragmentPadding = 0
        field.isRichText = false
        field.allowsUndo = true
        field.drawsBackground = false
        field.textContainerInset = .zero
        field.isVerticallyResizable = true
        field.isHorizontallyResizable = false
        field.textColor = .labelColor
        field.isAutomaticQuoteSubstitutionEnabled = false
        field.isAutomaticDashSubstitutionEnabled = false
        // Its button would stand on the bot's picture.
        if #available(macOS 15.0, *) { field.writingToolsBehavior = .none }
        field.focusRingType = .none
        return field
    }

    /// As tall as its words, one line at least.
    var wordsHeight: CGFloat {
        guard let layoutManager, let textContainer else { return 0 }
        layoutManager.ensureLayout(for: textContainer)
        let line = layoutManager.defaultLineHeight(for: font ?? .systemFont(ofSize: 18))
        return ceil(max(line, layoutManager.usedRect(for: textContainer).height))
    }

    /// Each paragraph stands on the side its words start at.
    func turnParagraphs() {
        guard let textStorage, textStorage.length > 0, !hasMarkedText() else { return }
        let text = string as NSString
        var at = 0
        while at < text.length {
            let range = text.paragraphRange(for: NSRange(location: at, length: 0))
            at = NSMaxRange(range)
            guard let direction = Direction.of(text.substring(with: range)) else { continue }
            let now = textStorage.attribute(.paragraphStyle, at: range.location, effectiveRange: nil) as? NSParagraphStyle
            guard now?.baseWritingDirection != direction else { continue }
            let style = NSMutableParagraphStyle()
            style.baseWritingDirection = direction
            textStorage.addAttribute(.paragraphStyle, value: style, range: range)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard string.isEmpty, !hasMarkedText() else { return }
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        style.alignment = userInterfaceLayoutDirection == .rightToLeft ? .right : .left
        (placeholder as NSString).draw(in: bounds, withAttributes: [
            .font: font ?? .systemFont(ofSize: 18), .foregroundColor: NSColor.placeholderTextColor, .paragraphStyle: style,
        ])
    }

    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
        needsDisplay = true
    }

    override func paste(_ sender: Any?) {
        if let files = PastedFiles.read(.general) { tookFiles?(files) } else { pasteAsPlainText(sender) }
    }

    /// The panel takes what is dropped; the field, dropped words alone.
    override var acceptableDragTypes: [NSPasteboard.PasteboardType] { [.string] }
}

/// Files and pictures on a pasteboard. Words stay words: a copy from a page
/// or a document brings a picture of itself along.
enum PastedFiles {
    static let types: [NSPasteboard.PasteboardType] = [.fileURL, .png, .tiff]
        + NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) }

    static func read(_ board: NSPasteboard) -> [QuietKitFile]? {
        let urls = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        if !urls.isEmpty { return urls.map { QuietKitFile(path: $0.path, name: $0.lastPathComponent) } }
        guard board.string(forType: .string) == nil else { return nil }
        guard let picture = board.data(forType: .png)
                ?? board.data(forType: .tiff).flatMap(NSBitmapImageRep.init(data:))?.representation(using: .png, properties: [:])
        else { return nil }
        let url = place(for: "Picture.png")
        guard (try? picture.write(to: url, options: .atomic)) != nil else { return nil }
        return [QuietKitFile(path: url.path, name: "Picture.png", isCopy: true)]
    }

    static func place(for name: String) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString)-\(name)")
    }

    /// Files an app makes only once they are dropped, as Photos and Mail do.
    static func promised(_ board: NSPasteboard, _ done: @escaping @MainActor ([QuietKitFile]) -> Void) -> Bool {
        let promises = board.readObjects(forClasses: [NSFilePromiseReceiver.self]) as? [NSFilePromiseReceiver] ?? []
        guard !promises.isEmpty else { return false }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        guard (try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)) != nil else { return false }
        for promise in promises {
            promise.receivePromisedFiles(atDestination: folder, operationQueue: .main) { url, error in
                guard error == nil else { return }
                MainActor.assumeIsolated { done([QuietKitFile(path: url.path, name: url.lastPathComponent, isCopy: true)]) }
            }
        }
        return true
    }
}
