import XCTest
@testable import FlowLocal

final class HoldCoordinatorTests: XCTestCase {
    @MainActor
    func testReversedCompletionPreservesPressOrderAndCurrentPreview() async throws {
        let rig = HoldFixture()
        let first = try await rig.begin()
        first.emit("one")
        try await rig.release(first)
        let second = try await rig.begin()
        second.emit("two?", settled: "two")
        second.level(0.4)
        let preview = rig.events
        first.emit("one revised")
        first.level(0.8)
        XCTAssertEqual(rig.events, preview)
        XCTAssertEqual(Array(preview.suffix(2)), [.transcript("two?", settled: "two"), .level(0.4)])

        try await rig.release(second)
        try await second.finish("two")
        XCTAssertTrue(rig.field.attempts.isEmpty)
        XCTAssertTrue(rig.holds.busy)
        second.emit("obsolete")
        second.fail("too late")
        try await first.finish("one")
        XCTAssertEqual(rig.field.attempts, ["one", "two"])
        XCTAssertEqual(rig.field.rebases, 1)
        XCTAssertTrue(rig.holds.uninserted.isEmpty)
        XCTAssertFalse(rig.holds.busy)
        XCTAssertEqual(rig.events.last, .idle)
    }

    @MainActor
    func testRepeatAndStrayReleasesDoNotDuplicateOrRewriteText() async throws {
        let rig = HoldFixture()
        rig.holds.release()
        rig.holds.interrupt()
        XCTAssertTrue(rig.events.isEmpty)
        let speech = try await rig.begin()
        let repeated = ControlledSpeech()
        rig.holds.press(speech: repeated, target: FakeTarget(rig.field))
        speech.emit("um, I")
        XCTAssertTrue(rig.field.attempts.isEmpty)
        try await rig.release(speech)
        rig.holds.release()
        let literal = "um, I I said Tuesday—no, Thursday\nkeep  both"
        try await speech.finish("  " + literal + "\n")
        let completed = rig.events
        speech.emit("late correction")
        speech.level(1)
        speech.fail("late failure")
        rig.holds.release()
        XCTAssertEqual(rig.events, completed)
        XCTAssertEqual(rig.field.attempts, [literal])
        XCTAssertEqual(speech.stopCount, 1)
        XCTAssertEqual(repeated.startCount, 0)
        XCTAssertTrue(rig.holds.uninserted.isEmpty)
    }

    @MainActor
    func testSilenceIsIdleAndMissingFinalPreservesPreviewForCopy() async throws {
        let rig = HoldFixture()
        let silent = try await rig.begin()
        try await rig.release(silent)
        try await silent.finish(" \n ")
        XCTAssertEqual(rig.events.last, .idle)
        XCTAssertTrue(rig.holds.uninserted.isEmpty)
        let truncated = try await rig.begin()
        truncated.emit("unfinished thought")
        try await rig.release(truncated)
        try await truncated.finish("")
        XCTAssertTrue(rig.field.attempts.isEmpty)
        XCTAssertEqual(rig.holds.uninserted.map(\.text), ["unfinished thought"])
        XCTAssertEqual(rig.holds.uninserted.map(\.uncertain), [false])
        XCTAssertFalse(rig.holds.busy)
    }

    @MainActor
    func testReleaseBeforeAndDuringPreparationCannotResurrectRecording() async throws {
        let rig = HoldFixture()
        let immediate = ControlledSpeech()
        rig.holds.press(speech: immediate, target: FakeTarget(rig.field))
        rig.holds.release()
        XCTAssertFalse(rig.holds.busy)
        XCTAssertEqual(immediate.cancelCount, 1)

        let preparing = ControlledSpeech()
        preparing.delayStart = true
        rig.holds.press(speech: preparing, target: FakeTarget(rig.field))
        try await waitFor { preparing.waitingToStart }
        rig.holds.release()
        preparing.emit("stale")
        try await preparing.completeStart()
        XCTAssertEqual(immediate.startCount, 0)
        XCTAssertEqual(preparing.cancelCount, 1)
        XCTAssertEqual(preparing.stopCount, 0)
        XCTAssertEqual(rig.events, [.preparing, .idle, .preparing, .idle])
        XCTAssertTrue(rig.field.attempts.isEmpty)
        XCTAssertTrue(rig.holds.uninserted.isEmpty)
        XCTAssertFalse(rig.holds.isHolding)
    }

