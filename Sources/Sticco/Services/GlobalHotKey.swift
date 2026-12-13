import AppKit
import Carbon

/// A key combination for the system-wide new-note shortcut: a virtual key code and Carbon modifier masks
/// (`cmdKey`, `optionKey`, `controlKey`, `shiftKey`), the form `RegisterEventHotKey` takes.
struct HotKey: Codable, Equatable {
    var keyCode: UInt32
    var modifiers: UInt32

    /// ⌥⌘N.
    static let `default` = HotKey(keyCode: UInt32(kVK_ANSI_N), modifiers: UInt32(cmdKey | optionKey))

    // MARK: Stored setting

    /// The value kept in UserDefaults: the combination as a dictionary, or "off". Nothing stored means the default.
    static func settingValue(_ hotKey: HotKey?) -> Any {
        guard let hotKey else { return "off" }
        return ["keyCode": Int(hotKey.keyCode), "modifiers": Int(hotKey.modifiers)]
    }

    /// Reads `settingValue` back; anything missing or unreadable falls back to the default.
    static func fromSetting(_ value: Any?) -> HotKey? {
        if let text = value as? String, text == "off" { return nil }
        guard let dict = value as? [String: Any], let code = dict["keyCode"] as? Int, let mods = dict["modifiers"] as? Int,
              (0...0xFFFF).contains(code), mods >= 0 else { return .default }
        return HotKey(keyCode: UInt32(code), modifiers: UInt32(mods))
    }

    // MARK: Recording

    enum Recorded: Equatable {
        case cancel, turnOff, needsModifier
        case hotKey(HotKey)
    }

    /// The Carbon masks for the modifier keys held in an AppKit event.
    static func carbonModifiers(_ flags: NSEvent.ModifierFlags) -> UInt32 {
        var mods = 0
        if flags.contains(.command) { mods |= cmdKey }
        if flags.contains(.option) { mods |= optionKey }
        if flags.contains(.control) { mods |= controlKey }
        if flags.contains(.shift) { mods |= shiftKey }
        return UInt32(mods)
    }

    /// What a key press means while the shortcut is being recorded. Esc cancels and Delete alone turns the shortcut off.
    /// A combination needs ⌥ or ⌃, or ⌘ together with ⇧: ⌘ alone (or ⇧, or nothing) would take a key every app uses.
    static func recorded(keyCode: UInt32, modifiers: UInt32) -> Recorded {
        if keyCode == UInt32(kVK_Escape) { return .cancel }
        if modifiers == 0, keyCode == UInt32(kVK_Delete) || keyCode == UInt32(kVK_ForwardDelete) { return .turnOff }
        let strong = modifiers & UInt32(optionKey | controlKey) != 0
        let commandShift = modifiers & UInt32(cmdKey | shiftKey) == UInt32(cmdKey | shiftKey)
        return strong || commandShift ? .hotKey(HotKey(keyCode: keyCode, modifiers: modifiers)) : .needsModifier
    }

    // MARK: Display

    /// The shortcut as menus write it, e.g. "⌥⌘N".
    var display: String { Self.symbols(modifiers) + Self.keyName(keyCode) }

    /// Modifier symbols in the order macOS menus use: ⌃⌥⇧⌘.
    static func symbols(_ modifiers: UInt32) -> String {
        [(controlKey, "⌃"), (optionKey, "⌥"), (shiftKey, "⇧"), (cmdKey, "⌘")]
            .filter { modifiers & UInt32($0.0) != 0 }.map(\.1).joined()
    }

    /// Keys that don't type a character, by name or symbol.
    static func specialKeyName(_ keyCode: UInt32) -> String? {
        let functionKeys = [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
                            kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20]
        if let i = functionKeys.firstIndex(of: Int(keyCode)) { return "F\(i + 1)" }
        let names: [Int: String] = [
            kVK_Return: "↩", kVK_ANSI_KeypadEnter: "⌤", kVK_Tab: "⇥", kVK_Space: "Space", kVK_Delete: "⌫",
            kVK_ForwardDelete: "⌦", kVK_Escape: "⎋", kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑",
            kVK_DownArrow: "↓", kVK_Home: "Home", kVK_End: "End", kVK_PageUp: "Page Up", kVK_PageDown: "Page Down",
            kVK_Help: "Help", kVK_ANSI_KeypadClear: "⌧",
        ]
        return names[Int(keyCode)]
    }

    /// A special key's name, else the character the key types on the ASCII-capable layout (so it reads "N" even while
    /// a Korean input source is active), else its code.
    static func keyName(_ keyCode: UInt32) -> String {
        specialKeyName(keyCode) ?? character(keyCode)?.uppercased() ?? "#\(keyCode)"
    }

    private static func character(_ keyCode: UInt32) -> String? {
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let pointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let layout = Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue() as Data
        var deadKeys: UInt32 = 0
        var chars = [UniChar](repeating: 0, count: 4)
        var length = 0
        let status = layout.withUnsafeBytes { raw -> OSStatus in
            guard let base = raw.baseAddress else { return OSStatus(paramErr) }
            return UCKeyTranslate(base.assumingMemoryBound(to: UCKeyboardLayout.self), UInt16(keyCode), UInt16(kUCKeyActionDisplay),
                                  0, UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysBit), &deadKeys,
                                  chars.count, &length, &chars)
        }
        guard status == noErr, length > 0 else { return nil }
        let text = String(utf16CodeUnits: chars, count: length).trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters))
        return text.isEmpty ? nil : text
    }
}

/// The system-wide new-note shortcut (⌥⌘N unless the user picks another), even while another app is active.
@MainActor
enum GlobalHotKey {
    private static var handlerInstalled = false
    private static var ref: EventHotKeyRef?
    /// The combination Sticco holds. It stays set while recording suspends it, so it can come back.
    private(set) static var current: HotKey?
    /// Whether `apply` has run, so the settings can tell a shortcut that failed to register from one never applied.
    private(set) static var applied = false

    /// Swaps the registered combination for `hotKey` (nil turns it off). Returns false when another app already holds
    /// the new one; the previous shortcut is then registered again and stays.
    @discardableResult
    static func apply(_ hotKey: HotKey?) -> Bool {
        installHandler()
        applied = true
        let previous = current
        unregister()
        current = nil
        guard let hotKey else { return true }
        if register(hotKey) {
            current = hotKey
            return true
        }
        if let previous, register(previous) { current = previous }
        return false
    }

    /// Lets the shortcut's own keys reach Sticco while a new one is being recorded.
    static func suspend() { unregister() }

    /// Registers the current shortcut again after `suspend`.
    static func resume() {
        guard ref == nil, let current else { return }
        if !register(current) { self.current = nil }
    }

    private static func installHandler() {
        guard !handlerInstalled else { return }
        handlerInstalled = true
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { NoteWindowManager.shared.newNote() } }
            return noErr
        }, 1, &spec, nil, nil)
    }

    private static func register(_ hotKey: HotKey) -> Bool {
        let id = EventHotKeyID(signature: OSType(0x5354_434F), id: 1) // "STCO"
        var newRef: EventHotKeyRef?
        let status = RegisterEventHotKey(hotKey.keyCode, hotKey.modifiers, id, GetApplicationEventTarget(), 0, &newRef)
        guard status == noErr, let newRef else { return false }
        ref = newRef
        return true
    }

    private static func unregister() {
        if let ref { UnregisterEventHotKey(ref) }
        ref = nil
    }
}
