import AppKit
import Carbon.HIToolbox
import IOKit.hid
import IOKit.hidsystem

/// Modifier-only shortcuts have no Carbon press/release pair. Neither
/// input source requests typed characters.
@MainActor
final class FunctionKey {
    private let shortcut: Shortcut

    init(shortcut: Shortcut = .fn) { self.shortcut = shortcut }

    private func state(type: CGEventType, event: CGEvent) -> Bool? {
        let code = event.getIntegerValueField(.keyboardEventKeycode)
        if shortcut == .fn { return Self.fnState(type: type, code: code, flags: event.flags) }
        guard type == .flagsChanged else { return nil }
        return shortcut.modifierState(code: Int(code), flags: .init(rawValue: UInt(event.flags.rawValue)))
    }

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var keyboard: IOHIDManager?
    private var device: IOHIDDevice?
    private var down = false
    private var generation: UInt = 0
    var onChange: (Bool) -> Void = { _ in }
    var onLoss: () -> Void = {}

    static func fnState(type: CGEventType, code: Int64, flags: CGEventFlags) -> Bool? {
        guard type == .flagsChanged, code == kVK_Function else { return nil }
        return flags.contains(.maskSecondaryFn)
    }

    func start() -> Bool {
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .tailAppendEventTap,
                options: .listenOnly, eventsOfInterest: 1 << CGEventType.flagsChanged.rawValue,
                callback: { _, type, event, context in
                    if let context {
                        MainActor.assumeIsolated {
                            let listener = Unmanaged<FunctionKey>.fromOpaque(context).takeUnretainedValue()
                            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                                listener.interrupt()
                                if let tap = listener.tap { CGEvent.tapEnable(tap: tap, enable: true) }
                            } else if let down = listener.state(type: type, event: event) {
                                listener.enqueue(down)
                            }
                        }
                    }
                    return Unmanaged.passUnretained(event)
                }, userInfo: Unmanaged.passUnretained(self).toOpaque()),
              let loopSource = CFMachPortCreateRunLoopSource(nil, port, 0) else { return false }
        tap = port
        source = loopSource
        CFRunLoopAddSource(CFRunLoopGetMain(), loopSource, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        if shortcut == .fn { watchPhysicalKeyIfAllowed() }
        return true
    }

    /// Some Apple keyboards deliver the Globe usage directly even when macOS
    /// consumes the flags event. Don't open a raw keyboard or request an extra
    /// permission when the system hasn't already granted HID listening access.
    private func watchPhysicalKeyIfAllowed() {
        guard IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted else { return }
        let manager = IOHIDManagerCreate(nil, 0)
        IOHIDManagerSetDeviceMatching(manager, [kIOHIDDeviceUsagePageKey: kHIDPage_GenericDesktop,
                                                kIOHIDDeviceUsageKey: kHIDUsage_GD_Keyboard] as CFDictionary)
        IOHIDManagerSetInputValueMatching(manager, [kIOHIDElementUsagePageKey: 0xff,
                                                    kIOHIDElementUsageKey: 3] as CFDictionary)
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterInputValueCallback(manager, { context, result, _, value in
            guard result == kIOReturnSuccess, let context else { return }
            let element = IOHIDValueGetElement(value)
            guard IOHIDElementGetUsagePage(element) == 0xff, IOHIDElementGetUsage(element) == 3 else { return }
            MainActor.assumeIsolated {
                let key = Unmanaged<FunctionKey>.fromOpaque(context).takeUnretainedValue()
                let down = IOHIDValueGetIntegerValue(value) != 0
                key.device = down ? IOHIDElementGetDevice(element) : nil
                key.enqueue(down)
            }
        }, context)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, { context, _, _, device in
            guard let context else { return }
            MainActor.assumeIsolated {
                let key = Unmanaged<FunctionKey>.fromOpaque(context).takeUnretainedValue()
                if key.device === device { key.interrupt() }
            }
        }, context)
        guard IOHIDManagerOpen(manager, 0) == kIOReturnSuccess else {
            IOHIDManagerClose(manager, 0)
            return
        }
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        keyboard = manager
    }

    /// Leave the input callback before handling a release. Querying another
    /// app's selection inside a CG event tap could make macOS disable the tap.
    /// Both event sources use one FIFO, invalidated on lock, loss or rebind.
    func enqueue(_ pressed: Bool) {
        DispatchQueue.main.async { [weak self, generation] in
            guard let self, self.generation == generation else { return }
            self.receive(pressed)
        }
    }

    /// Combine duplicate flags/HID transitions. Forward even brief taps so
    /// DictationGesture can distinguish a double-tap from a hold.
    func receive(_ pressed: Bool) {
        guard down != pressed else { return }
        down = pressed
        if !pressed { device = nil }
        onChange(pressed)
    }

    func reset() {
        generation &+= 1
        down = false
        device = nil
    }

    func interrupt() {
        reset()
        onLoss()
    }

    func close() {
        reset()
        if let keyboard {
            IOHIDManagerUnscheduleFromRunLoop(keyboard, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
            IOHIDManagerClose(keyboard, 0)
        }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let tap { CFMachPortInvalidate(tap) }
        keyboard = nil
        source = nil
        tap = nil
    }
}
