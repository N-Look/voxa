import AppKit
import Carbon.HIToolbox

enum Shortcut: String, CaseIterable, Identifiable {
    case controlShiftSpace, controlOptionSpace, controlShiftD, controlOptionD, f5, f6, f13

    var id: String { rawValue }
    var label: String {
        switch self {
        case .controlShiftSpace: "⌃ ⇧ Space"
        case .controlOptionSpace: "⌃ ⌥ Space"
        case .controlShiftD: "⌃ ⇧ D"
        case .controlOptionD: "⌃ ⌥ D"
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
        case .f5, .f6: "Use fn too if your keyboard shows media controls."
        case .f13: "For keyboards with a dedicated F13 key."
        }
    }
    var key: Int {
        switch self {
        case .controlShiftSpace, .controlOptionSpace: kVK_Space
        case .controlShiftD, .controlOptionD: kVK_ANSI_D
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

    var modifierFlags: CGEventFlags {
        switch self {
        case .controlShiftSpace, .controlShiftD: [.maskControl, .maskShift]
        case .controlOptionSpace, .controlOptionD: [.maskControl, .maskAlternate]
        default: []
        }
    }
}

/// Register just the configured chord. No event tap or general key monitor.
@MainActor
final class HoldShortcut {
    private static let signature: OSType = 0x464C4F57 // FLOW
    private var handler: EventHandlerRef?
    private var hotKey: EventHotKeyRef?
    private var token: UInt32 = 0
    private var selected: Shortcut?
    private var watchdog: Task<Void, Never>?
    private var held = false
    var onPress: () -> Void = {}
    var onRelease: () -> Void = {}
    var onLostRelease: () -> Void = {}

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
        guard handler != nil, !held else { return false }
        if shortcut == selected { return true }
        var next: EventHotKeyRef?
        let id = EventHotKeyID(signature: Self.signature, id: token &+ 1)
        guard RegisterEventHotKey(UInt32(shortcut.key), UInt32(shortcut.modifiers), id,
            GetApplicationEventTarget(), OptionBits(kEventHotKeyExclusive), &next) == noErr else {
            return false
        }
        if let hotKey { UnregisterEventHotKey(hotKey) }
        hotKey = next
        token = id.id
        selected = shortcut
        return true
    }

    func reset() {
        watchdog?.cancel()
        watchdog = nil
        held = false
    }

    func close() {
        reset()
        if let hotKey { UnregisterEventHotKey(hotKey) }
        if let handler { RemoveEventHandler(handler) }
        handler = nil
        hotKey = nil
        selected = nil
    }

    private func handle(down: Bool) {
        guard down != held, let selected else { return }
        if !down {
            reset()
            onRelease()
            return
        }
        held = true
        // Carbon normally delivers key-up. If the device goes away or the event
        // is lost, stop without inserting. Only query this registered key.
        let code = CGKeyCode(selected.key)
        let modifiers = selected.modifierFlags
        let downAtPress = CGEventSource.keyState(.combinedSessionState, key: code)
        watchdog = Task { [weak self] in
            var misses = 0
            var sawKey = downAtPress
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(180)) } catch { return }
                guard let self, self.held else { return }
                let down = CGEventSource.keyState(.combinedSessionState, key: code)
                sawKey = sawKey || down
                // Some configurations expose only the modifier state. Don't
                // mistake a hidden Space or D for a lost release on every hold.
                let modifiersOnly = !sawKey && !modifiers.isEmpty
                    && CGEventSource.flagsState(.combinedSessionState).contains(modifiers)
                if down || modifiersOnly {
                    misses = 0
                } else {
                    misses += 1
                    if misses >= 2 {
                        self.reset()
                        self.onLostRelease()
                        return
                    }
                }
            }
        }
        onPress()
    }
}
