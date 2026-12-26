import AppKit
import XCTest
@testable import FlowLocal

final class HoldCoordinatorTests: XCTestCase {
    @MainActor
    func testFnDoubleTapAndNonactivatingCheckmarkEachFinishExactlyOneTake() async throws {
        _ = NSApplication.shared
        let rig = HoldFixture()
        let fn = FunctionKey()
        let shortcut = HoldShortcut()
        let gesture = DictationGesture()
        var tick: NSButton?
        let preview = PreviewPanel { panel in
            if let button = panel.contentView as? NSButton { tick = button }
        }
        defer { shortcut.close(); preview.hide() }
        fn.onChange = { shortcut.handle(down: $0) }
        shortcut.onPress = { gesture.press() }
        shortcut.onRelease = { gesture.release() }
        preview.onFinish = { gesture.finish() }
        gesture.onFinish = { rig.holds.release() }
        var takes: [ControlledSpeech] = []
        let original = FakeField()
        var focused = original
        gesture.onStart = { handsFree in
            XCTAssertTrue(handsFree)
            let speech = ControlledSpeech()
            takes.append(speech)
            rig.holds.press(speech: speech, captureAtRelease: { .init(target: FakeTarget(focused)) })
            return rig.holds.isHolding
        }
        rig.holds.onEvent = { [weak rig, weak gesture, weak preview] event in
            rig?.events.append(event)
            switch event {
            case .preparing: preview?.show(on: nil)
            case .listening: preview?.listening(handsFree: gesture?.isHandsFree == true)
            case .finishing: preview?.finishing()
            case .idle: preview?.idle()
            default: break
            }
        }
        func tap() {
            // Duplicate HID and modifier events, including redundant releases.
            for down in [true, true, false, false] { fn.receive(down) }
        }
        for i in 0..<2 {
            focused = original
            tap()
            XCTAssertEqual(takes.count, i)
            tick = nil
            tap()
            try await waitFor { rig.events.last == .listening }
            XCTAssertTrue(gesture.isHandsFree)
            XCTAssertEqual(takes.count, i + 1)
            let take = try XCTUnwrap(takes.last)
            take.emit("In progress")
            let checkmark = try XCTUnwrap(tick)
            XCTAssertEqual(checkmark.accessibilityLabel(), "Finish and paste")
            XCTAssertEqual(rig.field.attempts.count, i)
            focused = rig.field
            if i == 0 { checkmark.performClick(nil) } else { tap() }
            checkmark.performClick(nil)
            try await waitFor { take.waitingToFinish }
            try await take.finish("Take \(i)")
            try await waitFor { !rig.holds.busy }
            XCTAssertEqual(take.stopCount, 1)
            XCTAssertEqual(rig.events.last, .idle)
        }
        XCTAssertEqual(rig.field.attempts, ["Take 0", "Take 1"])
        XCTAssertTrue(original.attempts.isEmpty)
        XCTAssertTrue(rig.holds.uninserted.isEmpty)
    }

    @MainActor
    func testHandsFreeCancelDuringEarlierPasteDiscardsJustTheLiveTake() async throws {
        _ = NSApplication.shared
        try XCTSkipIf(NSScreen.screens.isEmpty, "No display is attached.")
        let rig = HoldFixture()
        let gate = PasteGate()
        rig.field.beforeWrite = gate
        defer { gate.resume() }
        let first = try await rig.begin()
        try await rig.release(first)
        try await first.finish("Keep this")
        try await waitFor { gate.entered }

        var cancel: NSButton?
        let preview = PreviewPanel { panel in
            if let button = panel.contentView as? NSButton, button.accessibilityLabel() == "Cancel dictation" {
                cancel = button
            }
        }
        let gesture = DictationGesture()
        let current = ControlledSpeech()
        gesture.onStart = { _ in
            rig.holds.press(speech: current, formatter: DictationFormatter(DictationSettings()),
                            saveFinal: { _, _ in XCTFail("Saved a cancelled take") }, captureAtRelease: {
                XCTFail("Cancelled take looked up a destination")
                return .init(target: nil)
            })
            return true
        }
        gesture.onCancel = { preview.hide(); rig.holds.cancelCurrent() }
        gesture.onFinish = { XCTFail("Cancel requested a paste") }
        preview.onCancel = { [weak gesture] in gesture?.cancel() }
        gesture.toggle()
        try await waitFor { rig.events.last == .listening }
        preview.show(on: nil)
        preview.listening(handsFree: gesture.isHandsFree)
        current.emit("Discard this")
        let button = try XCTUnwrap(cancel)
        button.performClick(nil)
        button.performClick(nil)
        current.emit("Late words")
        XCTAssertFalse(gesture.isRecording || rig.holds.isHolding)
        XCTAssertEqual(current.cancelCount, 1)
        XCTAssertEqual(current.stopCount, 0)
        gate.resume()
        try await waitFor { !rig.holds.busy }
        XCTAssertEqual(rig.field.attempts, ["Keep this"])
        XCTAssertTrue(rig.holds.uninserted.isEmpty)
    }

