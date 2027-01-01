import AppKit

/// An answer's Markdown as the system's own text, small enough for a panel:
/// headings, lists, quotes, code and tables, each paragraph going the way
/// its own words do.
enum AnswerText {
    static func make(_ markdown: String, size: CGFloat) -> NSAttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .full, failurePolicy: .returnPartiallyParsedIfPossible)
        guard let parsed = try? AttributedString(markdown: markdown, options: options) else {
            return NSAttributedString(string: markdown, attributes: [.font: NSFont.systemFont(ofSize: size), .foregroundColor: NSColor.labelColor])
        }
        var writer = Writer(size: size)
        var block: [Inline] = []
        var current: PresentationIntent?
        for run in parsed.runs {
            if run.presentationIntent != current, !block.isEmpty {
                writer.write(block, as: current)
                block = []
            }
            current = run.presentationIntent
            block.append(Inline(text: String(parsed[run.range].characters), intent: run.inlinePresentationIntent ?? [], link: run.link))
        }
        if !block.isEmpty { writer.write(block, as: current) }
        return writer.finished()
    }

    fileprivate struct Inline {
        let text: String
        let intent: InlinePresentationIntent
        let link: URL?
    }

    private struct Writer {
        let size: CGFloat
        private var out = NSMutableAttributedString()
        private var named: Set<Int> = []
        private var table: NSTextTable?
        private var tableID: Int?

        init(size: CGFloat) { self.size = size }

        mutating func write(_ inlines: [Inline], as intent: PresentationIntent?) {
            let style = NSMutableParagraphStyle()
            style.paragraphSpacing = size * 0.55
            style.lineSpacing = size * 0.12
            var font = NSFont.systemFont(ofSize: size)
            var color = NSColor.labelColor
            var mark = ""
            var depth = 0
            var isCode = false
            var item: (id: Int, ordinal: Int)?
            var isOrdered = false
            for part in intent?.components ?? [] {
                switch part.kind {
                case .header(let level):
                    font = .systemFont(ofSize: size * (level == 1 ? 1.3 : level == 2 ? 1.15 : 1), weight: .semibold)
                    style.paragraphSpacingBefore = out.length == 0 ? 0 : size * 0.4
                case .codeBlock: isCode = true
                case .blockQuote:
                    color = .secondaryLabelColor
                    depth += 1
                case .listItem(let ordinal): if item == nil { item = (part.identity, ordinal) }
                case .orderedList:
                    if depth == 0 || item != nil, !isOrdered, mark.isEmpty { mark = "o" }
                    isOrdered = true
                    depth += 1
                case .unorderedList:
                    if mark.isEmpty { mark = "u" }
                    depth += 1
                case .thematicBreak: color = .tertiaryLabelColor
                default: break
                }
            }
            if let cell = cell(in: intent, style: style) {
                if cell.isHeader { font = .systemFont(ofSize: size, weight: .semibold) }
            } else {
                if table != nil { style.paragraphSpacingBefore = size * 0.55 }
                table = nil
                tableID = nil
            }
            let step = size * 1.6
            style.headIndent = CGFloat(depth) * step
            style.firstLineHeadIndent = style.headIndent
            // Left to itself a paragraph runs its own way but stands at the
            // app's side.
            style.baseWritingDirection = Direction.of(inlines.lazy.map(\.text).joined()) ?? .natural
            let text = NSMutableAttributedString()
            if let item, depth > 0, named.insert(item.id).inserted {
                style.firstLineHeadIndent = CGFloat(depth - 1) * step
                style.tabStops = [NSTextTab(textAlignment: .natural, location: style.headIndent)]
                style.paragraphSpacing = size * 0.25
                text.append(NSAttributedString(string: (mark == "o" ? "\(item.ordinal)." : "•") + "\t",
                                               attributes: [.font: font, .foregroundColor: NSColor.secondaryLabelColor]))
            }
            if isCode {
                font = .monospacedSystemFont(ofSize: size * 0.9, weight: .regular)
                style.baseWritingDirection = .leftToRight
                style.paragraphSpacingBefore = 0
                let frame = NSTextBlock()
                frame.backgroundColor = .quaternarySystemFill
                frame.setWidth(size * 0.7, type: .absoluteValueType, for: .padding)
                frame.setWidth(size * 0.5, type: .absoluteValueType, for: .margin, edge: .maxY)
                style.textBlocks = [frame]
                style.paragraphSpacing = 0
            }
            for inline in inlines {
                let words = isCode && inline.text.hasSuffix("\n") ? String(inline.text.dropLast()) : inline.text
                var attributes: [NSAttributedString.Key: Any] = [.font: Self.font(font, inline.intent), .foregroundColor: color]
                if inline.intent.contains(.strikethrough) { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
                if let link = inline.link, ["http", "https", "mailto"].contains(link.scheme?.lowercased()) { attributes[.link] = link }
                text.append(NSAttributedString(string: words, attributes: attributes))
            }
            // Ends its own paragraph, or a list's marks and a table's cells run on.
            text.append(NSAttributedString(string: "\n", attributes: [.font: font]))
            text.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: text.length))
            out.append(text)
        }

        private static func font(_ base: NSFont, _ intent: InlinePresentationIntent) -> NSFont {
            var font = base
            if intent.contains(.code) { font = .monospacedSystemFont(ofSize: base.pointSize * 0.92, weight: .regular) }
            if intent.contains(.stronglyEmphasized) { font = NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask) }
            if intent.contains(.emphasized) { font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask) }
            return font
        }

        private mutating func cell(in intent: PresentationIntent?, style: NSMutableParagraphStyle) -> (isHeader: Bool, Void)? {
            var column: Int?
            var row: Int?
            var isHeader = false
            var columns: (id: Int, count: Int)?
            for part in intent?.components ?? [] {
                switch part.kind {
                case .tableCell(let index): column = index
                case .tableRow(let index): row = index
                case .tableHeaderRow:
                    row = 0
                    isHeader = true
                case .table(let all): columns = (part.identity, all.count)
                default: break
                }
            }
            guard let column, let row, let columns else { return nil }
            if tableID != columns.id || table == nil {
                let made = NSTextTable()
                made.numberOfColumns = columns.count
                made.collapsesBorders = true
                // As wide as its words, as in the app.
                made.layoutAlgorithm = .automaticLayoutAlgorithm
                made.setContentWidth(99.5, type: .percentageValueType)
                space(size * 0.55)
                table = made
                tableID = columns.id
            }
            let block = NSTextTableBlock(table: table!, startingRow: row, rowSpan: 1, startingColumn: column, columnSpan: 1)
            block.setBorderColor(.separatorColor)
            block.setWidth(0.5, type: .absoluteValueType, for: .border)
            block.setWidth(size * 0.35, type: .absoluteValueType, for: .padding)
            style.textBlocks = [block]
            style.paragraphSpacing = 0
            return (isHeader, ())
        }

        /// Under what is written so far.
        private func space(_ points: CGFloat) {
            guard out.length > 0, let last = out.attribute(.paragraphStyle, at: out.length - 1, effectiveRange: nil) as? NSParagraphStyle,
                  last.textBlocks.isEmpty, let style = last.mutableCopy() as? NSMutableParagraphStyle else { return }
            style.paragraphSpacing = points
            let end = (out.string as NSString).paragraphRange(for: NSRange(location: out.length - 1, length: 1))
            out.addAttribute(.paragraphStyle, value: style, range: end)
        }

        func finished() -> NSAttributedString {
            let text = out
            // A cell's own ending is part of its table.
            if text.length > 0, (text.attribute(.paragraphStyle, at: text.length - 1, effectiveRange: nil) as? NSParagraphStyle)?.textBlocks.isEmpty != false {
                text.deleteCharacters(in: NSRange(location: text.length - 1, length: 1))
            }
            return text
        }
    }
}

/// The way words run, by the first letter that says.
enum Direction {
    static func of(_ words: some StringProtocol) -> NSWritingDirection? {
        for letter in words.unicodeScalars.prefix(400) {
            switch letter.value {
            case 0x0590...0x08FF, 0xFB1D...0xFDFF, 0xFE70...0xFEFF, 0x10800...0x10FFF, 0x1E800...0x1EFFF: return .rightToLeft
            case _ where letter.properties.isAlphabetic: return .leftToRight
            default: continue
            }
        }
        return nil
    }
}
