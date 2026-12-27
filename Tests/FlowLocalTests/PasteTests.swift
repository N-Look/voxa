import AppKit
import ApplicationServices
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

    func testWebContentAlwaysUsesPasteRegardlessOfAdvertisedAXSupport() {
        for canReplace in [true, false] {
            for exact in [true, false] {
                XCTAssertEqual(Destination.route(isWeb: true, canReplace: canReplace, hasExactPoint: exact), .paste)
            }
        }
        XCTAssertEqual(Destination.route(isWeb: false, canReplace: true, hasExactPoint: true), .direct)
        XCTAssertEqual(Destination.route(isWeb: false, canReplace: false, hasExactPoint: true), .paste)
        XCTAssertEqual(Destination.route(isWeb: false, canReplace: true, hasExactPoint: false), .paste)
    }

    func testAnyAppCanPasteThroughItsWindowOrPageButNotSecureOrDisabledElements() {
        for role in ["AXWindow", "AXWebArea", "AXGroup", "AXLayoutArea"] {
            XCTAssertTrue(Destination.accepts(role: role, subrole: nil), role)
        }
        XCTAssertTrue(Destination.accepts(role: "AXWindow", subrole: "AXStandardWindow" as CFString))
        XCTAssertTrue(Destination.accepts(role: "AXTextArea", subrole: "AXContentEditable" as CFString))
        for subrole in ["AXSecureTextField", "AXPasswordField"] {
            XCTAssertFalse(Destination.accepts(role: "AXTextField", subrole: subrole as CFString))
            XCTAssertFalse(Destination.accepts(role: "AXGroup", subrole: subrole as CFString))
        }
        XCTAssertFalse(Destination.accepts(role: "AXTextField", subrole: nil, enabled: kCFBooleanFalse))
        for role in ["AXButton", "AXOutline", "AXTable", "AXPopover"] {
            XCTAssertFalse(Destination.accepts(role: role, subrole: nil), role)
        }
    }

    @MainActor
    func testLeaseKnowsWhetherAnAppTookTheText() async throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.setString("before", forType: .string)
        let ignored = try XCTUnwrap(ClipboardLease(board))
        XCTAssertTrue(ignored.stage("nobody pastes this"))
        XCTAssertFalse(ignored.wasRead)
        ignored.restore()
        XCTAssertFalse(ignored.wasRead)
        XCTAssertEqual(board.string(forType: .string), "before")

        let taken = try XCTUnwrap(ClipboardLease(board))
        XCTAssertTrue(taken.stage("Thursday"))
        XCTAssertEqual(board.string(forType: .string), "Thursday")
        XCTAssertTrue(taken.wasRead)
        taken.restore()
        XCTAssertEqual(board.string(forType: .string), "before")
    }

    @MainActor
    private func stagedLease(_ text: String = "Thursday") throws -> (NSPasteboard, ClipboardLease) {
        let board = NSPasteboard.withUniqueName()
        addTeardownBlock { board.releaseGlobally() }
        board.setString("before", forType: .string)
        let lease = try XCTUnwrap(ClipboardLease(board))
        XCTAssertTrue(lease.stage(text))
        return (board, lease)
    }

    @MainActor
    func testPasteNobodyTakesIsKeptAndNeverQueriesTheWaitingApp() async throws {
        let (board, lease) = try stagedLease()
        let result = await LocalPaste.settle(lease) {
            XCTFail("Querying an app that is waiting for the text stalls both")
            return false
        }
        guard case .blocked = result else { return XCTFail("\(result)") }
        XCTAssertTrue(lease.isCurrent)
        lease.restore()
        XCTAssertEqual(board.string(forType: .string), "before")
    }

    @MainActor
    func testSlowAppStillGetsTheTextBeforeTheClipboardIsRestored() async throws {
        for (delay, confirmed) in [(60, true), (430, false), (900, false), (900, true)] {
            let (board, lease) = try stagedLease()
            let reader = Task { @MainActor in
                try await Task.sleep(for: .milliseconds(delay))
                let first = board.string(forType: .string)
                try await Task.sleep(for: .milliseconds(60))
                return [first, board.string(forType: .string)]
            }
            let result = await LocalPaste.settle(lease) { confirmed }
            lease.restore()
            let texts = try await reader.value
            switch result {
            case .inserted: XCTAssertTrue(confirmed)
            case .posted: XCTAssertFalse(confirmed)
            default: XCTFail("\(result)")
            }
            // A confirmed early paste may restore at once. A late one leaves room for a second read.
            XCTAssertEqual(texts.first, "Thursday")
            if delay > 400 { XCTAssertEqual(texts.last, "Thursday") }
        }
    }

    @MainActor
    func testInterruptionKeepsTextThatNobodyRead() async throws {
        for read in [false, true] {
            let (board, lease) = try stagedLease()
            if read { XCTAssertEqual(board.string(forType: .string), "Thursday") }
            let paste = Task { @MainActor in await LocalPaste.settle(lease) { false } }
            try await Task.sleep(for: .milliseconds(100))
            paste.cancel()
            switch await paste.value {
            case .posted: XCTAssertTrue(read)
            case .unverified: XCTAssertFalse(read)
            default: XCTFail()
            }
        }
    }

    @MainActor
    func testWindowStandsInForAFieldThatWasNeverReported() {
        let window = AXUIElementCreateApplication(getpid()), field = AXUIElementCreateApplication(1)
        let other = AXUIElementCreateSystemWide()
        XCTAssertTrue(Destination.matches(window: window, field: window, exact: false, now: (window, field)))
        XCTAssertFalse(Destination.matches(window: window, field: window, exact: false, now: (other, field)))
        XCTAssertTrue(Destination.matches(window: window, field: field, exact: true, now: (window, field)))
        XCTAssertFalse(Destination.matches(window: window, field: field, exact: true, now: (window, other)))
    }

    @MainActor
    func testQueuedDictationsFollowEachPasteIntoTheSameField() throws {
        let window = AXUIElementCreateApplication(getpid()), field = AXUIElementCreateApplication(1)
        func take(exact: Bool = true, caret: Int?) -> Destination {
            let range = caret.map { NSRange(location: $0, length: 0) }
            return Destination(pid: 1, window: window, field: exact ? field : window, exact: exact, route: .paste, grid: false,
                               selection: range, point: range.flatMap { InsertionPoint(range: $0, documentLength: 40) })
        }
        let confirmed = take(caret: 3), next = take(caret: 3), moved = take(caret: 7)
        confirmed.insertedRange = NSRange(location: 9, length: 0)
        confirmed.inserted = InsertionPoint(range: NSRange(location: 9, length: 0), documentLength: 46)
        next.rebase(after: confirmed)
        moved.rebase(after: confirmed)
        XCTAssertEqual(next.selection?.location, 9)
        XCTAssertEqual(next.point, confirmed.inserted)
        XCTAssertEqual(moved.selection?.location, 7)

        // The first paste went to a window, or to a field whose caret never confirmed it.
        for first in [take(exact: false, caret: nil), take(caret: 3)] {
            let second = take(caret: 3), third = take(caret: 12)
            second.rebase(after: first)
            XCTAssertNil(second.selection)
            XCTAssertNil(second.point)
            third.rebase(after: second)
            XCTAssertNil(third.selection)
        }
        let elsewhere = take(caret: 7)
        elsewhere.rebase(after: take(caret: 3))
        XCTAssertEqual(elsewhere.selection?.location, 7)
    }

    func testRecognizesWebContentByItsDOMAttributes() {
        XCTAssertTrue(Destination.isWeb(attributes: ["AXRole", "AXSelectedText", "AXDOMIdentifier", "AXDOMClassList"]))
        XCTAssertFalse(Destination.isWeb(attributes: ["AXRole", "AXSelectedText", "AXNumberOfCharacters"]))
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