    @MainActor
    func testHistoryReceivesOnlyCompletedTextOncePerHoldIncludingCopyOnly() async throws {
        let rig = HoldFixture()
        let history = try testHistory()
        let before = Date()
        rig.field.result = .posted
        for index in 0...6 {
            let speech = ControlledSpeech()
            rig.holds.press(speech: speech, target: index == 1 ? nil : FakeTarget(rig.field),
                            formatter: index == 2 ? nil : DictationFormatter(DictationSettings()),
                            saveFinal: index == 6 ? nil : history.recorder())
            try await waitFor { rig.events.last == .listening }
            speech.emit("Unfinished preview")
            switch index {
            case 3: rig.holds.cancelCurrent()
            case 4: rig.holds.interrupt()
            default:
                try await rig.release(speech)
                let responses = ["Um, please review Tuesday, actually no, Thursday.", "Copy only.",
                                 "Voxa test", "", "", "Remove this. Scratch that.", "Private."]
                try await speech.finish(responses[index])
            }
            try await waitFor { !rig.holds.busy }
        }
        await history.flush()
        XCTAssertEqual(history.entries.map(\.text), ["Copy only.", "Please review Thursday."])
        XCTAssertTrue(history.entries.allSatisfy { $0.time >= before && $0.time <= Date() })
    }

    @MainActor
    func testOnlyConfirmedOrdinaryDictationsOfferEditTracking() async throws {
        let rig = HoldFixture()
        var offers: [String] = []
        rig.holds.onConfirmed = { _, words in offers.append(words) }
        var settings = DictationSettings()
        settings.rules = [.init(kind: .snippet, spoken: "sign off", written: "Thank you, Jon")]
        for (i, result) in [InsertionResult.posted, .unverified, .refused, .inserted, .inserted,
                            .inserted, .inserted].enumerated() {
            rig.field.result = result
            if i == 6 { settings.cleanup = .verbatim }
            let speech = ControlledSpeech()
            rig.holds.press(speech: speech, target: FakeTarget(rig.field),
                            formatter: i == 3 ? nil : DictationFormatter(settings))
            try await waitFor { rig.events.last == .listening }
            try await rig.release(speech)
            try await speech.finish(i == 4 ? "Sign off." : "Take \(i)")
            try await waitFor { !rig.holds.busy }
        }
        XCTAssertEqual(offers, ["Take 5"])
    }

    @MainActor
    func testRawPreviewIsOnlyCleanedOnceOnRelease() async throws {
        let rig = HoldFixture()
        var originals: [String] = []
        var completed: [String] = []
        rig.holds.onProcessed = { originals.append($0); completed.append($1) }
        let speech = ControlledSpeech()
        rig.holds.press(speech: speech, target: FakeTarget(rig.field),
                        formatter: DictationFormatter(DictationSettings()))
        try await waitFor { rig.events.last == .listening }
        let raw = "Um, please review Tuesday, actually no, Thursday."
        speech.emit(raw)
        XCTAssertEqual(rig.events.last, .transcript(raw, settled: ""))
        XCTAssertTrue(originals.isEmpty)
        try await rig.release(speech)
        try await speech.finish(raw)
        try await waitFor { !rig.holds.busy }
        XCTAssertEqual(originals, [raw])
        XCTAssertEqual(completed, ["Please review Thursday."])
        XCTAssertEqual(rig.field.attempts, completed)
        let scratched = ControlledSpeech()
        rig.holds.press(speech: scratched, target: FakeTarget(rig.field),
                        formatter: DictationFormatter(DictationSettings()))
        try await waitFor { rig.events.last == .listening }
        try await rig.release(scratched)
        try await scratched.finish("Remove this. Scratch that.")
        try await waitFor { !rig.holds.busy }
        XCTAssertEqual(originals.count, 2)
        XCTAssertEqual(completed.last, "")
        XCTAssertEqual(rig.field.attempts.count, 1)
        XCTAssertTrue(rig.holds.uninserted.isEmpty)
    }

