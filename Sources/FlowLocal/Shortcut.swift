import AppKit
import Carbon.HIToolbox
import IOKit.hidsystem

/// Store physical key codes and Carbon modifiers, never the characters typed.
struct Shortcut: RawRepresentable, Equatable {
    let key: Int
    let modifiers: Int
    static let controlShiftSpace = Shortcut(key: kVK_Space, modifiers: controlKey | shiftKey)
    static let handsFree = Shortcut(key: kVK_Space, modifiers: controlKey | optionKey | shiftKey)
    static let fn = Shortcut(key: kVK_Function)
    // A chord of several modifiers has no single physical trigger key.
    static let modifierChord = -1
    private static let modifierKeys = [
        kVK_Control: controlKey, kVK_RightControl: controlKey,
        kVK_Option: optionKey, kVK_RightOption: optionKey,
        kVK_Shift: shiftKey, kVK_RightShift: shiftKey,
        kVK_Command: cmdKey, kVK_RightCommand: cmdKey
    ]
    private static let sideMasks: [Int: UInt] = [
        kVK_Control: UInt(NX_DEVICELCTLKEYMASK), kVK_RightControl: UInt(NX_DEVICERCTLKEYMASK),
        kVK_Option: UInt(NX_DEVICELALTKEYMASK), kVK_RightOption: UInt(NX_DEVICERALTKEYMASK),
        kVK_Shift: UInt(NX_DEVICELSHIFTKEYMASK), kVK_RightShift: UInt(NX_DEVICERSHIFTKEYMASK),
        kVK_Command: UInt(NX_DEVICELCMDKEYMASK), kVK_RightCommand: UInt(NX_DEVICERCMDKEYMASK)
    ]
    private static let symbols = [(controlKey, "⌃"), (optionKey, "⌥"), (shiftKey, "⇧"), (cmdKey, "⌘")]
    private static let functionKeys = [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8,
        kVK_F9, kVK_F10, kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20]

    init(key: Int, modifiers: Int = 0) {
        self.key = key
        self.modifiers = modifiers
    }

    var rawValue: String { "\(key):\(modifiers)" }

    init?(rawValue: String) {
        switch rawValue {
        case "controlShiftSpace": self = .controlShiftSpace
        case "controlOptionSpace": self.init(key: kVK_Space, modifiers: controlKey | optionKey)
        case "controlShiftD": self.init(key: kVK_ANSI_D, modifiers: controlKey | shiftKey)
        case "controlOptionD": self.init(key: kVK_ANSI_D, modifiers: controlKey | optionKey)
        case "fn": self = .fn
        case "f5": self.init(key: kVK_F5)
        case "f6": self.init(key: kVK_F6)
        case "f13": self.init(key: kVK_F13)
        default:
            let parts = rawValue.split(separator: ":", omittingEmptySubsequences: false)
            guard parts.count == 2, let code = Int(parts[0]), let mask = Int(parts[1]),
                  mask & ~(cmdKey | controlKey | optionKey | shiftKey) == 0 else { return nil }
            self.init(key: code, modifiers: mask)
            guard validationError == nil else { return nil }
        }
    }

    static func carbon(_ flags: NSEvent.ModifierFlags) -> Int {
        var mask = 0
        if flags.contains(.control) { mask |= controlKey }
        if flags.contains(.option) { mask |= optionKey }
        if flags.contains(.shift) { mask |= shiftKey }
        if flags.contains(.command) { mask |= cmdKey }
        return mask
    }

    var isModifierOnly: Bool { key == Self.modifierChord || key == kVK_Function || Self.modifierKeys[key] != nil }
    var heldModifiers: Int { Self.modifierKeys[key] ?? modifiers }
    var isFunctionKey: Bool { Self.functionKeys.contains(key) }

    var validationError: String? {
        if key == kVK_Escape { return "Escape cancels dictation. Choose another shortcut." }
        if key == kVK_ANSI_V && modifiers == cmdKey { return "Voxa uses ⌘ V to paste. Choose another shortcut." }
        if key == Self.modifierChord {
            return modifiers.nonzeroBitCount >= 2 ? nil : "Press the keys together."
        }
        guard (0...127).contains(key), key != kVK_CapsLock else { return "Choose another key." }
        if isModifierOnly && modifiers != 0 { return "Use Fn on its own or choose another shortcut." }
        return nil
    }

