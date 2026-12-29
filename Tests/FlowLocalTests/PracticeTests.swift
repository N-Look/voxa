import AppKit
import SwiftUI
import XCTest
@testable import FlowLocal

@MainActor
private final class TestEditorWindow: NSWindow {
    var focused = true
    override var isKeyWindow: Bool { focused }
}

final class PracticeTests: XCTestCase {
    @MainActor
    func testTwoRealPracticeEditsTeachExactlyOneSpelling() async throws {
        _ = NSApplication.shared
        let window = TestEditorWindow(contentRect: NSRect(x: 0, y: 0, width: 450, height: 200),
                                      styleMask: [.titled], backing: .buffered, defer: false)
        let view = PracticeTextView(frame: window.contentView!.bounds)
        window.contentView = view
        XCTAssertTrue(window.makeFirstResponder(view))
        var settings = DictationSettings()
        let observer = CorrectionObserver(interval: .milliseconds(10), settle: .milliseconds(40))
        var observations = 0
        view.string = "🌎 Context."
        for take in 1...2 {
            view.setSelectedRange(NSRange(location: view.string.utf16.count, length: 0))
            let target = try XCTUnwrap(PracticeInsertion(view))
            guard case .inserted = target.insert("Call Jon.") else { return XCTFail("Insert failed") }
            let probe = try XCTUnwrap(target.correctionProbe)
            XCTAssertEqual(probe.span.original, " Call Jon.")
            observer.watch(probe) { change in
                observations += 1
                settings.observe(change)
            }
            try await Task.sleep(for: .milliseconds(35))
            let wrong = (view.string as NSString).range(of: "Jon", options: .backwards)
            view.insertText("John", replacementRange: wrong)
            let deadline = ContinuousClock.now + .seconds(1)
            while observations < take, ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(10))
            }
            XCTAssertEqual(observations, take)
            XCTAssertEqual(settings.rules.count, take - 1)
        }
        XCTAssertEqual(DictationFormatter(settings).format("Call Jon."), "Call John.")
        XCTAssertEqual(view.string, "🌎 Context. Call John. Call John.")
        view.clear()
    }

    @MainActor
    func testHoldPreviewReleaseEditAndResumeWithLocalSpeech() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["FLOW_PARAKEET_TEST"] == "1")
        _ = NSApplication.shared
        try await ParakeetService.shared.prepare(at: ParakeetTests.directory)
        let window = TestEditorWindow(contentRect: NSRect(x: 0, y: 0, width: 450, height: 200),
                                      styleMask: [.titled], backing: .buffered, defer: false)
        let editor = PracticeTextView(frame: window.contentView!.bounds)
        editor.isRichText = false
        editor.allowsUndo = true
        window.contentView = editor
        XCTAssertTrue(window.makeFirstResponder(editor))
        let holds = HoldCoordinator<EditorTarget>()
        let history = try testHistory()
        let key = HoldShortcut()
        let preview = TranscriptView()
        defer { key.close() }
        key.onRelease = { holds.release() }

        func dictate(_ phrase: String, sampleRate: Int) async throws {
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
            defer { try? FileManager.default.removeItem(at: file) }
            let synth = Process()
            synth.executableURL = URL(fileURLWithPath: "/usr/bin/say")
            synth.arguments = ["-o", file.path, "--data-format=LEI16@\(sampleRate)", "-v", "Samantha", phrase]
            try synth.run()
            synth.waitUntilExit()
            XCTAssertEqual(synth.terminationStatus, 0)
            let original = editor.string
            let initialCount = history.entries.count
            var sawPreview = false
            var finished = 0
            let recording = RecordedTake(file: file) { [weak key] in key?.handle(down: false) }
            holds.onEvent = { event in
                if case let .transcript(text, settled) = event, holds.isHolding {
                    preview.update(text: text, settled: settled, width: 440)
                    sawPreview = sawPreview || !preview.isHidden
                    XCTAssertEqual(editor.string, original, "Changed text before key release")
                    XCTAssertEqual(history.entries.count, initialCount, "A partial preview was logged")
                    XCTAssertTrue(window.firstResponder === editor)
                }
                if event == .idle { preview.clear() }
            }
            holds.onProcessed = { _, _ in finished += 1 }
            key.onPress = {
                holds.press(speech: recording, formatter: DictationFormatter(DictationSettings()),
                            saveFinal: history.recorder(), captureAtRelease: {
                    .init(target: PracticeInsertion(editor).map(EditorTarget.practice))
                })
            }
            defer {
                holds.onEvent = { _ in }
                key.onPress = {}
                holds.interrupt()
            }
            key.handle(down: true)
            key.handle(down: true)
            let deadline = ContinuousClock.now + .seconds(15)
            while holds.busy {
                guard ContinuousClock.now < deadline else { throw SpeechFailure.timeout }
                try await Task.sleep(for: .milliseconds(15))
            }
            XCTAssertTrue(sawPreview)
            XCTAssertTrue(preview.isHidden)
            XCTAssertEqual(finished, 1)
            XCTAssertTrue(holds.uninserted.isEmpty)
            await history.flush()
            XCTAssertNil(history.issue)
            XCTAssertEqual(history.entries.count, initialCount + 1)
        }

        // Switch from a MacBook mic rate to an AirPods mic rate between holds.
        try await dictate("Please move the review to Tuesday.", sampleRate: 48_000)
        let wrong = (editor.string as NSString).range(of: "Tuesday", options: .caseInsensitive)
        guard wrong.location != NSNotFound else { return XCTFail("Expected Tuesday on the first hold") }
        editor.setSelectedRange(NSRange(location: wrong.location, length: editor.string.utf16.count - wrong.location))
        editor.deleteBackward(nil)
        let afterEdit = editor.string
        try await dictate("Thursday at three.", sampleRate: 24_000)
        let normalized = RecognitionBenchmark.words(editor.string).map { $0 == "3" ? "three" : $0 }
        XCTAssertEqual(normalized, RecognitionBenchmark.words("Please move the review to Thursday at three."))
        editor.undoManager?.undo()
        XCTAssertEqual(editor.string, afterEdit)
        XCTAssertEqual(history.entries.map { RecognitionBenchmark.words($0.text).map { $0 == "3" ? "three" : $0 } },
                       [RecognitionBenchmark.words("Thursday at three."),
                        RecognitionBenchmark.words("Please move the review to Tuesday.")])
    }

    @MainActor
    func testSwitchWindowsBeforeReleaseAndMoveCaretWhileFinishing() async throws {
        _ = NSApplication.shared
        let windows = (0..<2).map { _ in
            TestEditorWindow(contentRect: NSRect(x: 0, y: 0, width: 450, height: 200),
                             styleMask: [.titled], backing: .buffered, defer: false)
        }
        let editors = windows.map { window in
            let view = PracticeTextView(frame: window.contentView!.bounds)
            window.contentView = view
            XCTAssertTrue(window.makeFirstResponder(view))
            view.string = "Meet Tuesday at noon"
            view.setSelectedRange(NSRange(location: 0, length: 0))
            return view
        }
        let holds = HoldCoordinator<EditorTarget>()
        var listening = false
        holds.onEvent = { listening = $0 == .listening }
        func focus(_ index: Int) {
            for i in windows.indices { windows[i].focused = i == index }
        }
        func wait(until done: () -> Bool) async throws {
            let deadline = ContinuousClock.now + .seconds(2)
            while !done() {
                guard .now < deadline else { throw SpeechFailure.timeout }
                await Task.yield()
            }
        }
        let sample = PasteSample().settledText
        for i in 0...2 {
            focus(0)
            holds.press(speech: PasteSample(), captureAtRelease: {
                let target = editors.compactMap { PracticeInsertion($0) }.first
                return .init(target: target.map(EditorTarget.practice))
            })
            try await wait { listening }
            focus(1)
            if i > 0 { focus(0) }
            let editor = editors[i == 0 ? 1 : 0]
            editor.setSelectedRange(NSRange(location: 5, length: 7))
            holds.release()
            if i == 2 { editor.setSelectedRange(NSRange(location: 0, length: 0)) }
            try await wait { !holds.busy }
            XCTAssertEqual(editor.string, "Meet \(sample) at noon")
            if i == 0 { XCTAssertEqual(editors[0].string, "Meet Tuesday at noon") }
            XCTAssertEqual(holds.uninserted.map(\.text), i == 2 ? [sample] : [])
        }
    }

    @MainActor
    func testSelectionUndoAndRapidHoldsInsidePracticeEditor() async throws {
        _ = NSApplication.shared
        let window = TestEditorWindow(contentRect: NSRect(x: 0, y: 0, width: 450, height: 200),
                                      styleMask: [.titled], backing: .buffered, defer: false)
        let editor = PracticeTextView(frame: window.contentView!.bounds)
        editor.allowsUndo = true
        editor.isRichText = false
        window.contentView = editor
        XCTAssertTrue(window.makeFirstResponder(editor))
        editor.string = "Meet Tuesday"
        editor.setSelectedRange(NSRange(location: 5, length: 7))
        let first = try XCTUnwrap(PracticeInsertion(editor))
        let second = try XCTUnwrap(PracticeInsertion(editor))
        guard case .inserted = first.insert("Thursday") else { return XCTFail("Could not replace selection") }
        XCTAssertEqual(editor.string, "Meet Thursday")
        second.rebase(after: first)
        guard case .inserted = second.insert("at noon") else { return XCTFail("Could not continue") }
        XCTAssertEqual(editor.string, "Meet Thursday at noon")
        editor.undoManager?.undo()
        XCTAssertEqual(editor.string, "Meet Thursday")
        let moved = try XCTUnwrap(PracticeInsertion(editor))
        editor.setSelectedRange(NSRange(location: 0, length: 0))
        guard case .refused = moved.insert("stale") else { return XCTFail("Followed changed cursor") }
        let blurred = try XCTUnwrap(PracticeInsertion(editor))
        window.focused = false
        guard case .refused = blurred.insert("stale") else { return XCTFail("Followed lost focus") }
        XCTAssertNil(PracticeInsertion(editor))
        editor.clear()
        XCTAssertEqual(editor.string, "")
        XCTAssertFalse(editor.undoManager?.canUndo == true)
    }

    @MainActor
    func testSettingsLayouts() async throws {
        guard ProcessInfo.processInfo.environment["FLOW_LAYOUT_TEST"] == "1" else {
            throw XCTSkip("Set FLOW_LAYOUT_TEST=1 to render local settings pages")
        }
        _ = NSApplication.shared
        let history = try testHistory()
        let now = Date()
        let noon = Calendar.current.startOfDay(for: now).addingTimeInterval(12 * 3600)
        for (seconds, text) in [(0.0, "I don't know if we can make it to the station by six."),
                                (135.0, "Let's move the meeting to Thursday. I'll send a new invitation when I get back."),
                                (320.0, "Could you send me the notes from yesterday’s design review? I’d like to check the mobile layout and the new keyboard shortcuts before we share the next build with the rest of the team."),
                                (86400.0, "Pick up the keys on the way home.")].reversed() {
            history.recorder()?(text, min(now, noon).addingTimeInterval(-seconds))
        }
        await history.flush()
        let app = AppController(voice: VoiceSetup(available: true, configured: false), history: history)
        let originalIcon = NSApp.applicationIconImage
        if let icon = NSImage(contentsOfFile: "build/AppIcon.icns") { NSApp.applicationIconImage = icon }
        defer { NSApp.applicationIconImage = originalIcon }
        let output = URL(filePath: ".build/layout")
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        for page in SettingsPage.allCases {
            let host = NSHostingView(rootView: SettingsView(app: app, initialPage: page))
            let size = host.fittingSize
            XCTAssertEqual(size, CGSize(width: 826, height: 584))
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
            window.contentView = host
            for mode in [NSAppearance.Name.aqua, .darkAqua] {
                window.appearance = NSAppearance(named: mode)
                host.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(100))
                let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: bitmap)
                let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                try data.write(to: output.appendingPathComponent("\(page)-\(mode.rawValue).png"))
            }
        }
    }
}

/// Feed a test recording through local recognition, using its exact end as
/// key-up. The hotkey is never registered globally and the mic stays closed.
@MainActor
private final class RecordedTake: SpeechSession {
    let settledText = ""
    private let file: URL
    private let release: () -> Void
    private var result: Task<String, Error>?

    init(file: URL, release: @escaping () -> Void) {
        self.file = file
        self.release = release
    }

    func start(onText: @escaping (String) -> Void, onLevel: @escaping (Float) -> Void,
               onFailure: @escaping (String) -> Void) async throws {
        result = Task { [file, release] in
            do {
                return try await LocalSpeech.transcribeFixture(file, engine: .parakeet, review: true,
                                                               onRelease: release, onText: onText)
            } catch {
                onFailure("Local fixture failed")
                throw error
            }
        }
    }

    func stop() async throws -> String {
        guard let result else { throw SpeechFailure.unavailable }
        return try await result.value
    }

    func cancel() { result?.cancel() }
}
