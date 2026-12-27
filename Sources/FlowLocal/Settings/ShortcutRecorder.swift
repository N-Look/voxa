import AppKit
import Carbon.HIToolbox

enum ShortcutTarget {
    case dictation, handsFree
    var defaultShortcut: Shortcut { self == .dictation ? .controlShiftSpace : .handsFree }
}

/// Wait for key-up so a held key cannot immediately start dictation. A
/// modifier tap is only a shortcut if no ordinary key was pressed with it.
struct ShortcutCapture {
    enum Result: Equatable {
        case listening, cancel, captured(Shortcut), invalid(String)
    }

    private var pending: Shortcut?
    private var modifiers = 0
    private var fnDown = false

    mutating func receive(_ event: NSEvent) -> Result {
        let code = Int(event.keyCode)
        let flags = event.modifierFlags
        switch event.type {
        case .keyDown:
            if code == kVK_Escape { return .cancel }
            guard !event.isARepeat else { return .listening }
            if pending != nil { return .invalid("Use one key with any combination of modifiers.") }
            let choice = Shortcut(key: code, modifiers: Shortcut.carbon(flags))
            if fnDown && !choice.isFunctionKey {
                return .invalid("Use Fn alone or with a function key.")
            }
            pending = choice
        case .keyUp:
            if let pending, pending.key == code { return .captured(pending) }
        case .flagsChanged where pending == nil:
            let current = Shortcut.carbon(flags)
            if (fnDown || code == kVK_Function) && current != 0 {
                return .invalid("Use Fn on its own.")
            }
            if code == kVK_Function {
                if flags.contains(.function) { fnDown = true }
                else if fnDown { return .captured(.fn) }
            } else if code == kVK_CapsLock {
                return .captured(Shortcut(key: code))
            } else if modifiers & ~current != 0 {
                if modifiers.nonzeroBitCount > 1 {
                    return .captured(Shortcut(key: Shortcut.modifierChord, modifiers: modifiers))
                }
                return .captured(Shortcut(key: code))
            }
            modifiers = current
        default: break
        }
        return .listening
    }
}

@MainActor
final class ShortcutRecorder {
    private var monitor: Any?
    private var capture = ShortcutCapture()

    func start(_ completion: @escaping (ShortcutCapture.Result) -> Void) {
        stop()
        capture = ShortcutCapture()
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged,
                                                              .leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self else { return event }
            if event.type == .leftMouseDown || event.type == .rightMouseDown {
                completion(.cancel)
                return event
            }
            let result = self.capture.receive(event)
            if result != .listening { completion(result) }
            return nil
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    static func confirm(_ shortcut: Shortcut) -> Bool {
        guard let warning = shortcut.warning else { return true }
        let alert = NSAlert()
        alert.messageText = "Use \(shortcut.label) as a global shortcut?"
        alert.informativeText = warning
        alert.addButton(withTitle: "Use Shortcut")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }
}
