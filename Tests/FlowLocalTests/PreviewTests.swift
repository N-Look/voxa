import AppKit
import XCTest
@testable import FlowLocal

final class PreviewTests: XCTestCase {
    @MainActor
    private func bitmap(of view: NSView) throws -> NSBitmapImageRep {
        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        return bitmap
    }

    @MainActor
    private func pixels(of view: NSView) throws -> Data {
        try XCTUnwrap(bitmap(of: view).representation(using: .png, properties: [:]))
    }

    // All bars cross the horizontal center. Account for transparent hit padding
    // around the controls and use the actual backing resolution of each view.
    @MainActor
    private func centerRow(of view: NSView) throws -> [NSColor] {
        let image = try bitmap(of: view)
        let rows = (0..<image.pixelsHigh).filter {
            (image.colorAt(x: image.pixelsWide / 2, y: $0)?.alphaComponent ?? 0) > 0.1
        }
        let y = rows.isEmpty ? image.pixelsHigh / 2 : rows[rows.count / 2]
        return try (0..<image.pixelsWide).map {
            try XCTUnwrap(image.colorAt(x: $0, y: y)?.usingColorSpace(.sRGB))
        }
    }

    @MainActor
    private func checkHover(_ button: NSButton, inspect: (Bool) throws -> Void) throws {
        let options: NSTrackingArea.Options = [.activeAlways, .mouseEnteredAndExited, .inVisibleRect]
        XCTAssertTrue(button.trackingAreas.contains { $0.options.isSuperset(of: options) })
        // Exercise only this off-screen control. No event goes to the system.
        func event(_ type: NSEvent.EventType) throws -> NSEvent {
            try XCTUnwrap(NSEvent.enterExitEvent(with: type, location: .zero, modifierFlags: [],
                timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, trackingNumber: 0, userData: nil))
        }
        let original = try pixels(of: button)
        let frame = button.frame
        try inspect(false)
        button.mouseEntered(with: try event(.mouseEntered))
        try inspect(true)
        XCTAssertNotEqual(try pixels(of: button), original)
        XCTAssertEqual(button.frame, frame)
        button.mouseExited(with: try event(.mouseExited))
        XCTAssertEqual(try pixels(of: button), original)
    }

    @MainActor
    func testIdleControlPassesThroughWhenUnavailableAndNeverTakesFocus() async throws {
        _ = NSApplication.shared
        try XCTSkipIf(NSScreen.screens.isEmpty, "No display is attached.")
        var presented: [NSPanel] = []
        let preview = PreviewPanel { presented.append($0) }
        var starts = 0
        preview.onStartHandsFree = { starts += 1 }
        preview.idle()
        let idle = try XCTUnwrap(presented.last)
        let start = try XCTUnwrap(idle.contentView as? NSButton)
        XCTAssertFalse(idle.canBecomeKey)
        XCTAssertFalse(idle.canBecomeMain)
        XCTAssertTrue(idle.styleMask.contains(.nonactivatingPanel))
        XCTAssertEqual(idle.level, .floating)
        XCTAssertTrue(idle.ignoresMouseEvents)
        XCTAssertFalse(start.isEnabled)
        XCTAssertEqual(start.accessibilityLabel(), "Voxa unavailable")
        func checkBlank() throws {
            XCTAssertNil(start.toolTip)
            let row = try centerRow(of: start)
            let opaque = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency ||
                NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
            XCTAssertTrue(row[(row.count / 3)..<(2 * row.count / 3)].allSatisfy {
                $0.alphaComponent > 0.1 && (opaque || $0.alphaComponent < 1) &&
                    max($0.redComponent, $0.greenComponent, $0.blueComponent) < 0.03
            })
        }
        try checkBlank()
        preview.isReady = true
        XCTAssertFalse(idle.ignoresMouseEvents)
        XCTAssertTrue(start.acceptsFirstMouse(for: nil))
        XCTAssertTrue(start.refusesFirstResponder)
        XCTAssertEqual(start.accessibilityLabel(), "Start hands-free dictation")
        try checkHover(start) { _ in try checkBlank() }
        start.performClick(nil)
        XCTAssertEqual(starts, 1)
        preview.hide()
        start.performClick(nil)
        XCTAssertEqual(starts, 1)
    }

