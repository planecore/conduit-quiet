import AppKit

/// Quick Chat: one field near the bottom of the screen, over whatever app is
/// in front, with the answer above it. The panel takes the keys without its
/// app coming forward, so the app in front stays there, and has them back as
/// the panel goes.
@MainActor
final class QuickPanel: NSObject, NSWindowDelegate, NSTextViewDelegate {
    /// What the panel stands on: the Mac, or a test's stand-in for it, where
    /// it is never seen and takes no keys.
    struct Stage {
        /// Each display's frame, and the part of it that is free.
        var displays: () -> [(frame: CGRect, visible: CGRect)] = { NSScreen.screens.map { ($0.frame, $0.visibleFrame) } }
        var pointer: () -> CGPoint = { NSEvent.mouseLocation }
        var isSeen = true
    }

    private let tell: (QuietKitEvent) -> Void
    private let stage: Stage
    private var state = QuietKitQuick()
    /// What is on screen, which for a hidden panel may be an older state.
    private var drawn: QuietKitQuick?
    /// Whose the words in the field are.
    private var words = QuietQuickWords()
    private var visible = CGRect.zero
    private var followsEnd = true
    private var isLayingOut = false

    var faces: [String: NSImage] = [:] { didSet { if window != nil { showBot() } } }

    private(set) var window: NSPanel?
    private let content = Content()
    let field = QuickField.make()
    private let fieldScroll = NSScrollView()
    private let bot = NSButton()
    private let send = NSButton()
    private let attach = NSButton()
    private let shoot = NSButton()
    private let who = NSButton()
    private let chat = NSButton()
    private let chips = NSStackView()
    private let problem = NSTextField(wrappingLabelWithString: "")
    private let line = NSBox()
    private let question = NSTextField(wrappingLabelWithString: "")
    let answer = NSTextView(frame: .zero)
    private let answerScroll = NSScrollView()
    private let working = NSProgressIndicator()
    private let status = NSTextField(wrappingLabelWithString: "")
    private let openApp = NSButton()
    private lazy var picture = ScreenPicture()
    /// A file or a picture is being chosen, somewhere else on the screen.
    private var choosing: Choosing?
    private let front = Front()
    private var cameBack = Date.distantPast
    private enum Choosing {
        case files(NSOpenPanel)
        case picture
    }
    private lazy var clicks = OutsideClicks(isInside: { [weak self] other in
        guard let self, let other else { return true }
        return other === self.window || other.level.rawValue > NSWindow.Level.popUpMenu.rawValue
    }, left: { [weak self] in self?.close() })

    private static let pad: CGFloat = 16
    private static let control: CGFloat = 32
    private static let tool: CGFloat = 28
    private static let radius: CGFloat = 26
    private static let tallestField: CGFloat = 190
    private static let tallestAnswer: CGFloat = 420

