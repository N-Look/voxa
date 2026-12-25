import AppKit
import XCTest
@testable import FlowLocal

final class PasteTests: XCTestCase {
    func testSecondHoldDoesNotUseUpFirstPasteTimeout() {
        let start = ContinuousClock.now
        var wait = LocalPaste.ReleaseWait(start: start)
        XCTAssertFalse(wait.expired(at: start + .seconds(1), anotherHold: false))
        XCTAssertFalse(wait.expired(at: start + .seconds(2), anotherHold: true))
        XCTAssertFalse(wait.expired(at: start + .seconds(15), anotherHold: true))
        XCTAssertFalse(wait.expired(at: start + .seconds(16), anotherHold: false))
        XCTAssertTrue(wait.expired(at: start + .seconds(17), anotherHold: false))
    }

    func testCodexAlwaysUsesPasteRegardlessOfAdvertisedAXSupport() {
        for canReplace in [true, false] {
            for exact in [true, false] {
                XCTAssertEqual(Destination.route(isCodex: true, canReplace: canReplace, hasExactPoint: exact), .paste)
            }
        }
        XCTAssertEqual(Destination.route(isCodex: false, canReplace: true, hasExactPoint: true), .direct)
        XCTAssertEqual(Destination.route(isCodex: false, canReplace: false, hasExactPoint: true), .paste)
        XCTAssertEqual(Destination.route(isCodex: false, canReplace: true, hasExactPoint: false), .paste)
    }

    func testCodexAcceptsWebComposerButNotSecureOrDisabledElements() {
        XCTAssertTrue(Destination.accepts(role: "AXGroup", subrole: nil, codex: true))
        XCTAssertTrue(Destination.accepts(role: "AXWebArea", subrole: nil, codex: true))
        XCTAssertTrue(Destination.accepts(role: "AXTextArea", subrole: "AXContentEditable" as CFString, codex: true))
        XCTAssertFalse(Destination.accepts(role: "AXWebArea", subrole: nil))
        for subrole in ["AXSecureTextField", "AXPasswordField"] {
            XCTAssertFalse(Destination.accepts(role: "AXTextField", subrole: subrole as CFString, codex: true))
        }
        XCTAssertFalse(Destination.accepts(role: "AXTextField", subrole: nil, enabled: kCFBooleanFalse, codex: true))
        XCTAssertFalse(Destination.accepts(role: "AXButton", subrole: nil, codex: true))
    }

    @MainActor
    func testRestoresMultipleItemsAndFormats() async throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let data = Data([0, 1, 2, 3])
        let opaque = NSPasteboard.PasteboardType("local.flowclone.test")
        let first = NSPasteboardItem(), second = NSPasteboardItem()
        first.setString("original", forType: .string)
        first.setData(data, forType: opaque)
        second.setString("second", forType: .string)
        XCTAssertTrue(board.writeObjects([first, second]))
        let lease = try XCTUnwrap(ClipboardLease(board))
        XCTAssertTrue(lease.stage("Thursday"))
        XCTAssertEqual(board.string(forType: .string), "Thursday")
        XCTAssertTrue(lease.isCurrent)
        lease.restore()
        let restored = try XCTUnwrap(board.pasteboardItems)
        XCTAssertEqual(restored.compactMap { $0.string(forType: .string) }, ["original", "second"])
        XCTAssertEqual(restored.first?.data(forType: opaque), data)
        XCTAssertFalse(lease.isCurrent)
    }

    @MainActor
    func testDoesNotClobberConcurrentCopyOrReadConcealedData() async throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.setString("before", forType: .string)
        let stale = try XCTUnwrap(ClipboardLease(board))
        board.clearContents()
        board.setString("newer", forType: .string)
        XCTAssertFalse(stale.stage("stale"))
        let lease = try XCTUnwrap(ClipboardLease(board))
        XCTAssertTrue(lease.stage("temporary"))
        board.clearContents()
        board.setString("keep", forType: .string)
        lease.restore()
        XCTAssertEqual(board.string(forType: .string), "keep")
        board.clearContents()
        board.setData(Data(), forType: .init("org.nspasteboard.ConcealedType"))
        XCTAssertNil(ClipboardLease(board))
    }

    @MainActor
    func testEmptyClipboardIsRestored() async throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.clearContents()
        let lease = try XCTUnwrap(ClipboardLease(board))
        XCTAssertTrue(lease.stage("temporary"))
        lease.restore()
        XCTAssertTrue(board.pasteboardItems?.isEmpty == true)
    }
}
