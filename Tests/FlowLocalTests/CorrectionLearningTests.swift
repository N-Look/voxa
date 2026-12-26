import AppKit
import XCTest
@testable import FlowLocal

final class CorrectionLearningTests: XCTestCase {
    func testSpellingAndCaseChangesOnly() {
        for (old, new) in [("Jon", "John"), ("michel", "Michel"), ("Renee", "Renée"),
                           ("air drop", "AirDrop"), ("Swiftvue", "SwiftView"),
                           ("O'Neil", "O’Neill"), ("Codes", "Codex"), ("Nijel", "Nigel")] {
            let result = SpellingCorrection.detect(original: " 🌎 Send \(old) a note.", edited: " 🌎 Send \(new) a note.")
            XCTAssertEqual(result, SpellingCorrection(heard: old, written: new), old)
        }
        for (old, new) in [("Today", "Tomorrow"), ("Use blue.", "Use red."), ("Ok go", "Ok"),
                           ("Call Bob", "Call Bob later"), ("Call Bob", "Call Bob."),
                           ("Jon and Ann.", "John and Anne."), ("abc123", "abd123"),
                           ("my@example.com", "my@exemple.com"), ("test.name", "tost.name"),
                           ("#Jon", "#John"), ("Call Jon", "Call Jo1n"), ("John", ""), ("I", "i"),
                           ("Jon", "Jon"), ("🌴 Jon.", "🌴 John!"), ("123", "456")] {
            XCTAssertNil(SpellingCorrection.detect(original: old, edited: new), "\(old) -> \(new)")
        }
    }

    func testEvidenceRequiresMatchingPairSurvivesRelaunchAndNeverStoresTheSentence() throws {
        let suite = "FlowLocalTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var settings = DictationSettings()
        let change = SpellingCorrection(heard: "Nijel", written: "Nigel")
        XCTAssertNil(settings.observe(change))
        XCTAssertEqual(settings.pendingCorrections?.count, 1)
        XCTAssertTrue(settings.rules.isEmpty)
        settings.save(defaults)
        let saved = String(decoding: try XCTUnwrap(defaults.data(forKey: "dictation.v1")), as: UTF8.self)
        XCTAssertFalse(saved.contains("Nijel"))
        XCTAssertFalse(saved.contains("Nigel"))
        settings = .read(defaults)
        XCTAssertNil(settings.observe(.init(heard: "Nijel", written: "Nijell")))
        XCTAssertTrue(settings.rules.isEmpty)
        let learned = try XCTUnwrap(settings.observe(.init(heard: "nijel", written: "Nigel")))
        XCTAssertEqual(learned.learned, true)
        XCTAssertEqual(DictationFormatter(settings).format("Send Nijel the link."), "Send Nigel the link.")
        XCTAssertNil(settings.observe(change))
        XCTAssertEqual(settings.rules.count, 1)
        settings.rules.removeAll()
        XCTAssertNil(settings.observe(change))
        XCTAssertTrue(settings.rules.isEmpty)
        settings.learnsCorrections = false
        XCTAssertNil(settings.pendingCorrections)
        XCTAssertNil(settings.observe(change))
        settings.learnsCorrections = true
        XCTAssertNil(settings.observe(change))
        settings.cleanup = .verbatim
        XCTAssertNil(settings.observe(change))
        XCTAssertTrue(settings.rules.isEmpty)
    }

    func testChangingPlansOrNegationNeverCreatesAnAutomaticSpelling() {
        for (old, new) in [("can", "can't"), ("shouldn’t", "should"), ("with", "without"),
                           ("Tuesday", "Thursday"), ("June", "July"), ("thirteen", "thirty"),
                           ("fifteen", "fifty"), ("Sunday", "Monday"), ("yes", "no"),
                           ("twenty-one", "twenty-two"), ("AM", "PM")] {
            XCTAssertNil(SpellingCorrection.detect(original: "Let's use \(old).", edited: "Let's use \(new)."),
                         "\(old) and \(new) carry different meanings")
        }
        for (old, new) in [("cant", "can't"), ("june", "June"), ("grey", "gray")] {
            XCTAssertNotNil(SpellingCorrection.detect(original: old, edited: new))
        }
    }

