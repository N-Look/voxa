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
        let app = AppController()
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
