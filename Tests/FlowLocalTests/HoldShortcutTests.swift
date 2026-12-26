import XCTest
import Carbon.HIToolbox
import CoreGraphics
@testable import FlowLocal

final class HoldShortcutTests: XCTestCase {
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
    func testFnAllowsGlobeTapDeduplicatesSignalsAndStopsOnLoss() async throws {
        let key = FunctionKey()
        var events: [String] = []
        key.onChange = { events.append($0 ? "down" : "up") }
        key.onLoss = { events.append("lost") }
        key.receive(true)
        key.receive(false)
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(events, [])
        key.receive(true)
        key.receive(true)
        try await Task.sleep(for: .milliseconds(150))
        key.receive(true)
        XCTAssertEqual(events, ["down"])
        key.receive(false)
        key.receive(false)
        key.receive(true)
        try await Task.sleep(for: .milliseconds(150))
        key.interrupt()
        key.receive(false)
        key.receive(true)
        key.close()
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(events, ["down", "up", "down", "lost"])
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
