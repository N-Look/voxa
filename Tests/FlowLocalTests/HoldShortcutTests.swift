import XCTest
@testable import FlowLocal

final class HoldShortcutTests: XCTestCase {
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