    var warning: String? {
        if self == .fn { return nil }
        if isModifierOnly { return "Voxa will also respond when you use these modifiers in other shortcuts." }
        if modifiers & (controlKey | cmdKey | optionKey) == 0 && !isFunctionKey {
            return "Voxa will take over this key in every app until you change the shortcut."
        }
        return nil
    }

    /// A modifier-only binding can fire before the other chord is complete.
    func conflicts(with other: Self) -> Bool {
        if self == other { return true }
        if self == .fn || other == .fn { return false }
        if let first = Self.modifierKeys[key], let second = Self.modifierKeys[other.key], first == second {
            return false // Left and right keys can be used independently.
        }
        let lhs = heldModifiers
        let rhs = other.heldModifiers
        return (isModifierOnly && lhs & rhs == lhs) || (other.isModifierOnly && lhs & rhs == rhs)
    }

    /// Only modifier transitions are sent to this listener.
    func modifierState(code: Int, flags: NSEvent.ModifierFlags) -> Bool? {
        let mask = Self.carbon(flags)
        guard let changed = Self.modifierKeys[code] else { return nil }
        if key == Self.modifierChord {
            guard changed & modifiers != 0 else { return nil }
            return mask & modifiers == modifiers
        }
        guard key == code else { return nil }
        // Releasing one side while the opposite key is still pressed leaves
        // the shared flag set. Prefer the device flags when supplied.
        for (side, bit) in Self.sideMasks where Self.modifierKeys[side] == changed && flags.rawValue & bit != 0 {
            return flags.rawValue & Self.sideMasks[key, default: 0] != 0
        }
        return mask & changed != 0
    }

    var parts: [String] {
        let prefix = Self.symbols.compactMap { modifiers & $0.0 != 0 ? $0.1 : nil }
        return key == Self.modifierChord ? prefix : prefix + [keyName]
    }

    var label: String { parts.joined(separator: " ") }

    private var keyName: String {
        if let i = Self.functionKeys.firstIndex(of: key) { return "F\(i + 1)" }
        switch key {
        case kVK_Function: return "Fn / Globe"
        case kVK_Command: return "Left ⌘"
        case kVK_RightCommand: return "Right ⌘"
        case kVK_Control: return "Left ⌃"
        case kVK_RightControl: return "Right ⌃"
        case kVK_Shift: return "Left ⇧"
        case kVK_RightShift: return "Right ⇧"
        case kVK_Option: return "Left ⌥"
        case kVK_RightOption: return "Right ⌥"
        case kVK_Space: return "Space"
        case kVK_Tab: return "Tab"
        case kVK_Return: return "Return"
        case kVK_Delete: return "⌫"
        case kVK_ForwardDelete: return "⌦"
        case kVK_LeftArrow: return "←"
        case kVK_RightArrow: return "→"
        case kVK_UpArrow: return "↑"
        case kVK_DownArrow: return "↓"
        case kVK_Home: return "Home"
        case kVK_End: return "End"
        case kVK_PageUp: return "Page Up"
        case kVK_PageDown: return "Page Down"
        case kVK_ANSI_KeypadEnter: return "Enter"
        case kVK_ANSI_KeypadClear: return "Clear"
        default: return translatedKey ?? "Key \(key)"
        }
    }

    private var translatedKey: String? {
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue() else { return nil }
        defer { withExtendedLifetime(source) {} }
        guard let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue()
        guard let bytes = CFDataGetBytePtr(data) else { return nil }
        var dead: UInt32 = 0, count = 0
        var chars = [UniChar](repeating: 0, count: 8)
        let result = UCKeyTranslate(UnsafeRawPointer(bytes).assumingMemoryBound(to: UCKeyboardLayout.self),
            UInt16(key), UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
            OptionBits(kUCKeyTranslateNoDeadKeysMask), &dead, chars.count, &count, &chars)
        guard result == noErr, count > 0 else { return nil }
        let name = String(utf16CodeUnits: chars, count: count).uppercased()
        guard name.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
        return (kVK_ANSI_KeypadDecimal...kVK_ANSI_Keypad9).contains(key) ? "Pad " + name : name
    }
}