    @MainActor
    func testFreshTargetAfterManualCorrectionAndRecoveryAfterMovedCursor() async throws {
        let rig = HoldFixture()
        let first = try await rig.begin()
        try await rig.release(first)
        try await first.finish("Meet on Tuesday")
        rig.field.text = "Meet on Thursday "
        let second = try await rig.begin()
        try await rig.release(second)
        try await second.finish("at three")
        XCTAssertEqual(rig.field.text, "Meet on Thursday at three")

        let moved = try await rig.begin()
        rig.field.text += "!"
        try await rig.release(moved)
        try await moved.finish("another phrase")
        XCTAssertEqual(rig.field.text, "Meet on Thursday at three!")
        let failed = try XCTUnwrap(rig.holds.uninserted.first)
        XCTAssertEqual(failed.text, "another phrase")
        XCTAssertFalse(failed.uncertain)
        guard case .notice = rig.events.last else { return XCTFail("Expected recovery notice") }

        let unsupported = ControlledSpeech()
        rig.holds.press(speech: unsupported, target: nil)
        try await waitFor { rig.events.last == .listening }
        try await rig.release(unsupported)
        try await unsupported.finish("copy only")
        rig.holds.forget(failed.id)
        XCTAssertEqual(rig.holds.uninserted.map(\.text), ["copy only"])
        XCTAssertEqual(rig.holds.uninserted.map(\.uncertain), [false])
        XCTAssertEqual(rig.field.attempts, ["Meet on Tuesday", "at three", "another phrase"])
    }

    @MainActor
    func testUnconfirmedWriteIsNeverRetried() async throws {
        let rig = HoldFixture()
        rig.field.confirmsWrite = false
        let speech = try await rig.begin()
        try await rig.release(speech)
        try await speech.finish("once")
        rig.holds.release()
        XCTAssertEqual(rig.field.attempts, ["once"])
        XCTAssertEqual(rig.holds.uninserted.map(\.uncertain), [true])
    }

    @MainActor
    func testLockCancelsFinishingQueuedAndRecordingHoldsTogether() async throws {
        let rig = HoldFixture()
        let first = try await rig.begin()
        first.emit("pending")
        try await rig.release(first)
        let second = try await rig.begin()
        try await rig.release(second)
        try await second.finish("already finished")
        let third = try await rig.begin()
        third.emit("still talking")
        rig.holds.interrupt()
        let events = rig.events
        rig.holds.interrupt()
        rig.holds.release()
        third.emit("after lock")
        first.fail("late failure")
        try await first.finish("after lock")
        XCTAssertEqual(rig.events, events)
        XCTAssertFalse(rig.holds.busy)
        XCTAssertFalse(rig.holds.isHolding)
        XCTAssertEqual([first, second, third].map(\.cancelCount), [1, 1, 1])
        XCTAssertTrue(rig.field.attempts.isEmpty)
        XCTAssertEqual(rig.holds.uninserted.map(\.text), ["pending", "already finished", "still talking"])
        XCTAssertFalse(rig.holds.uninserted.contains(where: \.uncertain))
    }

