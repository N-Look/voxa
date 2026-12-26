import AppKit
import Carbon.HIToolbox

enum Shortcut: String, CaseIterable, Identifiable {
    case controlShiftSpace, controlOptionSpace, controlShiftD, controlOptionD, fn, f5, f6, f13

    var id: String { rawValue }
    var label: String {
        switch self {
        case .controlShiftSpace: "⌃ ⇧ Space"
        case .controlOptionSpace: "⌃ ⌥ Space"
        case .controlShiftD: "⌃ ⇧ D"
        case .controlOptionD: "⌃ ⌥ D"
        case .fn: "Fn / Globe"
        case .f5: "F5"
        case .f6: "F6"
        case .f13: "F13"
        }
    }
    var hint: String {
        switch self {
        case .controlShiftSpace: "Control + Shift + Space"
        case .controlOptionSpace: "Control + Option + Space"
        case .controlShiftD: "Control + Shift + D"
        case .controlOptionD: "Control + Option + D"
        case .fn: "If Globe opens emoji or changes language, set “Press 🌐 key to” to “Do Nothing” in Keyboard settings."
        case .f5, .f6: "Use fn too if your keyboard shows media controls."
        case .f13: "For keyboards with a dedicated F13 key."
        }
    }
    var key: Int {
        switch self {
        case .controlShiftSpace, .controlOptionSpace: kVK_Space
        case .controlShiftD, .controlOptionD: kVK_ANSI_D
        case .fn: kVK_Function
        case .f5: kVK_F5
        case .f6: kVK_F6
        case .f13: kVK_F13
        }
    }
    var modifiers: Int {
        switch self {
        case .controlShiftSpace, .controlShiftD: controlKey | shiftKey
        case .controlOptionSpace, .controlOptionD: controlKey | optionKey
        default: 0
        }
    }
}

/// Register a single Carbon chord, or observe the dedicated Fn modifier.
@MainActor
final class HoldShortcut {
    private static let signature: OSType = 0x464C4F57 // FLOW
    private static var nextID: UInt32 = 0
    static let handsFreeModifiers = controlKey | optionKey | shiftKey
    private var handler: EventHandlerRef?
    private var hotKey: EventHotKeyRef?
    private var function: FunctionKey?
    private var token: UInt32 = 0
    private var selected: Shortcut?
    private var held = false
    var onPress: () -> Void = {}
    var onRelease: () -> Void = {}
    var onLoss: () -> Void = {}

    init() {
        var events = [kEventHotKeyPressed, kEventHotKeyReleased].map {
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0))
        }
        InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID()
            let result = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            guard result == noErr else { return OSStatus(eventNotHandledErr) }
            let kind = GetEventKind(event)
            return MainActor.assumeIsolated {
                let shortcut = Unmanaged<HoldShortcut>.fromOpaque(context).takeUnretainedValue()
                guard id.signature == HoldShortcut.signature, id.id == shortcut.token else {
                    return OSStatus(eventNotHandledErr)
                }
                shortcut.handle(down: kind == kEventHotKeyPressed)
                return noErr
            }
        }, events.count, &events, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }

    func bind(_ shortcut: Shortcut) -> Bool {
        if shortcut == selected { return true }
        guard !held else { return false }
        if shortcut == .fn {
            let listener = FunctionKey()
            listener.onChange = { [weak self] in self?.handle(down: $0) }
            listener.onLoss = { [weak self] in
                guard let self, self.held else { return }
                self.reset()
                self.onLoss()
            }
            guard listener.start() else { return false }
            unbind()
            function = listener
        } else {
            guard register(shortcut.key, modifiers: shortcut.modifiers) else { return false }
            function?.close()
            function = nil
        }
        selected = shortcut
        return true
    }

    func bindHandsFree() -> Bool {
        register(kVK_Space, modifiers: Self.handsFreeModifiers)
    }

    func bindEscape(modifiers: Int) -> Bool {
        register(kVK_Escape, modifiers: modifiers)
    }

    private func register(_ code: Int, modifiers: Int) -> Bool {
        guard handler != nil, !held else { return false }
        var next: EventHotKeyRef?
        Self.nextID &+= 1
        let id = EventHotKeyID(signature: Self.signature, id: Self.nextID)
        guard RegisterEventHotKey(UInt32(code), UInt32(modifiers), id,
            GetApplicationEventTarget(), OptionBits(kEventHotKeyExclusive), &next) == noErr else {
            return false
        }
        if let hotKey { UnregisterEventHotKey(hotKey) }
        hotKey = next
        token = id.id
        return true
    }

    func reset() {
        held = false
        function?.reset()
    }

    func unbind() {
        reset()
        function?.close()
        function = nil
        if let hotKey { UnregisterEventHotKey(hotKey) }
        hotKey = nil
        token = 0
        selected = nil
    }

    func close() {
        unbind()
        if let handler { RemoveEventHandler(handler) }
        handler = nil
    }

    /// Registered hotkeys arrive as their own press and release events. The
    /// physical key bitmap can read "up" for the entire hold of a consumed key.
    func handle(down: Bool) {
        guard down != held else { return }
        held = down
        if down { onPress() } else { onRelease() }
    }
}
