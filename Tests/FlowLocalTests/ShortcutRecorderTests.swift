import AppKit
import Carbon.HIToolbox
import IOKit.hidsystem
import XCTest
@testable import FlowLocal

final class ShortcutRecorderTests: XCTestCase {
    private func event(_ type: NSEvent.EventType, _ code: Int, _ flags: NSEvent.ModifierFlags = [],
                       repeatKey: Bool = false) -> NSEvent {
        NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags, timestamp: 0,
                         windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "",
                         isARepeat: repeatKey, keyCode: UInt16(code))!
    }

    func testRecordChordWithEarlyModifierReleaseAndRepeats() {
        var capture = ShortcutCapture()
        XCTAssertEqual(capture.receive(event(.flagsChanged, kVK_Command, .command)), .listening)
        let flags: NSEvent.ModifierFlags = [.command, .option, .shift, .control, .capsLock, .numericPad]
        XCTAssertEqual(capture.receive(event(.keyDown, kVK_ANSI_K, flags)), .listening)
        XCTAssertEqual(capture.receive(event(.keyDown, kVK_ANSI_K, flags, repeatKey: true)), .listening)
        XCTAssertEqual(capture.receive(event(.flagsChanged, kVK_Command)), .listening)
        XCTAssertEqual(capture.receive(event(.keyUp, kVK_ANSI_G)), .listening)
        let expected = Shortcut(key: kVK_ANSI_K, modifiers: controlKey | optionKey | shiftKey | cmdKey)
        XCTAssertEqual(capture.receive(event(.keyUp, kVK_ANSI_K)), .captured(expected))
        XCTAssertEqual(Shortcut(rawValue: expected.rawValue), expected)
    }

    func testEscapeAndFunctionKeys() {
        var capture = ShortcutCapture()
        XCTAssertEqual(capture.receive(event(.keyDown, kVK_Escape, .command)), .cancel)
        XCTAssertEqual(capture.receive(event(.flagsChanged, kVK_Function, .function)), .listening)
        XCTAssertEqual(capture.receive(event(.keyDown, kVK_F11, .function)), .listening)
        XCTAssertEqual(capture.receive(event(.flagsChanged, kVK_Function)), .listening)
        XCTAssertEqual(capture.receive(event(.keyUp, kVK_F11)), .captured(Shortcut(key: kVK_F11)))
        capture = ShortcutCapture()
        XCTAssertEqual(capture.receive(event(.flagsChanged, kVK_Function, .function)), .listening)
        XCTAssertEqual(capture.receive(event(.flagsChanged, kVK_Function)), .captured(.fn))
    }

    func testUnsupportedChordsDoNotSilentlyBindOneKey() {
        var capture = ShortcutCapture()
        _ = capture.receive(event(.keyDown, kVK_ANSI_A))
        guard case .invalid = capture.receive(event(.keyDown, kVK_ANSI_B)) else {
            return XCTFail("Accepted two typing keys")
        }
        capture = ShortcutCapture()
        _ = capture.receive(event(.flagsChanged, kVK_Function, .function))
        guard case .invalid = capture.receive(event(.keyDown, kVK_ANSI_K, .function)) else {
            return XCTFail("Dropped the Fn modifier")
        }
    }

    func testModifierOnlyAndOverlappingBindings() {
        var capture = ShortcutCapture()
        let right = Shortcut(key: kVK_RightOption)
        XCTAssertEqual(capture.receive(event(.flagsChanged, kVK_RightOption, .option)), .listening)
        XCTAssertEqual(capture.receive(event(.flagsChanged, kVK_RightOption)), .captured(right))
        XCTAssertNil(right.modifierState(code: kVK_Option, flags: .option))
        XCTAssertEqual(right.modifierState(code: kVK_RightOption, flags: .option), true)
        XCTAssertEqual(right.modifierState(code: kVK_RightOption, flags: []), false)
        let leftHeld = NSEvent.ModifierFlags(rawValue: UInt(NX_DEVICELALTKEYMASK)).union(.option)
        XCTAssertEqual(right.modifierState(code: kVK_RightOption, flags: leftHeld), false)
        XCTAssertFalse(right.conflicts(with: Shortcut(key: kVK_Option)))
        XCTAssertTrue(right.conflicts(with: .handsFree))
        XCTAssertFalse(right.conflicts(with: .controlShiftSpace))
        capture = ShortcutCapture()
        let pair = Shortcut(key: Shortcut.modifierChord, modifiers: cmdKey | shiftKey)
        XCTAssertEqual(capture.receive(event(.flagsChanged, kVK_Command, .command)), .listening)
        XCTAssertEqual(capture.receive(event(.flagsChanged, kVK_Shift, [.command, .shift])), .listening)
        XCTAssertEqual(capture.receive(event(.flagsChanged, kVK_Command, .shift)), .captured(pair))
        XCTAssertEqual(pair.modifierState(code: kVK_Shift, flags: [.command, .shift]), true)
        XCTAssertEqual(pair.modifierState(code: kVK_Shift, flags: .command), false)
        XCTAssertTrue(pair.conflicts(with: Shortcut(key: kVK_ANSI_X, modifiers: cmdKey | shiftKey)))
        XCTAssertTrue(pair.conflicts(with: pair))
        XCTAssertFalse(Shortcut.handsFree.conflicts(with: .controlShiftSpace))
    }

    func testOldAndNewSavedShortcutsAndValidation() throws {
        for name in ["controlShiftSpace", "controlOptionSpace", "controlShiftD", "controlOptionD", "fn", "f5", "f6", "f13"] {
            let shortcut = try XCTUnwrap(Shortcut(rawValue: name))
            XCTAssertEqual(Shortcut(rawValue: shortcut.rawValue), shortcut)
        }
        for invalid in ["", "nonsense", "-2:0", "0:-1", "2147483647:0", "1:1", "-1:0", "1:2:3"] {
            XCTAssertNil(Shortcut(rawValue: invalid))
        }
        XCTAssertEqual(Shortcut.controlShiftSpace.label, "⌃ ⇧ Space")
        XCTAssertEqual(Shortcut(key: kVK_F18, modifiers: cmdKey).label, "⌘ F18")
        XCTAssertEqual(Shortcut(key: kVK_LeftArrow).label, "←")
        XCTAssertNotNil(Shortcut(key: kVK_ANSI_V, modifiers: cmdKey).validationError)
        XCTAssertNotNil(Shortcut(key: kVK_ANSI_A).warning)
        XCTAssertNil(Shortcut(key: kVK_ANSI_A, modifiers: cmdKey | optionKey).warning)
    }

    @MainActor
    func testLocalMonitorConsumesChordAndStopsOnCancel() async {
        let app = NSApplication.shared
        let recorder = ShortcutRecorder()
        defer { recorder.stop() }
        var results: [ShortcutCapture.Result] = []
        let finish: (ShortcutCapture.Result) -> Void = { results.append($0); recorder.stop() }
        recorder.start(finish)
        app.sendEvent(event(.keyDown, kVK_ANSI_K, [.command, .shift]))
        app.sendEvent(event(.keyUp, kVK_ANSI_K, [.command, .shift]))
        let expected = Shortcut(key: kVK_ANSI_K, modifiers: cmdKey | shiftKey)
        XCTAssertEqual(results, [.captured(expected)])
        XCTAssertFalse(expected.label.contains("Key "))
        recorder.start(finish)
        app.sendEvent(event(.keyDown, kVK_Escape))
        XCTAssertEqual(results, [.captured(expected), .cancel])
    }

    @MainActor
    func testSettingsRecordBothShortcutsCancelAndRejectDuplicates() async throws {
        let application = NSApplication.shared
        let defaults = UserDefaults.standard
        let saved = ["shortcut", "handsFreeShortcut", "handsFree"].map { ($0, defaults.object(forKey: $0)) }
        let app = AppController(voice: VoiceSetup(available: false, configured: false), history: try testHistory())
        defer {
            app.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification))
            for (key, value) in saved { defaults.set(value, forKey: key) }
        }
        func record(_ code: Int, for target: ShortcutTarget) {
            app.recordShortcut(target)
            XCTAssertEqual(app.recordingShortcut, target)
            application.sendEvent(event(.keyDown, code, [.command, .option, .control]))
            application.sendEvent(event(.keyUp, code))
            XCTAssertNil(app.recordingShortcut)
        }
        record(kVK_F18, for: .dictation)
        try XCTSkipUnless(app.bound, "Test shortcut is unavailable")
        let original = app.shortcut
        XCTAssertEqual(original.key, kVK_F18)
        XCTAssertEqual(defaults.string(forKey: "shortcut"), original.rawValue)
        record(kVK_F19, for: .handsFree)
        XCTAssertTrue(app.handsFreeEnabled)
        XCTAssertEqual(app.handsFreeShortcut.key, kVK_F19)
        XCTAssertEqual(defaults.string(forKey: "handsFreeShortcut"), app.handsFreeShortcut.rawValue)
        record(kVK_F19, for: .dictation)
        XCTAssertNotNil(app.shortcutError)
        XCTAssertEqual(app.shortcut, original)
        app.recordShortcut(.dictation)
        application.sendEvent(event(.keyDown, kVK_Escape))
        XCTAssertNil(app.recordingShortcut)
        XCTAssertTrue(app.bound)
        XCTAssertEqual(app.shortcut, original)
        app.recordShortcut(.handsFree)
        app.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification))
        XCTAssertNil(app.recordingShortcut)
        XCTAssertTrue(app.handsFreeEnabled)
        app.allowHandsFree(false)
        XCTAssertFalse(app.handsFreeEnabled)
    }

    @MainActor
    func testRebindingToOccupiedKeyKeepsExistingRegistration() async throws {
        _ = NSApplication.shared
        let a = HoldShortcut(), b = HoldShortcut()
        defer { a.close(); b.close() }
        let first = Shortcut(key: kVK_F18, modifiers: controlKey | optionKey | cmdKey)
        let second = Shortcut(key: kVK_F19, modifiers: controlKey | optionKey | cmdKey)
        try XCTSkipUnless(a.bind(first) && b.bind(second), "Test shortcuts are unavailable")
        XCTAssertFalse(a.bind(second))
        XCTAssertFalse(b.bind(first))
        b.unbind()
        XCTAssertTrue(a.bind(second))
        XCTAssertTrue(b.bind(first))
    }
}