    @MainActor
    func testLockBetweenKeyUpAndStopTaskAndRecognitionFailure() async throws {
        let rig = HoldFixture()
        let locked = try await rig.begin()
        locked.emit("pending release")
        rig.holds.release()
        rig.holds.interrupt()

        let disconnected = try await rig.begin()
        disconnected.emit("before disconnection")
        disconnected.fail("Microphone disconnected")
        disconnected.emit("after disconnection")
        rig.holds.release()
        XCTAssertEqual(locked.stopCount, 0)
        XCTAssertEqual(disconnected.cancelCount, 1)
        XCTAssertEqual(rig.holds.uninserted.map(\.text), ["pending release", "before disconnection"])
        XCTAssertTrue(rig.field.attempts.isEmpty)
        XCTAssertFalse(rig.holds.busy)
    }
}

@MainActor
private final class HoldFixture {
    let holds = HoldCoordinator<FakeTarget>()
    let field = FakeField()
    var events: [HoldEvent] = []

    init() {
        holds.onEvent = { [weak self] in self?.events.append($0) }
    }

    func begin() async throws -> ControlledSpeech {
        let speech = ControlledSpeech()
        holds.press(speech: speech, target: FakeTarget(field))
        try await waitFor { self.events.last == .listening }
        return speech
    }

    func release(_ speech: ControlledSpeech) async throws {
        holds.release()
        try await waitFor { speech.waitingToFinish }
    }
}

/// The test owns both completion gates, including callbacks after cancellation.
@MainActor
private final class ControlledSpeech: SpeechSession {
    var settledText = ""
    var delayStart = false
    private(set) var startCount = 0
    private(set) var stopCount = 0
    private(set) var cancelCount = 0
    private var startup: CheckedContinuation<Void, Never>?
    private var finalization: CheckedContinuation<String, Never>?
    private var started = false
    private var finished = false
    private var send: (String) -> Void = { _ in }
    private(set) var level: (Float) -> Void = { _ in }
    private(set) var fail: (String) -> Void = { _ in }
    var waitingToStart: Bool { startup != nil }
    var waitingToFinish: Bool { finalization != nil }

    func start(onText: @escaping (String) -> Void, onLevel: @escaping (Float) -> Void,
               onFailure: @escaping (String) -> Void) async throws {
        startCount += 1
        send = onText
        level = onLevel
        fail = onFailure
        if delayStart { await withCheckedContinuation { startup = $0 } }
        started = true
    }

    func emit(_ text: String, settled: String = "") {
        settledText = settled
        send(text)
    }

    func stop() async throws -> String {
        stopCount += 1
        defer { finished = true }
        return await withCheckedContinuation { finalization = $0 }
    }

    func cancel() { cancelCount += 1 }

    func completeStart() async throws {
        let gate = try XCTUnwrap(startup)
        startup = nil
        gate.resume()
        try await waitFor { self.started }
    }

    func finish(_ text: String) async throws {
        let gate = try XCTUnwrap(finalization)
        finalization = nil
        gate.resume(returning: text)
        try await waitFor { self.finished }
    }
}

@MainActor
private final class FakeField {
    var confirmsWrite = true
    var text = ""
    var attempts: [String] = []
    var rebases = 0
}

@MainActor
private final class FakeTarget: InsertionTarget {
    private let field: FakeField
    private var caret: Int
    private var insertedEnd: Int?

    init(_ field: FakeField) {
        self.field = field
        caret = field.text.utf16.count
    }

    func insert(_ text: String) -> InsertionResult {
        field.attempts.append(text)
        guard field.text.utf16.count == caret else { return .refused }
        field.text += text
        insertedEnd = field.text.utf16.count
        return field.confirmsWrite ? .inserted : .unverified
    }

    func rebase(after previous: FakeTarget) {
        guard field === previous.field, caret == previous.caret, let end = previous.insertedEnd else { return }
        field.rebases += 1
        caret = end
    }
}

/// Yield only until the requested transition. A timeout is a test failure, never a scheduling assumption.
@MainActor
private func waitFor(_ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async throws {
    let deadline = ContinuousClock.now + .seconds(3)
    while !condition() {
        guard ContinuousClock.now < deadline else {
            XCTFail("Timed out waiting for hold transition", file: file, line: line)
            throw CancellationError()
        }
        await Task.yield()
    }
}