    @MainActor
    func testEscapeDiscardsOnlyCurrentHoldWithoutQueuingRecoveryText() async throws {
        let rig = HoldFixture()
        let first = try await rig.begin()
        try await rig.release(first)
        let second = try await rig.begin()
        second.emit("discard")
        rig.holds.cancelCurrent()
        rig.holds.release()
        second.emit("late result")
        XCTAssertEqual(second.cancelCount, 1)
        try await first.finish("keep this")
        try await waitFor { !rig.holds.busy }
        XCTAssertTrue(rig.holds.uninserted.isEmpty)
        XCTAssertEqual(rig.field.attempts, ["keep this"])
    }

    @MainActor
    func testCaptureRunsOnceAfterMicClosesAndCancelledStartupNeverReadsAnEditor() async throws {
        let rig = HoldFixture()
        let speech = ControlledSpeech()
        let cancelled = ControlledSpeech()
        rig.holds.press(speech: cancelled, captureAtRelease: {
            XCTFail("Cancelled startup read an editor")
            return .init(target: nil)
        })
        rig.holds.release()
        var queries = 0
        rig.holds.press(speech: speech, captureAtRelease: {
            queries += 1
            XCTAssertEqual(speech.startCount, 1)
            XCTAssertEqual(speech.endCaptureCount, 1)
            XCTAssertEqual(speech.stopCount, 0)
            return .init(target: FakeTarget(rig.field))
        })
        try await waitFor { rig.events.last == .listening }
        speech.emit("opening words")
        XCTAssertEqual(queries, 0)
        rig.holds.release()
        rig.holds.release()
        XCTAssertEqual(queries, 1)
        try await waitFor { speech.waitingToFinish }
        try await speech.finish("opening words plus more")
        try await waitFor { !rig.holds.busy }
        XCTAssertEqual(rig.field.text, "opening words plus more")
    }

    @MainActor
    func testFinishUsesLastEditorAndItsStyleEvenWhenStartingWithoutAField() async throws {
        let rig = HoldFixture()
        let second = FakeField()
        var current: FakeField?
        var rules = DictationSettings()
        rules.appStyles = [.init(id: "second", name: "Second", style: .lowercase)]
        var written: [String] = []
        for i in 0..<2 {
            let speech = ControlledSpeech()
            rig.holds.press(speech: speech, formatter: DictationFormatter(rules),
                            saveFinal: { text, _ in written.append(text) }, captureAtRelease: {
                .init(target: current.map(FakeTarget.init), applicationID: current === second ? "second" : "first")
            })
            try await waitFor { rig.events.last == .listening }
            current = rig.field
            speech.emit("partial")
            current = second
            if i == 1 {
                current = rig.field
                rig.field.text = "Back at the new caret. "
            }
            try await rig.release(speech)
            try await speech.finish("New Words.")
            try await waitFor { !rig.holds.busy }
        }
        XCTAssertEqual(second.text, "new words")
        XCTAssertEqual(rig.field.text, "Back at the new caret. New Words.")
        XCTAssertEqual(written, ["new words", "New Words."])
        XCTAssertTrue(rig.holds.uninserted.isEmpty)
    }