    @MainActor
    func testExpandingMeterAndTranscriptLeaveOnlyTheHandsFreeButtonsClickable() async throws {
        _ = NSApplication.shared
        try XCTSkipIf(NSScreen.screens.isEmpty, "No display is attached.")
        var presented: [NSPanel] = []
        let preview = PreviewPanel { presented.append($0) }
        var finishes = 0
        preview.onFinish = { [weak preview] in
            finishes += 1
            preview?.finishing()
        }
        preview.isReady = true
        preview.idle()
        let idle = try XCTUnwrap(presented.last).frame
        preview.show(on: nil)
        defer { preview.hide() }
        let panel = try XCTUnwrap(presented.last)
        let transcript = try XCTUnwrap(panel.contentView?.subviews.compactMap { $0 as? TranscriptView }.first)
        let meter = try XCTUnwrap(panel.contentView?.subviews.first { $0 !== transcript })
        XCTAssertTrue(panel.ignoresMouseEvents)
        XCTAssertFalse(panel.canBecomeKey)
        XCTAssertEqual(panel.frame.size, NSSize(width: 100, height: 38))
        XCTAssertEqual(panel.frame.minY, idle.minY)
        XCTAssertEqual(panel.frame.midX, idle.midX)
        let compact = panel.frame
        preview.listening(handsFree: false)
        XCTAssertEqual(panel.frame, compact)
        preview.setHandsFree(true)
        let left = try XCTUnwrap(presented.dropLast().last)
        let target = try XCTUnwrap(presented.last)
        let tick = try XCTUnwrap(target.contentView as? NSButton)
        XCTAssertLessThan(left.frame.maxX, target.frame.minX)
        XCTAssertEqual(compact.midX - left.frame.midX, target.frame.midX - compact.midX)
        for (window, label) in [(left, "Cancel dictation"), (target, "Finish and paste")] {
            let button = try XCTUnwrap(window.contentView as? NSButton)
            XCTAssertTrue(panel.frame.contains(window.frame))
            XCTAssertEqual(window.frame.midY, compact.midY)
            XCTAssertEqual(window.level, panel.level)
            XCTAssertFalse(window.ignoresMouseEvents)
            XCTAssertTrue(window.styleMask.contains(.nonactivatingPanel))
            XCTAssertTrue(button.acceptsFirstMouse(for: nil))
            XCTAssertTrue(button.refusesFirstResponder)
            XCTAssertEqual(button.accessibilityLabel(), label)
            XCTAssertEqual(button.bounds.size, NSSize(width: 34, height: 34))
            try checkHover(button) { hovered in
                XCTAssertFalse(window.canBecomeKey || window.canBecomeMain)
                let row = try centerRow(of: button)
                let width = CGFloat(row.filter { $0.alphaComponent > 0.5 }.count) * button.bounds.width / CGFloat(row.count)
                XCTAssertEqual(width, hovered ? 24 : 22, accuracy: 0.5)
            }
        }
        XCTAssertEqual(panel.frame, compact)
        XCTAssertEqual(meter.frame.size, compact.size)
        XCTAssertNil(meter.layer?.mask)
        let tickFrame = target.frame
        let cancelFrame = left.frame
        let words = "I can still see what I'm dictating."
        preview.update(text: words, settled: "I can still")
        XCTAssertEqual(transcript.accessibilityValue() as? String, words)
        XCTAssertEqual(target.frame, tickFrame)
        XCTAssertEqual(left.frame, cancelFrame)
        XCTAssertGreaterThan(panel.frame.height, compact.height)
        XCTAssertEqual(panel.frame.minY, compact.minY)
        let before = panel.convertToScreen(transcript.convert(transcript.bounds, to: nil))
        tick.performClick(nil)
        XCTAssertEqual(finishes, 1)
        XCTAssertTrue(meter.isHidden)
        XCTAssertFalse(transcript.isHidden)
        XCTAssertEqual(panel.convertToScreen(transcript.convert(transcript.bounds, to: nil)), before)
        let final = words + " One more word."
        preview.update(text: final, settled: final)
        XCTAssertEqual(transcript.accessibilityValue() as? String, final)
        preview.finishing()
        preview.setHandsFree(true)
        tick.performClick(nil)
        XCTAssertEqual(finishes, 1)
        XCTAssertTrue(meter.isHidden)
        preview.idle()
        XCTAssertTrue(transcript.isHidden)
        XCTAssertNil(transcript.accessibilityValue())
        XCTAssertEqual(target.frame, idle)
        tick.performClick(nil)
        XCTAssertEqual(finishes, 1)
        preview.show(on: nil)
        preview.listening(handsFree: false)
        XCTAssertFalse(meter.isHidden)
        XCTAssertEqual(panel.frame.size, compact.size)
        preview.finishing()
        XCTAssertTrue(meter.isHidden)
        XCTAssertTrue(transcript.isHidden)
    }

