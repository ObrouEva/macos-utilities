import AppKit
import Carbon

/// A physical key with modifiers, as macOS registers it.
struct Shortcut: Equatable {
    let key: UInt32, modifiers: UInt32
    static let standard = Shortcut(key: UInt32(kVK_ANSI_O), modifiers: UInt32(cmdKey | shiftKey))

    init(key: UInt32, modifiers: UInt32) { self.key = key; self.modifiers = modifiers }
    /// Nil unless the combination could not be mistaken for typing.
    init?(event: NSEvent) {
        let f = event.modifierFlags
        guard !f.isDisjoint(with: [.command, .control, .option]) else { return nil }
        var m = 0
        for (flag, value) in Self.table where f.contains(flag) { m |= value }
        self.init(key: UInt32(event.keyCode), modifiers: UInt32(m))
    }
    /// Stored as "key,modifiers".
    init?(stored: String?) {
        let parts = (stored ?? "").split(separator: ",").compactMap { UInt32($0) }
        guard parts.count == 2 else { return nil }
        self.init(key: parts[0], modifiers: parts[1])
    }
    var stored: String { "\(key),\(modifiers)" }

    private static let table: [(NSEvent.ModifierFlags, Int)] =
        [(.control, controlKey), (.option, optionKey), (.shift, shiftKey), (.command, cmdKey)]
    var flags: NSEvent.ModifierFlags { Self.table.reduce(into: []) { if modifiers & UInt32($1.1) != 0 { $0.insert($1.0) } } }
    var label: String {
        zip(["⌃", "⌥", "⇧", "⌘"], Self.table).map { modifiers & UInt32($1.1) != 0 ? $0 : "" }.joined()
            + (key == UInt32(kVK_Space) ? "Space" : character?.uppercased() ?? "Key \(key)")
    }
    /// The character on the key in the current keyboard layout.
    var character: String? {
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
        var dead: UInt32 = 0, length = 0, chars = [UniChar](repeating: 0, count: 4)
        let status = data.withUnsafeBytes {
            UCKeyTranslate($0.bindMemory(to: UCKeyboardLayout.self).baseAddress, UInt16(key), UInt16(kUCKeyActionDisplay), 0,
                           UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysMask), &dead, 4, &length, &chars)
        }
        guard status == noErr, length > 0 else { return nil }
        let s = String(utf16CodeUnits: chars, count: length)
        return s.unicodeScalars.allSatisfy { $0.value > 32 && $0.value < 0xF700 } ? s : nil
    }

    /// macOS registers a combination that is already in use without complaint, so this has to be asked first.
    var conflict: String? {
        let mask = UInt32(cmdKey | shiftKey | optionKey | controlKey)
        if key == UInt32(kVK_ANSI_S) && modifiers == UInt32(controlKey | optionKey) { return "\(label) belongs to SESSION." }
        if [kVK_ANSI_S, kVK_ANSI_I].contains(Int(key)) && modifiers == UInt32(cmdKey | shiftKey) { return "\(label) belongs to CAPTURE." }
        var list: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&list) == noErr, let system = list?.takeRetainedValue() as? [[String: Any]] else { return nil }
        return system.contains {
            ($0[kHISymbolicHotKeyEnabled as String] as? Bool) == true
                && ($0[kHISymbolicHotKeyCode as String] as? NSNumber)?.uint32Value == key
                && (($0[kHISymbolicHotKeyModifiers as String] as? NSNumber)?.uint32Value ?? 0) & mask == modifiers
        } ? "\(label) is used by macOS." : nil
    }
}

/// Opens SORT from any application.
final class HotKey {
    private(set) var current: Shortcut
    private(set) var problem: String?
    private var reference: EventHotKeyRef?
    private let onPress: () -> Void

    init(_ saved: Shortcut?, onPress: @escaping () -> Void) {
        current = saved ?? .standard
        self.onPress = onPress
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetEventDispatcherTarget(), { _, _, context in
            guard let context else { return OSStatus(eventNotHandledErr) }
            Unmanaged<HotKey>.fromOpaque(context).takeUnretainedValue().onPress()
            return noErr
        }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), nil)
        resume()
    }
    /// Lets the combination through, so that it can be typed in Settings.
    func pause() {
        if let r = reference { UnregisterEventHotKey(r) }
        reference = nil
    }
    func resume() {
        pause()
        problem = register(current)
    }
    /// Returns why not, leaving the previous shortcut in place.
    func change(to new: Shortcut) -> String? {
        pause()
        if let why = register(new) {
            resume()
            return why
        }
        current = new
        problem = nil
        return nil
    }
    private func register(_ s: Shortcut) -> String? {
        if let conflict = s.conflict { return conflict }
        let status = RegisterEventHotKey(s.key, s.modifiers, EventHotKeyID(signature: 0x534F_5254, id: 1),
                                         GetEventDispatcherTarget(), OptionBits(kEventHotKeyExclusive), &reference)
        if status == noErr { return nil }
        reference = nil
        return status == eventHotKeyExistsErr ? "\(s.label) is held by another app." : "\(s.label) could not be registered (\(status))."
    }
}
