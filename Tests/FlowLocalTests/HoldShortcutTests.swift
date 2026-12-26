import XCTest
import Carbon.HIToolbox
import CoreGraphics
@testable import FlowLocal

final class HoldShortcutTests: XCTestCase {
    @MainActor
    func testQueuedFnSignalsLeaveTheTapInOrderAndResetDropsStaleInput() async {
        let fn = FunctionKey()
        var edges: [Bool] = []
        fn.onChange = { edges.append($0) }
        fn.enqueue(true)
        fn.reset()
        for value in [true, true, false, false, true, false] { fn.enqueue(value) }
        XCTAssertEqual(edges, [])
        await withCheckedContinuation { resume in DispatchQueue.main.async { resume.resume() } }
        XCTAssertEqual(edges, [true, false, true, false])
        fn.enqueue(true)
        fn.close()
        await withCheckedContinuation { resume in DispatchQueue.main.async { resume.resume() } }
        XCTAssertEqual(edges.count, 4)
    }

    @MainActor
    func testOnlyDedicatedFnFlagsTriggerTheShortcut() async {
        XCTAssertEqual(Shortcut(rawValue: "fn"), .fn)
        XCTAssertEqual(Shortcut.fn.key, kVK_Function)
        XCTAssertEqual(FunctionKey.fnState(type: .flagsChanged, code: 63, flags: [.maskSecondaryFn]), true)
        XCTAssertEqual(FunctionKey.fnState(type: .flagsChanged, code: 63, flags: [.maskShift]), false)
        XCTAssertNil(FunctionKey.fnState(type: .flagsChanged, code: Int64(kVK_Shift), flags: [.maskSecondaryFn]))
        XCTAssertNil(FunctionKey.fnState(type: .keyDown, code: Int64(kVK_LeftArrow), flags: [.maskSecondaryFn]))
        XCTAssertNil(FunctionKey.fnState(type: .keyDown, code: 63, flags: [.maskSecondaryFn]))
    }

    @MainActor
    func testFnForwardsShortTapsDeduplicatesSignalsAndStopsOnLoss() async {
        let key = FunctionKey()
        var events: [String] = []
        key.onChange = { events.append($0 ? "down" : "up") }
        key.onLoss = { events.append("lost") }
        key.receive(true)
        key.receive(false)
        XCTAssertEqual(events, ["down", "up"])
        events.removeAll()
        key.receive(true)
        key.receive(true)
        key.receive(true)
        XCTAssertEqual(events, ["down"])
        key.receive(false)
        key.receive(false)
        key.receive(true)
        key.interrupt()
        key.receive(false)
        key.receive(true)
        key.close()
        XCTAssertEqual(events, ["down", "up", "down", "lost", "down"])
    }

    @MainActor
    func testLongHoldStaysActiveUntilOneCarbonRelease() async throws {
        let shortcut = HoldShortcut()
        defer { shortcut.close() }
        var events: [String] = []
        shortcut.onPress = { events.append("press") }
        shortcut.onRelease = { events.append("release") }

        // Inject only the in-process Carbon handler inputs. No physical key is down.
        shortcut.handle(down: false)
        shortcut.handle(down: true)
        XCTAssertEqual(events, ["press"])

        // Allow more than the former two 180 ms polling intervals to elapse.
        // A repeat would become a second press if the hold had been silently reset.
        try await Task.sleep(for: .milliseconds(600))
        shortcut.handle(down: true)
        XCTAssertEqual(events, ["press"])

        shortcut.handle(down: false)
        shortcut.handle(down: false)
        XCTAssertEqual(events, ["press", "release"])
    }

    @MainActor
    func testCancellationIgnoresLateKeyUpAndAllowsNextHold() async {
        let shortcut = HoldShortcut()
        defer { shortcut.close() }
        var events: [String] = []
        shortcut.onPress = { events.append("press") }
        shortcut.onRelease = { events.append("release") }

        shortcut.handle(down: true)
        shortcut.reset()
        shortcut.handle(down: false)
        XCTAssertEqual(events, ["press"])

        shortcut.handle(down: true)
        shortcut.handle(down: false)
        XCTAssertEqual(events, ["press", "press", "release"])
    }
}