    @MainActor
    func testQueuedResultsNeverRecaptureAndBlockedFinishNeverUsesStartingField() async throws {
        let rig = HoldFixture()
        let other = FakeField()
        var current: FakeField? = rig.field
        var saved: [String] = []
        func begin() async throws -> ControlledSpeech {
            let speech = ControlledSpeech()
            rig.holds.press(speech: speech, formatter: DictationFormatter(DictationSettings()),
                            saveFinal: { text, _ in saved.append(text) }, captureAtRelease: {
                .init(target: current.map(FakeTarget.init), problem: current == nil ? "Secure input." : nil,
                      blocksHistory: current == nil)
            })
            try await waitFor { rig.events.last == .listening }
            return speech
        }
        let one = try await begin()
        current = other
        try await rig.release(one)
        let two = try await begin()
        current = rig.field
        try await rig.release(two)
        try await two.finish("Second")
        try await one.finish("First")
        try await waitFor { !rig.holds.busy }
        XCTAssertEqual(other.attempts, ["First"])
        XCTAssertEqual(rig.field.attempts, ["Second"])
        let secure = try await begin()
        current = nil
        try await rig.release(secure)
        current = rig.field
        try await secure.finish("No insertion")
        try await waitFor { !rig.holds.busy }
        XCTAssertEqual(rig.field.attempts, ["Second"])
        XCTAssertEqual(rig.holds.uninserted.map(\.text), ["No insertion"])
        XCTAssertEqual(saved, ["First", "Second"])
    }

    @MainActor
    func testCancellationOrInterruptWhileMovingNeverRequestsDestination() async throws {
        let rig = HoldFixture()
        for cancel in [rig.holds.cancelCurrent, rig.holds.interrupt] {
            let speech = ControlledSpeech()
            rig.holds.press(speech: speech, captureAtRelease: {
                XCTFail("A cancelled take queried the editor")
                return .init(target: nil)
            })
            try await waitFor { rig.events.last == .listening }
            cancel()
            rig.holds.release()
            XCTAssertEqual(speech.cancelCount, 1)
            XCTAssertFalse(rig.holds.busy)
        }
    }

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
        try await waitFor { !rig.holds.busy }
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
        try await waitFor { !rig.holds.busy }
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
        try await waitFor { !rig.holds.busy }
        rig.field.text = "Meet on Thursday "
        let second = try await rig.begin()
        try await rig.release(second)
        try await second.finish("at three")
        try await waitFor { !rig.holds.busy }
        XCTAssertEqual(rig.field.text, "Meet on Thursday at three")