    func testIgnoreManualEntriesSnippetsAndExpiredEvidence() {
        var settings = DictationSettings()
        settings.rules = [.init(kind: .snippet, spoken: "my intro", written: "Hello there!"),
                          .init(kind: .word, spoken: "Kat", written: "Cat")]
        XCTAssertFalse(settings.canObserve("Please write Hello there!"))
        for source in ["my intro", "Kat", "Cat"] {
            XCTAssertNil(settings.observe(.init(heard: source, written: "Katt")))
        }
        XCTAssertNil(settings.pendingCorrections)
        let first = SpellingCorrection(heard: "Jon", written: "John")
        XCTAssertNil(settings.observe(first, now: .distantPast))
        XCTAssertNil(settings.observe(first))
        for index in 0...80 {
            XCTAssertNil(settings.observe(.init(heard: "ABC\(index)", written: "Xyz")))
        }
        XCTAssertEqual(settings.pendingCorrections?.count, 64)
        XCTAssertEqual(settings.rules.count, 2)
    }

    func testRangeTracksOnlyThisInsertionWithUnicodeAndLengthChanges() throws {
        let start = 8
        let text = "🌎 Ask Jon."
        let offset = start + text.utf16.count
        let end = try XCTUnwrap(InsertionPoint(range: NSRange(location: offset, length: 0), documentLength: offset + 40))
        let span = try XCTUnwrap(CorrectionSpan(text: text, end: end))
        XCTAssertEqual(span.range(at: end), NSRange(location: start, length: text.utf16.count))
        func range(_ location: Int, delta: Int) -> NSRange? {
            span.range(at: InsertionPoint(range: NSRange(location: location, length: 0), documentLength: offset + 40 + delta)!)
        }
        XCTAssertEqual(range(offset, delta: 1), NSRange(location: start, length: text.utf16.count + 1))
        XCTAssertNil(range(start - 1, delta: 0))
        XCTAssertNil(range(offset + 1, delta: 0))
        XCTAssertNil(range(offset, delta: 40))
        let long = String(repeating: "A very long hold. ", count: 250)
        let tail = try XCTUnwrap(CorrectionSpan(text: long, end: InsertionPoint(
            range: NSRange(location: long.utf16.count, length: 0), documentLength: long.utf16.count)!))
        XCTAssertLessThanOrEqual(tail.original.utf16.count, CorrectionSpan.limit)
        XCTAssertTrue(long.hasSuffix(tail.original))
    }

    @MainActor
    func testNoLearningAfterFocusLossReversionOrMismatch() async throws {
        let original = "Ask Jon."
        let span = try XCTUnwrap(CorrectionSpan(text: original, end: InsertionPoint(
            range: NSRange(location: original.utf16.count, length: 0), documentLength: original.utf16.count)!))
        let observer = CorrectionObserver(interval: .milliseconds(5), settle: .milliseconds(50), timeout: .milliseconds(180))
        for samples in [[original, "Ask John.", nil], [original, "Ask John.", original],
                        ["Some other field", "Ask John."], [nil, "Ask John."]] {
            var i = 0
            let probe = CorrectionProbe(span: span) {
                defer { i += 1 }
                return samples[min(i, samples.count - 1)]
            }
            observer.watch(probe) { _ in XCTFail("Learned from a transient edit") }
            try await Task.sleep(for: .milliseconds(120))
            observer.finishEditing()
        }
    }

    @MainActor
    func testImmediateNextHoldReadsTheFinishedEditAndRespectsUndo() async throws {
        let original = "Ask Jon."
        let span = try XCTUnwrap(CorrectionSpan(text: original, end: InsertionPoint(
            range: NSRange(location: original.utf16.count, length: 0), documentLength: original.utf16.count)!))
        let observer = CorrectionObserver(interval: .milliseconds(10), settle: .seconds(5))
        for ending in ["Ask John.", original, nil] {
            var reads = 0
            var current: String? = original
            var edits: [SpellingCorrection] = []
            observer.watch(CorrectionProbe(span: span) {
                reads += 1
                return current
            }) { edits.append($0) }
            let deadline = ContinuousClock.now + .seconds(1)
            while reads == 0 && .now < deadline { await Task.yield() }
            current = "Ask Jo."
            while reads < 2 && .now < deadline { try await Task.sleep(for: .milliseconds(1)) }
            XCTAssertGreaterThanOrEqual(reads, 2)
            current = ending
            let initial = reads
            observer.finishEditing()
            while reads == initial && .now < deadline { await Task.yield() }
            XCTAssertEqual(reads, initial + 1)
            XCTAssertEqual(edits, ending == "Ask John." ? [.init(heard: "Jon", written: "John")] : [])
        }
    }
}
