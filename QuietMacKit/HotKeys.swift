import AppKit
import Carbon

/// The system-wide key. `RegisterEventHotKey` asks for no permission, as it
/// hands over one key and lets nothing else be read.
@MainActor
final class HotKeys {
    private let pressed: () -> Void
    private var reference: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private var current: QuietHotKey?
    private var monitor: Any?
    private var recorded: ((QuietHotKey?) -> Void)?

    private static let signature: OSType = 0x51_54_4B_59 // "QTKY"

    init(pressed: @escaping () -> Void) { self.pressed = pressed }

    func set(_ key: QuietHotKey?) -> QuietHotKeyOutcome {
        current = key
        unregister()
        guard let key else { return .off }
        guard !Self.systemUses(key) else { return .takenBySystem }
        listen()
        // Asked for alone first, which fails where another app holds it so:
        // shared with one, it is registered all the same and never comes.
        // An app that only shares it can't be seen; both then run.
        var made: EventHotKeyRef?
        var status = register(key, alone: true, &made)
        if status == noErr, let alone = made {
            UnregisterEventHotKey(alone)
            status = register(key, alone: false, &made)
        }
        guard status == noErr, let made else { return .refused(Int(status)) }
        reference = made
        return .on
    }

    private func register(_ key: QuietHotKey, alone: Bool, _ made: inout EventHotKeyRef?) -> OSStatus {
        RegisterEventHotKey(UInt32(key.key), Self.carbon(key.modifiers), EventHotKeyID(signature: Self.signature, id: 1),
                            GetEventDispatcherTarget(), OptionBits(alone ? kEventHotKeyExclusive : kEventHotKeyNoOptions), &made)
    }

    private func unregister() {
        if let reference { UnregisterEventHotKey(reference) }
        reference = nil
    }

    private func listen() {
        guard handler == nil else { return }
        var kind = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetEventDispatcherTarget(), { _, event, me in
            guard let event, let me else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &id)
            return MainActor.assumeIsolated {
                guard id.signature == HotKeys.signature else { return OSStatus(eventNotHandledErr) }
                Unmanaged<HotKeys>.fromOpaque(me).takeUnretainedValue().pressed()
                return noErr
            }
        }, 1, &kind, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }

    private static func carbon(_ modifiers: QuietHotKey.Modifiers) -> UInt32 {
        var mask = 0
        if modifiers.contains(.command) { mask |= cmdKey }
        if modifiers.contains(.option) { mask |= optionKey }
        if modifiers.contains(.control) { mask |= controlKey }
        if modifiers.contains(.shift) { mask |= shiftKey }
        return UInt32(mask)
    }

    /// A shortcut of the system's own, as Keyboard settings has them now:
    /// registering the same one works, and then only one of the two runs.
    private static func systemUses(_ key: QuietHotKey) -> Bool {
        var list: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&list) == noErr, let all = list?.takeRetainedValue() as? [[String: Any]] else { return false }
        let wanted = carbon(key.modifiers)
        let all4 = UInt32(cmdKey | optionKey | controlKey | shiftKey)
        return all.contains { entry in
            (entry[kHISymbolicHotKeyEnabled] as? Bool) == true
                && (entry[kHISymbolicHotKeyCode] as? NSNumber)?.intValue == key.key
                && ((entry[kHISymbolicHotKeyModifiers] as? NSNumber)?.uint32Value).map { $0 & all4 } == wanted
        }
    }

    // MARK: Recording

    /// The keys pressed next, in one of the app's own windows. Esc alone, or
    /// anything that can't be a hot key, gives nothing. The one in use rests
    /// meanwhile, so it can be pressed again here.
    func record(_ done: @escaping (QuietHotKey?) -> Void) {
        stopRecording()
        unregister()
        recorded = done
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown]) { [weak self] event in
            guard event.type == .keyDown else {
                self?.finish(nil)
                return event
            }
            var modifiers = QuietHotKey.Modifiers()
            if event.modifierFlags.contains(.command) { modifiers.insert(.command) }
            if event.modifierFlags.contains(.option) { modifiers.insert(.option) }
            if event.modifierFlags.contains(.control) { modifiers.insert(.control) }
            if event.modifierFlags.contains(.shift) { modifiers.insert(.shift) }
            let key = QuietHotKey(key: Int(event.keyCode), modifiers: modifiers)
            if key.isUsable {
                self?.finish(key)
            } else if event.keyCode == UInt16(kVK_Escape) {
                self?.finish(nil)
            } else {
                NSSound.beep()
            }
            return nil
        }
    }

    private func finish(_ key: QuietHotKey?) {
        let done = recorded
        stopRecording()
        done?(key)
    }

    func stopRecording() {
        guard let monitor else { return }
        NSEvent.removeMonitor(monitor)
        self.monitor = nil
        recorded = nil
        if reference == nil { _ = set(current) }
    }
}

/// What a key types, on the layout in use or, for one with other letters,
/// on the Latin one the system pairs with it: menus name keys that way too.
@MainActor
enum KeyNames {
    static func name(_ key: Int) -> String? {
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue() as Data
        return data.withUnsafeBytes { bytes -> String? in
            guard let layout = bytes.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return nil }
            var dead: UInt32 = 0
            var length = 0
            var characters = [UniChar](repeating: 0, count: 4)
            guard UCKeyTranslate(layout, UInt16(key), UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                                 OptionBits(kUCKeyTranslateNoDeadKeysBit), &dead, characters.count, &length, &characters) == noErr,
                  length > 0 else { return nil }
            let text = String(utf16CodeUnits: characters, count: length).trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : text
        }
    }
}
