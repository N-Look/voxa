import XCTest
@testable import FlowLocal

final class DictationGestureTests: XCTestCase {
    @MainActor
    func testQuickTapOnlyShowsPendingIndicatorAndASecondTapLatchesOnce() async throws {
        let probe = GestureProbe()
        let gesture = probe.gesture
        gesture.release()
        gesture.press()
        gesture.press()
        XCTAssertTrue(gesture.isPending)
        XCTAssertFalse(gesture.isRecording)
        gesture.release()
        gesture.release()
        XCTAssertEqual(probe.events, [.pending, .idle])
        gesture.press()
        gesture.press()
        XCTAssertTrue(gesture.isHandsFree)
        gesture.release()
        try await Task.sleep(for: .milliseconds(180))
        XCTAssertTrue(gesture.isRecording)
        XCTAssertEqual(probe.events, [.pending, .idle, .handsFree])

        // A tap to stop takes effect on down. Its repeat and release are inert.
        gesture.press()
        gesture.press()
        XCTAssertFalse(gesture.isRecording)
        gesture.release()
        XCTAssertEqual(probe.events, [.pending, .idle, .handsFree, .finish])
        gesture.press()
        XCTAssertTrue(gesture.isPending)
        gesture.reset()
    }

    @MainActor
    func testSeparateHoldsCanFollowEachOtherImmediately() async throws {
        let probe = GestureProbe(holdDelay: .milliseconds(15))
        let gesture = probe.gesture
        for _ in 0..<2 {
            gesture.press()
            let timeout = ContinuousClock.now + .seconds(2)
            while !gesture.isRecording && .now < timeout { try await Task.sleep(for: .milliseconds(5)) }
            XCTAssertTrue(gesture.isRecording)
            gesture.toggle()
            XCTAssertFalse(gesture.isHandsFree)
            gesture.press()
            gesture.release()
            gesture.release()
        }
        XCTAssertEqual(probe.events, [.pending, .idle, .hold, .finish, .pending, .idle, .hold, .finish])
    }

    @MainActor
    func testTimeWindowUsesKeyUpAndStalledTimerNeverStartsAfterRelease() async {
        var time = ContinuousClock.now
        let probe = GestureProbe(now: { time })
        let gesture = probe.gesture
        gesture.press()
        time += .milliseconds(130)
        gesture.release()
        time += .milliseconds(340)
        gesture.press()
        XCTAssertTrue(gesture.isHandsFree)
        gesture.release()
        gesture.finish()
        gesture.press()
        gesture.release()
        time += .milliseconds(351)
        gesture.press()
        XCTAssertTrue(gesture.isPending)
        time += .milliseconds(180)
        gesture.release()
        gesture.press()
        XCTAssertTrue(gesture.isPending)
        gesture.reset()
        XCTAssertEqual(probe.events.filter { $0 == .handsFree }.count, 1)
    }

    @MainActor
    func testPendingTapCancelledByEscapeLossOrRebindNeverRearms() async throws {
        let probe = GestureProbe()
        let gesture = probe.gesture
        for stop in [gesture.cancel, gesture.interrupt, gesture.reset] {
            gesture.press()
            XCTAssertTrue(gesture.isPending)
            stop()
            gesture.release()
            XCTAssertFalse(gesture.isPending)
            gesture.press()
            XCTAssertTrue(gesture.isPending)
            gesture.release()
            stop()
        }
        try await Task.sleep(for: .milliseconds(180))
        XCTAssertEqual(probe.events, Array(repeating: [GestureEvent.pending, .idle], count: 6).flatMap { $0 })
    }

    @MainActor
    func testClickToFinishEscapeAndInterruptionAreMutuallyExclusive() async {
        let probe = GestureProbe()
        let gesture = probe.gesture
        gesture.press()
        gesture.release()
        gesture.press()
        gesture.finish()
        gesture.press()
        gesture.cancel()
        gesture.release()
        gesture.toggle()
        gesture.cancel()
        gesture.finish()
        gesture.toggle()
        gesture.interrupt()
        gesture.release()
        gesture.interrupt()
        XCTAssertEqual(probe.events, [.pending, .idle, .handsFree, .finish, .handsFree, .cancel,
                                      .handsFree, .interrupt])
    }

    @MainActor
    func testDedicatedShortcutSharesLatch() async {
        let probe = GestureProbe()
        let gesture = probe.gesture
        gesture.press()
        gesture.toggle()
        gesture.release()
        gesture.toggle()
        gesture.toggle()
        gesture.press()
        gesture.release()
        XCTAssertEqual(probe.events, [.pending, .idle, .handsFree, .finish, .handsFree, .finish])
    }

    @MainActor
    func testFailedStartAndAsynchronousFailureNeverPasteOrLatch() async {
        let probe = GestureProbe()
        let gesture = probe.gesture
        probe.accept = false
        gesture.press()
        gesture.release()
        gesture.press()
        XCTAssertFalse(gesture.isRecording)
        gesture.release()
        gesture.finish()
        probe.accept = true
        gesture.toggle()
        gesture.reset()
        gesture.release()
        gesture.press()
        XCTAssertTrue(gesture.isPending)
        gesture.reset()
        XCTAssertEqual(probe.events, [.pending, .idle, .handsFree, .handsFree, .pending, .idle])
    }
}

private enum GestureEvent: Equatable {
    case pending, idle, hold, handsFree, finish, cancel, interrupt
}

@MainActor
private final class GestureProbe {
    let gesture: DictationGesture
    var events: [GestureEvent] = []
    var accept = true

    init(holdDelay: Duration = .milliseconds(145), now: @escaping () -> ContinuousClock.Instant = { .now }) {
        gesture = DictationGesture(holdDelay: holdDelay, now: now)
        gesture.onPending = { [unowned self] in events.append($0 ? .pending : .idle) }
        gesture.onStart = { [unowned self] in
            events.append($0 ? .handsFree : .hold)
            return accept
        }
        gesture.onFinish = { [unowned self] in events.append(.finish) }
        gesture.onCancel = { [unowned self] in events.append(.cancel) }
        gesture.onInterrupt = { [unowned self] in events.append(.interrupt) }
    }
}