    @MainActor
    func testCancelOnlyActsOnAnActiveHandsFreeTake() async throws {
        _ = NSApplication.shared
        try XCTSkipIf(NSScreen.screens.isEmpty, "No display is attached.")
        var presented: [NSPanel] = []
        let preview = PreviewPanel { presented.append($0) }
        defer { preview.hide() }
        var cancellations = 0
        preview.onCancel = { [weak preview] in
            cancellations += 1
            preview?.idle()
        }
        preview.onFinish = { XCTFail("Cancel must never paste") }
        preview.show(on: nil)
        preview.listening(handsFree: true)
        let cancel = try XCTUnwrap(presented.dropLast().last?.contentView as? NSButton)
        let tick = try XCTUnwrap(presented.last?.contentView as? NSButton)
        cancel.performClick(nil)
        XCTAssertEqual(cancellations, 1)
        cancel.performClick(nil)
        tick.performClick(nil)
        preview.show(on: nil)
        preview.listening(handsFree: false)
        cancel.performClick(nil)
        preview.setHandsFree(true)
        preview.finishing()
        cancel.performClick(nil)
        XCTAssertEqual(cancellations, 1)
    }

    @MainActor
    func testWaveformStaysVisibleThroughPausesInBothModes() async throws {
        _ = NSApplication.shared
        try XCTSkipIf(NSScreen.screens.isEmpty, "No display is attached.")
        var presented: [NSPanel] = []
        let preview = PreviewPanel { presented.append($0) }
        defer { preview.hide() }
        preview.show(on: nil)
        let meter = try XCTUnwrap(presented.last?.contentView?.subviews.first { !($0 is TranscriptView) })
        func isBlue(_ color: NSColor) -> Bool {
            color.alphaComponent > 0.3 && color.blueComponent - color.redComponent > 0.15
        }
        func checkWaveformOnly(handsFree: Bool) throws {
            XCTAssertEqual(meter.frame.size, NSSize(width: 100, height: 38))
            let row = try centerRow(of: meter)
            let first = try XCTUnwrap(row.firstIndex(where: isBlue))
            let last = try XCTUnwrap(row.lastIndex(where: isBlue))
            // Hands-free bars must fit between the two 24-point hover circles.
            let margin = row.count * (handsFree ? 31 : 8) / 100
            XCTAssertGreaterThanOrEqual(first, margin)
            XCTAssertGreaterThanOrEqual(row.count - 1 - last, margin)
            XCTAssertLessThanOrEqual(abs(first - (row.count - 1 - last)), 1)
            // Ignore the outline, which can turn white in Increase Contrast.
            let inside = row.dropFirst(row.count / 10).dropLast(row.count / 10)
            XCTAssertFalse(inside.contains { $0.alphaComponent > 0.5 && $0.redComponent > 0.85 })
        }
        for handsFree in [false, true] {
            preview.listening(handsFree: handsFree)
            XCTAssertEqual(meter.accessibilityValue() as? String, handsFree ? "Hands-free" : "Listening")
            try checkWaveformOnly(handsFree: handsFree)
            let resting = try pixels(of: meter)
            for _ in 0..<20 { preview.setLevel(0.02) }
            XCTAssertEqual(try pixels(of: meter), resting)
            for _ in 0..<20 { preview.setLevel(0.8) }
            try checkWaveformOnly(handsFree: handsFree)
            if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                XCTAssertNotEqual(try pixels(of: meter), resting)
            }
            for _ in 0..<20 { preview.setLevel(0) }
            XCTAssertEqual(try pixels(of: meter), resting)
        }
    }

    @MainActor
    func testRecordingModesKeepStatusAccessibleWithoutDrawingTheLabel() async throws {
        _ = NSApplication.shared
        try XCTSkipIf(NSScreen.screens.isEmpty, "No display is attached.")
        var presented: [NSPanel] = []
        let preview = PreviewPanel { presented.append($0) }
        defer { preview.hide() }
        preview.show(on: nil)
        let panel = try XCTUnwrap(presented.last)
        let surfaces = try XCTUnwrap(panel.contentView).subviews.compactMap { $0 as? Surface }
        let meter = try XCTUnwrap(surfaces.first { !($0 is TranscriptView) })
        XCTAssertEqual(surfaces.count, 2)
        let workspace = NSWorkspace.shared
        let opaque = workspace.accessibilityDisplayShouldReduceTransparency || workspace.accessibilityDisplayShouldIncreaseContrast
        for surface in surfaces {
            let background = try XCTUnwrap(surface.layer?.backgroundColor)
            XCTAssertEqual(background.alpha, opaque ? 1 : 0.74, accuracy: 0.01)
            XCTAssertEqual(try XCTUnwrap(NSColor(cgColor: background)?.usingColorSpace(.sRGB)).redComponent,
                           0, accuracy: 0.01)
        }
        for handsFree in [false, true] {
            preview.listening(handsFree: handsFree, matchingVoice: true)
            XCTAssertEqual(meter.accessibilityValue() as? String, "My Voice")
            let matching = try pixels(of: meter)
            preview.update(text: "Fresh words", settled: "")
            XCTAssertEqual(meter.accessibilityValue() as? String, handsFree ? "Hands-free" : "Listening")
            XCTAssertEqual(try pixels(of: meter), matching)
        }
    }

    @MainActor
    func testPreviewShowsLastThreeLinesAndClearsBetweenHolds() async {
        let preview = TranscriptView()
        let lines = "first\nsecond\nthird\nfourth\nfifth"
        preview.update(text: lines, settled: "first\nsecond\nthird", width: 440)
        XCTAssertEqual(preview.accessibilityValue() as? String, "third\nfourth\nfifth")
        XCTAssertEqual(preview.frame.size.width, 440)
        let multiline = preview.frame.height
        preview.update(text: "New words", settled: "", width: 440)
        XCTAssertEqual(preview.accessibilityValue() as? String, "New words")
        XCTAssertLessThan(preview.frame.height, multiline)
        preview.clear()
        XCTAssertTrue(preview.isHidden)
        XCTAssertNil(preview.accessibilityValue())
    }

    @MainActor
    func testLongTranscriptRendersBoundedTailAtUnicodeBoundaries() async throws {
        let preview = TranscriptView()
        let prefix = String(repeating: "An earlier phrase with a name, José. ", count: 3000)
        let tail = String(repeating: "a", count: 520) + " on Thursday 🍏"
        preview.update(text: prefix + tail, settled: prefix, width: 320)
        let visible = try XCTUnwrap(preview.accessibilityValue() as? String)
        XCTAssertTrue(visible.hasSuffix("on Thursday 🍏"))
        XCTAssertFalse(visible.contains("�"))
        XCTAssertLessThan(visible.count, 200)
        XCTAssertLessThanOrEqual(preview.frame.height, 110)
        XCTAssertLessThanOrEqual(preview.frame.width, 320)
    }
}
