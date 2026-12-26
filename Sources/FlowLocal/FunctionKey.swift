import AppKit
import Carbon.HIToolbox
import IOKit.hid
import IOKit.hidsystem

/// Fn is a modifier, so it has no Carbon hotkey press/release pair. Subscribe
/// only while Fn is selected. Neither input source requests typed characters.
@MainActor
final class FunctionKey {
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var keyboard: IOHIDManager?
    private var device: IOHIDDevice?
    private var pending: Task<Void, Never>?
    private var down = false
    private var active = false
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
                            } else if let down = FunctionKey.fnState(type: type, code: event.getIntegerValueField(.keyboardEventKeycode),
                                                          flags: event.flags) {
                                listener.receive(down)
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
        watchPhysicalKeyIfAllowed()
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
                key.receive(down)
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

    /// Debounce quick Globe taps and combine duplicate flags/HID transitions.
    /// Release immediately, even if only one of the sources sees the key-up.
    func receive(_ pressed: Bool) {
        guard down != pressed else { return }
        down = pressed
        if pressed {
            pending = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
                guard let self, self.down else { return }
                self.active = true
                self.onChange(true)
            }
        } else {
            let wasActive = active
            reset()
            if wasActive { onChange(false) }
        }
    }

    func reset() {
        pending?.cancel()
        pending = nil
        down = false
        active = false
        device = nil
    }

    func interrupt() {
        let wasActive = active
        reset()
        if wasActive { onLoss() }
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