        let moved = try await rig.begin()
        try await rig.release(moved)
        rig.field.text += "!"
        try await moved.finish("another phrase")
        try await waitFor { !rig.holds.busy }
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
        rig.field.result = .unverified
        let speech = try await rig.begin()
        try await rig.release(speech)
        try await speech.finish("once")
        try await waitFor { !rig.holds.busy }
        rig.holds.release()
        XCTAssertEqual(rig.field.attempts, ["once"])
        XCTAssertEqual(rig.holds.uninserted.map(\.uncertain), [true])
    }

    @MainActor
    func testNewHoldsRecordWhilePasteWaitsAndWriteOnlyAfterCleanup() async throws {
        let rig = HoldFixture()
        let before = PasteGate()
        let cleanup = PasteGate()
        rig.field.beforeWrite = before
        rig.field.afterWrite = cleanup
        let first = try await rig.begin()
        try await rig.release(first)
        try await first.finish("first")
        try await waitFor { before.entered }
        XCTAssertTrue(rig.holds.busy)
        XCTAssertFalse(rig.holds.isHolding)
        let second = try await rig.begin()
        second.emit("second")
        try await rig.release(second)
        try await second.finish("second")
        XCTAssertEqual(rig.field.attempts, ["first"])
        XCTAssertTrue(rig.field.text.isEmpty)

        before.resume()
        try await waitFor { cleanup.entered }
        XCTAssertEqual(rig.field.text, "first")
        XCTAssertEqual(rig.field.attempts, ["first"])
        let third = try await rig.begin()
        third.emit("third")
        cleanup.resume()
        try await waitFor { rig.field.text == "firstsecond" }
        XCTAssertEqual(rig.events.last, .transcript("third", settled: ""))
        try await rig.release(third)
        try await third.finish("third")
        try await waitFor { !rig.holds.busy }
        XCTAssertEqual(rig.field.attempts, ["first", "second", "third"])
        XCTAssertEqual(rig.field.text, "firstsecondthird")
        XCTAssertTrue(rig.holds.uninserted.isEmpty)
    }

    @MainActor
    func testInterruptionCancelsWaitingPasteAndSavesEachPendingTakeOnce() async throws {
        let rig = HoldFixture()
        let gate = PasteGate()
        rig.field.beforeWrite = gate
        let first = try await rig.begin()
        try await rig.release(first)
        try await first.finish("first")
        try await waitFor { gate.entered }
        let second = try await rig.begin()
        try await rig.release(second)
        try await second.finish("second")
        rig.holds.interrupt()
        rig.holds.interrupt()
        try await waitFor { !rig.holds.busy }
        XCTAssertTrue(gate.cancelled)
        XCTAssertTrue(rig.field.text.isEmpty)
        XCTAssertEqual(rig.field.attempts, ["first"])
        XCTAssertEqual(rig.holds.uninserted.map(\.text), ["first", "second"])
        XCTAssertFalse(rig.holds.uninserted.contains(where: \.uncertain))

        let fresh = try await rig.begin()
        try await rig.release(fresh)
        try await fresh.finish("after wake")
        try await waitFor { !rig.holds.busy }
        XCTAssertEqual(rig.field.text, "after wake")
        XCTAssertEqual(rig.field.attempts, ["first", "after wake"])
    }

    @MainActor
    func testInterruptedCleanupAfterPostedPasteDoesNotReportFailureOrSaveText() async throws {
        let rig = HoldFixture()
        let cleanup = PasteGate()
        rig.field.result = .posted
        rig.field.afterWrite = cleanup
        let speech = try await rig.begin()
        try await rig.release(speech)
        try await speech.finish("posted once")
        try await waitFor { cleanup.entered }
        rig.holds.interrupt()
        try await waitFor { !rig.holds.busy }
        XCTAssertTrue(cleanup.cancelled)
        XCTAssertEqual(rig.field.text, "posted once")
        XCTAssertEqual(rig.field.attempts, ["posted once"])
        XCTAssertTrue(rig.holds.uninserted.isEmpty)
        XCTAssertEqual(rig.events.last, .idle)
    }

    @MainActor
    func testUnavailableAndBlockedTargetsGiveSpecificCopyNotices() async throws {
        let rig = HoldFixture()
        let unsupported = ControlledSpeech()
        rig.holds.press(speech: unsupported, target: nil, unavailableReason: "No text field.")
        try await waitFor { rig.events.last == .listening }
        try await rig.release(unsupported)
        try await unsupported.finish("copy this")
        try await waitFor { !rig.holds.busy }
        XCTAssertEqual(rig.events.last, .notice("No text field. Copy from the menu bar."))

        rig.field.result = .blocked("Clipboard changed.")
        let blocked = try await rig.begin()
        try await rig.release(blocked)
        try await blocked.finish("copy that")
        try await waitFor { !rig.holds.busy }
        XCTAssertEqual(rig.events.last, .notice("Clipboard changed. Copy from the menu bar."))
        XCTAssertEqual(rig.holds.uninserted.map(\.text), ["copy this", "copy that"])
        XCTAssertFalse(rig.holds.uninserted.contains(where: \.uncertain))
        XCTAssertTrue(rig.field.text.isEmpty)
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
    private(set) var endCaptureCount = 0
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

    func endCapture() { endCaptureCount += 1 }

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
private final class PasteGate {
    private let gate = AsyncStream<Void>.makeStream()
    private(set) var entered = false
    private(set) var cancelled = false

    func wait() async {
        entered = true
        // Cancellation wakes an AsyncStream iterator even when no value is sent.
        for await _ in gate.stream {}
        cancelled = Task.isCancelled
    }

    func resume() { gate.continuation.finish() }
}

@MainActor
private final class FakeField {
    var result: InsertionResult = .inserted
    var beforeWrite: PasteGate?
    var afterWrite: PasteGate?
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

    func insert(_ text: String) async -> InsertionResult {
        field.attempts.append(text)
        if let gate = field.beforeWrite {
            field.beforeWrite = nil
            await gate.wait()
        }
        guard !Task.isCancelled, field.text.utf16.count == caret else { return .refused }
        let result = field.result
        switch result {
        case .refused, .blocked: return result
        case .inserted, .unverified, .posted: break
        }
        field.text += text
        insertedEnd = field.text.utf16.count
        if let gate = field.afterWrite {
            field.afterWrite = nil
            await gate.wait()
        }
        return result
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
