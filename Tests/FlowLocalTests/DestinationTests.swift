import XCTest
@testable import FlowLocal

final class DestinationTests: XCTestCase {
    func testSpokenWordReplacementAndContinuation() {
        XCTAssertEqual(InsertionPoint.spaced("Thursday.", left: " ", right: ".", adapt: true), "Thursday")
        XCTAssertEqual(InsertionPoint.spaced("At three.", left: " ", right: nil,
                                             beforeSpace: "y", adapt: true), "at three.")
        XCTAssertEqual(InsertionPoint.spaced("At home.", left: " ", right: nil,
                                             beforeSpace: ".", adapt: true), "At home.")
        XCTAssertEqual(InsertionPoint.spaced("API", left: "e", right: nil, adapt: true), " API")
        XCTAssertEqual(InsertionPoint.spaced("On Friday.", left: "y", right: "?", adapt: true), " on Friday")
        XCTAssertEqual(InsertionPoint.spaced("At three.", left: "y", right: "."), " At three.")
    }

    func testFieldAllowlistRejectsSecureAndNonTextControls() {
        XCTAssertTrue(Destination.accepts(role: "AXTextArea", subrole: nil))
        XCTAssertTrue(Destination.accepts(role: "AXTextArea", subrole: nil, enabled: kCFBooleanTrue))
        XCTAssertFalse(Destination.accepts(role: "AXTextArea", subrole: nil, enabled: kCFBooleanFalse))
        XCTAssertTrue(Destination.accepts(role: "AXTextField", subrole: "AXSearchField" as CFString))
        XCTAssertFalse(Destination.accepts(role: "AXTextField", subrole: "AXSecureTextField" as CFString))
        XCTAssertTrue(Destination.accepts(role: "AXTextArea", subrole: "CustomControl" as CFString))
        XCTAssertFalse(Destination.accepts(role: "AXTextArea", subrole: kCFBooleanTrue))
        XCTAssertFalse(Destination.accepts(role: "AXStaticText", subrole: nil))
    }

    func testSpacingAcrossHoldsAndWhileCorrecting() {
        XCTAssertEqual(InsertionPoint.spaced("  hello ", left: nil, right: nil), "hello")
        XCTAssertEqual(InsertionPoint.spaced("again", left: "o", right: nil), " again")
        XCTAssertEqual(InsertionPoint.spaced("Thursday", left: " ", right: " "), "Thursday")
        XCTAssertEqual(InsertionPoint.spaced("Thursday", left: "o", right: "a"), " Thursday ")
        XCTAssertEqual(InsertionPoint.spaced("Hello", left: "\n", right: "w"), "Hello ")
        XCTAssertNil(InsertionPoint.spaced(" \n ", left: "a", right: "b"))
    }

    func testSpacingRespectsPunctuation() {
        XCTAssertEqual(InsertionPoint.spaced(", then", left: "e", right: "."), ", then")
        XCTAssertEqual(InsertionPoint.spaced("yes", left: "(", right: ")"), "yes")
        XCTAssertEqual(InsertionPoint.spaced("it’s", left: ",", right: "a"), " it’s ")
        XCTAssertEqual(InsertionPoint.spaced("s", left: "'", right: " "), "s")
        XCTAssertEqual(InsertionPoint.spaced("10", left: "$", right: "%"), "10")
    }

    func testRejectsInvalidOrOverflowingRanges() {
        for range in [
            NSRange(location: NSNotFound, length: 0),
            NSRange(location: -1, length: 1),
            NSRange(location: 1, length: -1),
            NSRange(location: 1, length: Int.max),
            NSRange(location: 3, length: 2)
        ] {
            XCTAssertNil(InsertionPoint(range: range, documentLength: 4))
        }
    }

    func testReplacementTracksCaretInUTF16() throws {
        let before = try XCTUnwrap(InsertionPoint(
            range: NSRange(location: 2, length: 4), documentLength: 10
        ))
        XCTAssertNil(before.afterInserting(""))
        let after = try XCTUnwrap(before.afterInserting("🍏!"))
        XCTAssertEqual(after.range, NSRange(location: 5, length: 0))
        XCTAssertEqual(after.documentLength, 9)
    }

    func testEmptyRichTextPlaceholderDoesNotHideASuccessfulPaste() throws {
        func point(_ location: Int, _ length: Int) throws -> InsertionPoint {
            try XCTUnwrap(InsertionPoint(range: NSRange(location: location, length: 0), documentLength: length))
        }
        // "<p><br></p>" reads as one newline until text replaces it.
        let expected = try XCTUnwrap(point(0, 1).afterInserting("hello there."))
        XCTAssertTrue(expected.isReached(by: try point(12, 12)))
        XCTAssertTrue(expected.isReached(by: try point(12, 13)))
        XCTAssertFalse(expected.isReached(by: try point(0, 1)))
        XCTAssertFalse(expected.isReached(by: try point(12, 14)))
        XCTAssertFalse(expected.isReached(by: nil))
    }

    func testSpreadsheetCellGetsOneLine() {
        XCTAssertEqual(InsertionPoint.singleLine("1. Call Bob.\n2. Email Ann.\n\n3.\tBook the room."),
                       "1. Call Bob. 2. Email Ann. 3. Book the room.")
        XCTAssertEqual(InsertionPoint.singleLine("Paid"), "Paid")
    }

    func testRebaseFollowsOnlySuccessfulInsertionsAtTheSameTarget() throws {
        let start = try XCTUnwrap(InsertionPoint(
            range: NSRange(location: 2, length: 0), documentLength: 3
        ))
        let end = try XCTUnwrap(start.afterInserting(" yes"))
        var pending = start
        pending.rebase(sameField: false, from: start, to: end)
        XCTAssertEqual(pending, start)
        pending.rebase(sameField: true, from: start, to: nil)
        XCTAssertEqual(pending, start)
        pending.rebase(sameField: true, from: start, to: end)
        XCTAssertEqual(pending, end)
        pending.rebase(sameField: true, from: start, to: end)
        XCTAssertEqual(pending, end)
    }

    func testRebaseDoesNotFollowManualCursorMovesOrDocumentChanges() throws {
        let start = try XCTUnwrap(InsertionPoint(
            range: NSRange(location: 2, length: 0), documentLength: 3
        ))
        let end = try XCTUnwrap(start.afterInserting(" yes"))
        for original in [
            InsertionPoint(range: NSRange(location: 1, length: 0), documentLength: 3),
            InsertionPoint(range: NSRange(location: 2, length: 1), documentLength: 3),
            InsertionPoint(range: NSRange(location: 2, length: 0), documentLength: 4)
        ] {
            var pending = try XCTUnwrap(original)
            pending.rebase(sameField: true, from: start, to: end)
            XCTAssertEqual(pending, original)
        }
    }
}
