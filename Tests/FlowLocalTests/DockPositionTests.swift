import AppKit
import XCTest
@testable import FlowLocal

final class DockPositionTests: XCTestCase {
    func testAutoHideFollowsTheListThroughRevealMagnificationAndRetraction() {
        let display = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let visible = CGRect(x: 0, y: 0, width: 1512, height: 949)
        // Values observed during a real reveal. The magnified Dock rose
        // 65 points even though its list reported a height of just 55.
        let positions: [CGFloat] = [982, 981, 975, 959, 944, 929, 918, 917, 921, 931, 950, 965, 976, 982]
        let bases = positions.map { y in
            let frame = CGRect(x: 151, y: y, width: 1210, height: 55)
            let dock = DockPosition.appKitFrame(frame, primaryTop: display.maxY)
            let base = DockPosition.baseline(display: display, visible: visible, dock: dock)
            XCTAssertGreaterThan(base, dock.maxY)
            return base
        }
        XCTAssertEqual(bases.first, 2)
        XCTAssertEqual(bases.max(), 73)
        XCTAssertEqual(bases.last, 2)
        XCTAssertEqual(Array(bases.prefix(8)), bases.prefix(8).sorted())
        XCTAssertEqual(Array(bases.suffix(7)), bases.suffix(7).sorted(by: >))
    }

    func testFixedSideAndOffsetDisplays() {
        let primary = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let offset = CGRect(x: -1440, y: -220, width: 1440, height: 900)
        let dock = DockPosition.appKitFrame(CGRect(x: -1250, y: 1142, width: 1060, height: 60),
                                           primaryTop: primary.maxY)
        XCTAssertEqual(DockPosition.baseline(display: primary, visible: primary, dock: dock), 2)
        XCTAssertEqual(DockPosition.baseline(display: offset, visible: offset, dock: dock), -152)
        let side = CGRect(x: 0, y: 0, width: 64, height: 900)
        XCTAssertEqual(DockPosition.baseline(display: primary, visible: primary, dock: side), 2)
        let reserved = CGRect(x: 0, y: 72, width: 1512, height: 877)
        XCTAssertEqual(DockPosition.baseline(display: primary, visible: reserved, dock: nil), 80)
        let above = CGRect(x: 0, y: primary.maxY, width: 1512, height: 982)
        XCTAssertEqual(DockPosition.baseline(display: above, visible: above, dock: dock), 984)
    }

    @MainActor
    func testIdleTranscriptAndCheckmarkMoveAsOneWithoutTakingFocus() async throws {
        _ = NSApplication.shared
        guard let screen = NSScreen.main else { throw XCTSkip("No display attached.") }
        var windows: [NSPanel] = []
        let preview = PreviewPanel { windows.append($0) }
        preview.isReady = true
        preview.idle()
        let idle = try XCTUnwrap(windows.last)
        let resting = idle.frame
        let source = try XCTUnwrap(NSScreen.screens.first { $0.frame.contains(
            CGPoint(x: resting.midX, y: resting.midY)
        ) })
        func dock(for screen: NSScreen) -> CGRect {
            let height = max(80, screen.visibleFrame.minY - screen.frame.minY + 30)
            return CGRect(x: screen.frame.minX, y: screen.frame.minY, width: screen.frame.width, height: height)
        }
        preview.dockMoved(to: dock(for: source))
        XCTAssertGreaterThan(idle.frame.minY, dock(for: source).maxY)
        preview.dockMoved(to: nil)
        XCTAssertEqual(idle.frame, resting)

        preview.show(on: screen)
        let panel = try XCTUnwrap(windows.last)
        preview.listening(handsFree: true)
        preview.update(text: "The words stay above the Dock.", settled: "")
        let action = try XCTUnwrap(windows.last)
        XCTAssertFalse(action === panel)
        let originalPanel = panel.frame
        let originalTick = action.frame
        let raisedDock = dock(for: screen)
        preview.dockMoved(to: raisedDock)
        XCTAssertGreaterThan(panel.frame.minY, raisedDock.maxY)
        XCTAssertTrue(panel.frame.contains(action.frame))
        XCTAssertEqual(panel.frame.minY - originalPanel.minY, action.frame.minY - originalTick.minY)
        XCTAssertLessThan(panel.level.rawValue, Int(CGWindowLevelForKey(.dockWindow)))
        XCTAssertEqual(panel.level, action.level)
        XCTAssertFalse(panel.canBecomeKey || action.canBecomeKey)
        preview.dockMoved(to: nil)
        XCTAssertEqual(panel.frame, originalPanel)
        XCTAssertEqual(action.frame, originalTick)
        preview.hide()
        let count = windows.count
        preview.dockMoved(to: raisedDock)
        XCTAssertEqual(windows.count, count)
    }
}
