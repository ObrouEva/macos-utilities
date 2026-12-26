import AppKit
import Carbon

/// A physical key with modifiers, as macOS registers it.
struct Shortcut: Equatable {
    let key: UInt32
    let modifiers: UInt32

    static let history = Shortcut(key: UInt32(kVK_ANSI_V), modifiers: UInt32(controlKey | optionKey))
    static let pause = Shortcut(key: UInt32(kVK_ANSI_V), modifiers: UInt32(controlKey | optionKey | shiftKey))

    init(key: UInt32, modifiers: UInt32) {
        self.key = key
        self.modifiers = modifiers
    }

    /// Nil unless the combination could not be mistaken for typing.
    init?(event: NSEvent) {
        let flags = event.modifierFlags
        guard !flags.isDisjoint(with: [.command, .control, .option]) else { return nil }
        var m = 0
        if flags.contains(.control) { m |= controlKey }
        if flags.contains(.option) { m |= optionKey }
        if flags.contains(.shift) { m |= shiftKey }
        if flags.contains(.command) { m |= cmdKey }
        self.init(key: UInt32(event.keyCode), modifiers: UInt32(m))
    }

    // Stored as "key,modifiers".
    init?(stored: String?) {
        let parts = (stored ?? "").split(separator: ",").compactMap { UInt32($0) }
        guard parts.count == 2 else { return nil }
        self.init(key: parts[0], modifiers: parts[1])
    }
    var stored: String { "\(key),\(modifiers)" }

    var label: String {
        var s = ""
        if modifiers & UInt32(controlKey) != 0 { s += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { s += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { s += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { s += "⌘" }
        return s + keyName
    }

    var flags: NSEvent.ModifierFlags {
        var f: NSEvent.ModifierFlags = []
        if modifiers & UInt32(controlKey) != 0 { f.insert(.control) }
        if modifiers & UInt32(optionKey) != 0 { f.insert(.option) }
        if modifiers & UInt32(shiftKey) != 0 { f.insert(.shift) }
        if modifiers & UInt32(cmdKey) != 0 { f.insert(.command) }
        return f
    }

    private static let named: [Int: String] = [
        kVK_Space: "Space", kVK_Return: "↩", kVK_ANSI_KeypadEnter: "⌤", kVK_Tab: "⇥", kVK_Delete: "⌫",
        kVK_ForwardDelete: "⌦", kVK_Escape: "⎋", kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑",
        kVK_DownArrow: "↓", kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟",
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6", kVK_F7: "F7",
        kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12", kVK_F13: "F13",
        kVK_F14: "F14", kVK_F15: "F15", kVK_F16: "F16", kVK_F17: "F17", kVK_F18: "F18", kVK_F19: "F19", kVK_F20: "F20",
    ]

    /// The character on the key in the current keyboard layout.
    var character: String? {
        guard Self.named[Int(key)] == nil,
              let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
        var dead: UInt32 = 0, length = 0
        var chars = [UniChar](repeating: 0, count: 4)
        let status = data.withUnsafeBytes {
            UCKeyTranslate($0.bindMemory(to: UCKeyboardLayout.self).baseAddress, UInt16(key), UInt16(kUCKeyActionDisplay), 0,
                           UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysMask), &dead, 4, &length, &chars)
        }
        guard status == noErr, length > 0 else { return nil }
        return String(utf16CodeUnits: chars, count: length)
    }
    private var keyName: String { Self.named[Int(key)] ?? character?.uppercased() ?? "Key \(key)" }

    // MARK: Conflicts

    /// Why this combination cannot be used, when that can be known beforehand.
    /// macOS happily registers a combination that it, or another app, already
    /// uses, so success alone proves nothing.
    var conflict: String? {
        // The usual ones of the other applications, which may not be running now.
        for (owner, k, m) in [("SESSION", kVK_ANSI_S, controlKey | optionKey), ("CAPTURE", kVK_ANSI_S, cmdKey | shiftKey),
                              ("CAPTURE", kVK_ANSI_I, cmdKey | shiftKey), ("SORT", kVK_ANSI_O, cmdKey | shiftKey)]
        where key == UInt32(k) && modifiers == UInt32(m) { return "\(label) belongs to \(owner)." }
        var list: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&list) == noErr, let system = list?.takeRetainedValue() as? [[String: Any]] else { return nil }
        let mask = UInt32(cmdKey | shiftKey | optionKey | controlKey)
        let taken = system.contains {
            ($0[kHISymbolicHotKeyEnabled as String] as? Bool) == true
                && ($0[kHISymbolicHotKeyCode as String] as? NSNumber)?.uint32Value == key
                && (($0[kHISymbolicHotKeyModifiers as String] as? NSNumber)?.uint32Value ?? 0) & mask == modifiers
        }
        return taken ? "\(label) is used by macOS." : nil
    }

    /// Common commands that this combination hides in other apps.
    var hides: String? {
        guard modifiers == UInt32(cmdKey | shiftKey) else { return nil }
        switch Int(key) {
        case kVK_ANSI_V: return "pasting without formatting"
        default: return nil
        }
    }
}

/// The two global shortcuts, and what went wrong with either.
final class Shortcuts {
    enum Role: UInt32, CaseIterable {
        case history = 1, pause = 2
        var standard: Shortcut { self == .history ? .history : .pause }
        var storageKey: String { self == .history ? "shortcut.history" : "shortcut.pause" }
    }

    private(set) var current: [Role: Shortcut] = [:]
    private(set) var problems: [Role: String] = [:]
    private var references: [Role: EventHotKeyRef] = [:]
    private let onPress: (Role) -> Void

    init(_ saved: [Role: Shortcut], onPress: @escaping (Role) -> Void) {
        self.onPress = onPress
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetEventDispatcherTarget(), { _, event, context in
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &id)
            guard let context, let role = Role(rawValue: id.id) else { return OSStatus(eventNotHandledErr) }
            Unmanaged<Shortcuts>.fromOpaque(context).takeUnretainedValue().onPress(role)
            return noErr
        }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), nil)
        for role in Role.allCases { current[role] = saved[role] ?? role.standard }
        resume()
    }

    /// Registers both. Needed again after a pause.
    func resume() {
        pause()
        for role in Role.allCases { problems[role] = register(role, current[role]!) }
    }

    /// Lets the combinations through, so that they can be typed in Settings.
    func pause() {
        references.values.forEach { UnregisterEventHotKey($0) }
        references = [:]
    }

    /// Returns why not, leaving the previous shortcut in place.
    func change(_ role: Role, to new: Shortcut) -> String? {
        if Role.allCases.contains(where: { $0 != role && current[$0] == new }) { return "\(new.label) is already used by CLIP." }
        let old = current[role]!
        if let r = references.removeValue(forKey: role) { UnregisterEventHotKey(r) }
        if let problem = register(role, new) {
            problems[role] = register(role, old)
            return problem
        }
        current[role] = new
        problems[role] = nil
        return nil
    }

    private func register(_ role: Role, _ s: Shortcut) -> String? {
        if let conflict = s.conflict { return conflict }
        var reference: EventHotKeyRef?
        let status = RegisterEventHotKey(s.key, s.modifiers, EventHotKeyID(signature: 0x434C_4950, id: role.rawValue),
                                         GetEventDispatcherTarget(), OptionBits(kEventHotKeyExclusive), &reference)
        guard status == noErr, let reference else {
            return status == eventHotKeyExistsErr
                ? "\(s.label) is held by another app." : "\(s.label) could not be registered (\(status))."
        }
        references[role] = reference
        return nil
    }
}
