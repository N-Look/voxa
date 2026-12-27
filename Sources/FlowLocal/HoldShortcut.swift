import AppKit
import Carbon.HIToolbox

/// Register a single Carbon chord, or observe a modifier-only shortcut.
@MainActor
final class HoldShortcut {
    private static let signature: OSType = 0x464C4F57 // FLOW
    private static var nextID: UInt32 = 0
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
        if shortcut.isModifierOnly {
            let listener = FunctionKey(shortcut: shortcut)
            listener.onChange = { [weak self] in self?.handle(down: $0) }
            listener.onLoss = { [weak self] in
                guard let self else { return }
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