    init(stage: Stage = Stage(), tell: @escaping (QuietKitEvent) -> Void) {
        self.stage = stage
        self.tell = tell
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(displaysChanged),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    /// Said with whose things the panel holds right now.
    private func act(_ act: QuietKitQuickAct) { tell(.quick(act, of: words.owner)) }

    /// For what ends later: a file chosen or dropped now is for the one the
    /// panel is with now.
    private func actLater() -> (QuietKitQuickAct) -> Void {
        let owner = words.owner
        return { [tell] in tell(.quick($0, of: owner)) }
    }

    var isOpen: Bool { window?.isVisible == true }

    /// Made while nothing else happens, so the first time is as quick as the
    /// next ones.
    func prepare() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            guard let self, self.window == nil else { return }
            _ = self.build()
        }
    }

    func toggle() { isOpen ? close() : open() }

    func open() {
        // Called off, which brings the panel back.
        if case .picture = choosing { return picture.cancel() }
        let window = window ?? build()
        guard readDisplay(at: stage.pointer()) else { return }
        // First of all whose panel it is now: the words of another never
        // show, not for a moment.
        tell(.quickOpened)
        draw()
        bringUp(window)
    }

    private func bringUp(_ window: NSPanel) {
        window.orderFrontRegardless()
        guard stage.isSeen else { return }
        window.makeKey()
        window.makeFirstResponder(field)
        clicks.start()
    }

    private func readDisplay(at point: CGPoint) -> Bool {
        let displays = stage.displays()
        guard let index = QuietPanelPlacement.display(at: point, in: displays.map(\.frame)) else { return false }
        visible = displays[index].visible
        return true
    }

    /// One was taken away or changed its size, or the Dock moved.
    @objc private func displaysChanged() {
        guard isOpen, let window, readDisplay(at: CGPoint(x: window.frame.midX, y: window.frame.midY)) else { return }
        layOut()
    }

    func close() {
        if case .files(let files) = choosing {
            choosing = nil
            files.cancel(nil)
        }
        guard isOpen, let window else { return }
        clicks.stop()
        working.stopAnimation(nil)
        window.orderOut(nil)
        tell(.quickClosed)
    }

    func show(_ next: QuietKitQuick) {
        guard next != state else { return }
        if next.question != state.question { followsEnd = true }
        state = next
        if let text = words.take(next) { fill(text) }
        // Drawn as it opens; nothing is worked out for a closed panel.
        if isOpen { drawAndSay() }
    }

    private func fill(_ text: String) {
        // What an input method has half written belongs to the words before.
        if field.hasMarkedText() {
            field.inputContext?.discardMarkedText()
            field.unmarkText()
        }
        if field.string != text {
            field.string = text
            field.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
            field.turnParagraphs()
        }
        field.undoManager?.removeAllActions()
    }

    private func drawAndSay() {
        let old = drawn
        draw()
        guard let old else { return }
        if old.isWorking, !state.isWorking, !state.answer.isEmpty { say(answer.string) }
        if let waiting = state.waiting, old.waiting != waiting { say(waiting) }
        if let problem = state.problem, old.problem != problem { say(problem) }
    }

    private func say(_ words: String) {
        guard let window, stage.isSeen else { return }
        NSAccessibility.post(element: window, notification: .announcementRequested, userInfo: [
            .announcement: words, .priority: NSAccessibilityPriorityLevel.medium.rawValue,
        ])
    }

    // MARK: Made once

    private final class Window: NSPanel {
        weak var quick: QuickPanel?
        override var canBecomeKey: Bool { true }
        override var canBecomeMain: Bool { false }
        /// The app's own menus belong to its windows and don't reach here.
        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            quick?.took(event) == true || super.performKeyEquivalent(with: event)
        }
        override func cancelOperation(_ sender: Any?) { quick?.close() }
    }

    private final class Content: NSView {
        weak var quick: QuickPanel?
        override var isFlipped: Bool { true }

        /// Glass alone takes the colors of what is behind it, and the words
        /// were lost over a bright window. It gives the shadow its shape too.
        override var wantsUpdateLayer: Bool { true }
        override func updateLayer() {
            layer?.backgroundColor = (NSColor(named: "Quiet/background", bundle: .main) ?? .windowBackgroundColor).withAlphaComponent(0.84).cgColor
            layer?.cornerRadius = QuickPanel.radius
            layer?.cornerCurve = .continuous
        }
        override func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            needsDisplay = true
        }

        override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation { .copy }
        override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
            let board = sender.draggingPasteboard
            guard let quick else { return false }
            if let files = PastedFiles.read(board) {
                quick.act(.attach(files))
            } else if !PastedFiles.promised(board, quick.actLater()) {
                return false
            }
            quick.window?.makeKey()
            return true
        }
    }

    private func build() -> Window {
        let window = Window(contentRect: CGRect(x: 0, y: 0, width: QuietPanelPlacement.quickWidth, height: 60),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.quick = self
        window.delegate = self
        if !stage.isSeen {
            window.alphaValue = 0
            window.ignoresMouseEvents = true
        }
        window.level = .popUpMenu
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        window.hidesOnDeactivate = false
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.animationBehavior = .none
        window.isRestorable = false
        window.isExcludedFromWindowsMenu = true
        window.title = "Quick Chat"

        content.quick = self
        content.wantsLayer = true
        content.registerForDraggedTypes(PastedFiles.types)
        let back: NSView
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.cornerRadius = Self.radius
            glass.contentView = content
            back = glass
        } else {
            let blur = NSVisualEffectView()
            blur.material = .popover
            blur.state = .active
            blur.maskImage = Self.mask
            blur.addSubview(content)
            content.frame = blur.bounds
            content.autoresizingMask = [.width, .height]
            back = blur
        }
        // Cut to its shape: glass draws a little past its corners, and the
        // window's shadow went around that.
        let cut = NSView()
        cut.wantsLayer = true
        cut.layer?.cornerRadius = Self.radius
        cut.layer?.cornerCurve = .continuous
        cut.layer?.masksToBounds = true
        back.frame = cut.bounds
        back.autoresizingMask = [.width, .height]
        cut.addSubview(back)
        window.contentView = cut

        field.delegate = self
        field.tookFiles = { [weak self] in self?.act(.attach($0)) }
        Self.plain(fieldScroll, around: field)
        answer.isEditable = false
        answer.isSelectable = true
        answer.drawsBackground = false
        answer.textContainerInset = .zero
        answer.textContainer?.lineFragmentPadding = 0
        answer.textContainer?.widthTracksTextView = true
        answer.isVerticallyResizable = true
        answer.linkTextAttributes = [.foregroundColor: Self.accent, .cursor: NSCursor.pointingHand]
        Self.plain(answerScroll, around: answer)
        answerScroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification,
                                               object: answerScroll.contentView)

        for button in [bot, send, openApp, attach, shoot, who, chat] {
            button.isBordered = false
            button.target = self
            button.focusRingType = .exterior
        }
        bot.action = #selector(chooseBot)
        bot.imageScaling = .scaleProportionallyUpOrDown
        bot.wantsLayer = true
        bot.layer?.cornerRadius = Self.control / 2
        bot.layer?.masksToBounds = true
        attach.action = #selector(chooseFiles)
        attach.image = Self.symbol("paperclip")
        shoot.action = #selector(takePicture)
        shoot.image = Self.symbol("camera.viewfinder")
        // The picture opens the same list, and looks less like a button.
        who.action = #selector(chooseBot)
        chat.action = #selector(chooseChat)
        for button in [who, chat] {
            button.image = Self.symbol("chevron.down", size: 10)
            button.imagePosition = .imageTrailing
            button.imageHugsTitle = true
            button.lineBreakMode = .byTruncatingTail
        }
        for button in [attach, shoot, who, chat] { button.contentTintColor = .secondaryLabelColor }
        send.action = #selector(sendOrStop)
        send.imageScaling = .scaleNone
        openApp.action = #selector(openInApp)
        openApp.imagePosition = .imageLeading
        chips.orientation = .horizontal
        chips.spacing = 6
        line.boxType = .separator
        working.style = .spinning
        working.controlSize = .small
        working.isDisplayedWhenStopped = false
        question.maximumNumberOfLines = 2
        question.cell?.truncatesLastVisibleLine = true
        status.maximumNumberOfLines = 3
        for label in [question, status, problem] { label.textColor = .secondaryLabelColor }
        // In the order Tab and VoiceOver go through them.
        for view in [bot, fieldScroll, chips, problem, attach, shoot, who, chat, send, line, question, answerScroll, working, status, openApp] {
            content.addSubview(view)
        }
        self.window = window
        return window
    }

    private static func symbol(_ name: String, size: CGFloat = 15) -> NSImage? {
        NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: size, weight: .regular))
    }

    private static func plain(_ scroll: NSScrollView, around view: NSTextView) {
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.documentView = view
        view.autoresizingMask = [.width]
    }

    private static let mask: NSImage = {
        let side = radius * 2 + 1
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }()

    /// The app's one accent, from its own colors.
    private static let accent = NSColor(named: "Quiet/accent", bundle: .main) ?? .controlAccentColor

    // MARK: What it shows

    private func size(_ points: CGFloat) -> CGFloat { (points * state.textScale).rounded() }

    /// What differs from what was drawn last.
    private func draw() {
        guard let window else { return }
        let old = drawn
        drawn = state
        if old == nil || old?.look != state.look {
            window.appearance = state.look.flatMap { NSAppearance(named: $0 == "dark" ? .darkAqua : .aqua) }
        }
        let all = old == nil || old?.textScale != state.textScale || old?.words != state.words
        if all {
            field.font = .systemFont(ofSize: size(18))
            question.font = .systemFont(ofSize: size(13))
            status.font = .systemFont(ofSize: size(13))
            problem.font = .systemFont(ofSize: size(13))
            openApp.font = .systemFont(ofSize: size(13), weight: .medium)
            openApp.title = state.words?.open ?? ""
            openApp.image = NSImage(systemSymbolName: "arrow.up.forward.app", accessibilityDescription: nil)
            openApp.contentTintColor = Self.accent
            openApp.toolTip = "⌘O"
            for button in [who, chat] { button.font = .systemFont(ofSize: size(13)) }
            for (button, words) in [(attach, state.words?.attach), (shoot, state.words?.screenshot)] {
                button.setAccessibilityLabel(words)
                button.toolTip = words
            }
        }
        field.placeholder = state.placeholder
        showBot()
        showChat()
        showSend()
        if all || old?.files != state.files { showFiles() }
        problem.stringValue = state.problem ?? ""
        question.stringValue = state.question ?? ""
        question.baseWritingDirection = Direction.of(question.stringValue) ?? .natural
        question.alignment = switch question.baseWritingDirection {
        case .rightToLeft: .right
        case .leftToRight: .left
        default: .natural
        }
        question.setAccessibilityLabel(state.words.map { "\($0.you): \(state.question ?? "")" })
        status.stringValue = state.waiting ?? state.note ?? (state.isWorking ? state.words?.working ?? "" : "")
        status.textColor = state.waiting == nil ? .secondaryLabelColor : .labelColor
        if state.isWorking, state.waiting == nil { working.startAnimation(nil) } else { working.stopAnimation(nil) }
        if all || old?.answer != state.answer {
            answer.textStorage?.setAttributedString(AnswerText.make(state.answer, size: size(15)))
        }
        layOut()
    }

    private func showBot() {
        let name = state.bots.first { $0.id == state.bot }?.name ?? state.bot
        bot.image = faces[state.bot] ?? NSImage(systemSymbolName: "person.crop.circle", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 24, weight: .regular))
        bot.contentTintColor = .secondaryLabelColor
        let canChange = state.bots.count > 1
        bot.setAccessibilityLabel([name, canChange ? state.words?.chooseBot : nil].compactMap { $0 }.joined(separator: ", "))
        bot.toolTip = canChange ? state.words?.chooseBot : name
        who.title = name
        who.isHidden = !canChange
        who.toolTip = bot.toolTip
        // One of the two is enough to hear.
        who.setAccessibilityElement(false)
    }

    private func showChat() {
        let name = (!state.isSide ? state.words?.mainChat : state.isSideMade ? state.words?.sideChat : state.words?.newChat) ?? ""
        chat.title = name
        chat.setAccessibilityLabel([name, state.words?.chooseChat].compactMap { $0 }.joined(separator: ", "))
        chat.toolTip = state.words?.chooseChat
    }

    private var canSend: Bool {
        !field.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !state.files.isEmpty
    }

    private func showSend() {
        let stops = state.isWorking && !canSend
        send.image = NSImage(systemSymbolName: stops ? "stop.circle.fill" : "arrow.up.circle.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 26, weight: .regular))
        send.contentTintColor = stops || canSend ? Self.accent : .tertiaryLabelColor
        send.isEnabled = stops || canSend
        send.setAccessibilityLabel(stops ? state.words?.stop : state.words?.send)
        send.toolTip = stops ? state.words?.stop : state.words?.send
    }

    private func showFiles() {
        for view in chips.arrangedSubviews { view.removeFromSuperview() }
        for file in state.files {
            let chip = Chip(title: file.name, target: self, action: #selector(removeFile(_:)))
            chip.file = file.id
            chip.isBordered = true
            chip.bezelStyle = .accessoryBar
            chip.controlSize = .regular
            chip.lineBreakMode = .byTruncatingMiddle
            chip.image = file.picture.flatMap(NSImage.init(data:)) ?? NSImage(systemSymbolName: "doc", accessibilityDescription: nil)
            chip.image?.size = NSSize(width: 18, height: 18)
            chip.imagePosition = .imageLeading
            chip.setAccessibilityLabel("\(state.words?.attachmentRemove ?? "") \(file.name)")
            chip.toolTip = state.words?.attachmentRemove
            chip.widthAnchor.constraint(lessThanOrEqualToConstant: 180).isActive = true
            chips.addArrangedSubview(chip)
        }
    }

    private final class Chip: NSButton { var file = "" }

    // MARK: Where it stands

    /// What is written and its tools stand at the bottom, and the panel's own
    /// bottom never moves: the answer grows over them, and they stay.
    private func layOut() {
        guard let window, !isLayingOut else { return }
        isLayingOut = true
        defer { isLayingOut = false }
        let pad = Self.pad, control = Self.control, tool = Self.tool
        let width = min(QuietPanelPlacement.quickWidth, visible.width - 2 * QuietPanelPlacement.margin)
        let isRightToLeft = NSApp.userInterfaceLayoutDirection == .rightToLeft
        /// A frame counted from the side reading starts at.
        func place(_ view: NSView, x: CGFloat, y: CGFloat, width w: CGFloat, height h: CGFloat) {
            view.frame = CGRect(x: isRightToLeft ? width - x - w : x, y: y, width: w, height: h)
        }
        func height(of label: NSTextField, in width: CGFloat) -> CGFloat {
            ceil(label.cell?.cellSize(forBounds: CGRect(x: 0, y: 0, width: width, height: 400)).height ?? 0)
        }

        // How tall the lower part is, for the answer to have the rest.
        let fieldX = pad + control + 12
        let fieldWidth = width - fieldX - pad
        field.frame.size.width = fieldWidth
        let words = field.wordsHeight
        let fieldHeight = min(words, size(Self.tallestField))
        let row = max(control, fieldHeight)
        chips.isHidden = state.files.isEmpty
        problem.isHidden = state.problem == nil
        let chipsHeight: CGFloat = chips.isHidden ? 0 : 34
        let said = problem.isHidden ? 0 : height(of: problem, in: fieldWidth)
        let problemHeight = problem.isHidden ? 0 : said + 8
        let lower = 14 + chipsHeight + problemHeight + row + 10 + tool + 12

        var y: CGFloat = 0
        let shows = state.showsExchange
        for view in [line, question, openApp, status] as [NSView] { view.isHidden = !shows }
        answerScroll.isHidden = !shows || state.answer.isEmpty
        if shows {
            y = 16
            let inner = width - 2 * (pad + 4)
            let asked = min(height(of: question, in: inner), size(36))
            // A label keeps two points of its own at each side.
            place(question, x: pad + 2, y: y, width: inner + 4, height: asked)
            y += asked + 10
            let button = ceil(openApp.fittingSize.width)
            let x = pad + 4 + (state.isWorking && state.waiting == nil ? 24 : 0)
            let statusWidth = width - x - button - pad - 20
            let footer = max(24, height(of: status, in: statusWidth))
            if !answerScroll.isHidden {
                answer.frame.size.width = inner
                let tall = answerHeight
                let most = min(size(Self.tallestAnswer), QuietPanelPlacement.quickMaximum(in: visible) - y - 12 - footer - 13 - lower)
                let shown = max(size(20), min(tall, most))
                place(answerScroll, x: pad + 4, y: y, width: inner, height: shown)
                answer.frame = CGRect(x: 0, y: 0, width: inner, height: max(tall, shown))
                if followsEnd { answer.scroll(CGPoint(x: 0, y: max(0, tall - shown))) }
                y += shown + 12
            }
            place(openApp, x: width - pad - 4 - button, y: y, width: button, height: 24)
            place(working, x: pad + 4, y: y + 4, width: 16, height: 16)
            let statusHeight = height(of: status, in: statusWidth)
            place(status, x: x, y: y + max(0, (24 - statusHeight) / 2), width: statusWidth, height: statusHeight)
            y += footer + 12
            place(line, x: pad, y: y, width: width - 2 * pad, height: 1)
            y += 1
        }

        y += 14
        if !chips.isHidden { place(chips, x: fieldX, y: y, width: min(fieldWidth, chips.fittingSize.width), height: 26) }
        y += chipsHeight
        if !problem.isHidden { place(problem, x: fieldX, y: y, width: fieldWidth, height: said) }
        y += problemHeight
        place(bot, x: pad, y: y + row - control, width: control, height: control)
        place(fieldScroll, x: fieldX, y: y + (row - fieldHeight) / 2, width: fieldWidth, height: fieldHeight)
        field.frame = CGRect(x: 0, y: 0, width: fieldWidth, height: words)
        y += row + 10
        // What goes with the words, and where they go.
        place(attach, x: pad + 2, y: y, width: tool, height: tool)
        place(shoot, x: pad + 2 + tool + 6, y: y, width: tool, height: tool)
        var toolX = pad + 2 * (tool + 6) + 6
        if !who.isHidden {
            let wide = min(ceil(who.fittingSize.width) + 8, width / 3)
            place(who, x: toolX, y: y, width: wide, height: tool)
            toolX += wide + 6
        }
        place(chat, x: toolX, y: y, width: ceil(chat.fittingSize.width) + 8, height: tool)
        place(send, x: width - pad - control + 2, y: y + (tool - control) / 2, width: control, height: control)
        y += tool + 12

        let frame = QuietPanelPlacement.quick(height: y, in: visible)
        if window.frame != frame {
            window.setFrame(frame, display: true)
            window.invalidateShadow()
        }
    }

    private var answerHeight: CGFloat {
        guard let manager = answer.layoutManager, let container = answer.textContainer else { return 0 }
        manager.ensureLayout(for: container)
        return ceil(manager.usedRect(for: container).height)
    }

    @objc private func scrolled() {
        guard !isLayingOut else { return }
        let clip = answerScroll.contentView.bounds
        followsEnd = clip.maxY >= answer.frame.height - 12
    }

    // MARK: What is done

    func textDidChange(_ notification: Notification) {
        act(.draft(field.string))
        field.needsDisplay = true
        field.turnParagraphs()
        showSend()
        layOut()
        field.scrollRangeToVisible(field.selectedRange())
    }

    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard textView === field else { return false }
        switch selector {
        case #selector(NSResponder.insertNewline(_:)):
            if NSApp.currentEvent?.modifierFlags.contains(.shift) == true {
                field.insertNewlineIgnoringFieldEditor(nil)
            } else {
                sendWords()
            }
        case #selector(NSResponder.cancelOperation(_:)): close()
        case #selector(NSResponder.insertTab(_:)): window?.selectNextKeyView(nil)
        case #selector(NSResponder.insertBacktab(_:)): window?.selectPreviousKeyView(nil)
        default: return false
        }
        return true
    }

    private func sendWords() {
        guard canSend else { return }
        act(.send(field.string))
    }

    @objc private func sendOrStop() { if state.isWorking, !canSend { act(.stop) } else { sendWords() } }
    @objc private func openInApp() { act(.open) }
    @objc private func removeFile(_ chip: NSButton) { (chip as? Chip).map { act(.detach($0.file)) } }

    // MARK: Choosing

    private func item(_ title: String, checked: Bool, key: String = "", _ act: QuietKitQuickAct?) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: act == nil ? nil : #selector(chose(_:)), keyEquivalent: key)
        item.target = self
        item.state = checked ? .on : .off
        item.representedObject = act.map { QuietKitWire.encode(QuietKitEvent.quick($0, of: words.owner)) }
        return item
    }

    private func pop(_ items: [NSMenuItem], under button: NSButton) {
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.items = items
        // Under the button where it fits, off the words; else over it.
        let room = (button.window?.convertToScreen(button.convert(button.bounds, to: nil)).minY ?? 0) - visible.minY
        let under = room >= menu.size.height + 12
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: under ? button.bounds.maxY + 6 : -menu.size.height - 6), in: button)
        window?.makeFirstResponder(field)
    }

    @objc private func chooseBot(_ sender: NSButton?) {
        guard state.bots.count > 1 else { return }
        pop(state.bots.enumerated().map { index, bot in
            let item = item(bot.name, checked: bot.id == state.bot, key: index < 9 ? "\(index + 1)" : "", .pickBot(bot.id))
            BotItems.dress(item, as: bot, face: faces[bot.id], unread: state.words?.unread)
            return item
        }, under: sender === who ? who : bot)
    }

    @objc private func chooseChat() {
        guard let words = state.words else { return }
        var items = [item(words.mainChat, checked: !state.isSide, .pickSide(false))]
        if state.isSideMade { items.append(item(words.sideChat, checked: true, nil)) }
        items.append(item(words.newChat, checked: state.isSide && !state.isSideMade, key: "n", .pickSide(true)))
        pop(items, under: chat)
    }

    @objc private func chooseFiles() {
        guard choosing == nil, let window else { return }
        let files = NSOpenPanel()
        files.allowsMultipleSelection = true
        files.canChooseDirectories = false
        files.level = NSWindow.Level(window.level.rawValue + 1)
        files.collectionBehavior = window.collectionBehavior
        files.appearance = window.appearance
        choosing = .files(files)
        let chosen = actLater()
        clicks.stop()
        // Its keys come only to an app in front: typed there, they went on
        // to the app behind. In front before it opens, and not made key by
        // hand, or Esc doesn't reach its Cancel.
        front.note()
        front.take(while: { [weak self] in self?.choosing != nil })
        files.begin { [weak self] answer in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.front.giveBack()
                guard self.choosing != nil else { return }
                self.choosing = nil
                if answer == .OK { chosen(.attach(files.urls.map { QuietKitFile(path: $0.path, name: $0.lastPathComponent) })) }
                self.comeBack()
            }
        }
    }

    @objc private func takePicture() {
        guard choosing == nil, let window else { return }
        choosing = .picture
        let chosen = actLater()
        clicks.stop()
        window.orderOut(nil)
        picture.take { [weak self] outcome in
            guard let self else { return }
            self.choosing = nil
            switch outcome {
            case .taken(let file): chosen(.attach([file]))
            case .failed: chosen(.noPicture)
            case .canceled: break
            }
            self.comeBack()
        }
    }

    /// To the words, with what was chosen.
    func comeBack() {
        guard let window else { return }
        // The answer went on while it was away.
        drawAndSay()
        bringUp(window)
        cameBack = Date()
    }

    @objc private func chose(_ item: NSMenuItem) {
        guard let event = QuietKitWire.decode(QuietKitEvent.self, from: item.representedObject as? Data) else { return }
        tell(event)
    }

    /// By the key's place, so they work while Hebrew is typed.
    func took(_ event: NSEvent) -> Bool {
        let held = event.modifierFlags.intersection([.command, .option, .control, .shift])
        guard held == .command || held == [.command, .shift], let key = KeyNames.name(Int(event.keyCode))?.lowercased() else { return false }
        if held.contains(.shift) {
            guard key == "z" else { return false }
            field.undoManager?.redo()
            return true
        }
        let focus = window?.firstResponder
        switch key {
        case "v": field.paste(nil)
        case "c": NSApp.sendAction(#selector(NSText.copy(_:)), to: focus, from: nil)
        case "x": NSApp.sendAction(#selector(NSText.cut(_:)), to: focus, from: nil)
        case "a": NSApp.sendAction(#selector(NSText.selectAll(_:)), to: focus, from: nil)
        case "z": field.undoManager?.undo()
        case "w": close()
        case "o": if state.showsExchange { openInApp() }
        case "n": act(.pickSide(true))
        case ".": if state.isWorking { act(.stop) }
        case ",": return true
        default:
            guard let number = Int(key), (1...9).contains(number), state.bots.indices.contains(number - 1), state.bots.count > 1 else { return false }
            act(.pickBot(state.bots[number - 1].id))
        }
        return true
    }

    func windowDidResignKey(_ notification: Notification) {
        // A press elsewhere may be a file being picked up: `clicks` tells.
        guard isOpen, choosing == nil, NSEvent.pressedMouseButtons == 0 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            guard let self, self.isOpen, self.choosing == nil, self.window?.isKeyWindow == false, NSEvent.pressedMouseButtons == 0,
                  self.window?.attachedSheet == nil else { return }
            // The app in front again after a file was chosen takes the keys
            // with it, once.
            if Date().timeIntervalSince(self.cameBack) < 1.5 { self.cameBack = .distantPast; self.window?.makeKey() } else { self.close() }
        }
    }
}
