import AppKit
import XCTest
@testable import FlowLocal

final class PreviewTests: XCTestCase {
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
