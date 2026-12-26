import XCTest
@testable import FlowLocal

final class SpeechReviewTests: XCTestCase {
    func testTempoKeepsPitchWhileLengtheningTheRecording() {
        let signal = (0..<16_000).map { Float(sin(2 * Double.pi * 200 * Double($0) / 16_000)) }
        let slow = Tempo.stretch(signal, factor: 1.25)
        XCTAssertEqual(slow.count, 20_000)
        XCTAssertTrue(slow.allSatisfy { $0.isFinite && abs($0) < 1.001 })
        let crossings = zip(slow.dropLast(), slow.dropFirst()).filter { $0.0 <= 0 && $0.1 > 0 }.count
        XCTAssertEqual(Double(crossings), 250, accuracy: 2)
        XCTAssertEqual(Tempo.stretch([], factor: 1.12), [])
        XCTAssertEqual(Tempo.stretch([0, 1, 0], factor: 1.25), [0, 1, 0])
        XCTAssertEqual(Tempo.stretch(Array(repeating: Float(0), count: 5_000), factor: 1.12),
                       Array(repeating: Float(0), count: 5_600))
    }

    func testReplaysMustAgreeAndKeepNumbersAndPolarity() throws {
        let raw = tokens("I met Jon today")
        let original = SpeechReview.Reading(tokens: raw)
        let buffer = [Float](repeating: 0.1, count: 32_000)
        func replay(_ alternatives: [String]) throws -> String {
            var i = 0
            return try SpeechReview.review(original, audio: buffer) { samples in
                XCTAssertGreaterThan(samples.count, buffer.count)
                defer { i += 1 }
                return self.tokens(alternatives[i])
            }.map(\.text).joined(separator: " ")
        }
        XCTAssertEqual(try replay(["I met John today", "I met John today"]), "I met John today")
        XCTAssertEqual(try replay(["I met John today", "I met Jean today"]), "I met Jon today")
        XCTAssertEqual(try replay(["I just met someone"]), "I met Jon today")
        XCTAssertEqual(try replay(["I met Jon today"]), "I met Jon today")
        XCTAssertFalse(SpeechReview.isClose(["i","do","know"], ["i","dont","know"]))
        XCTAssertFalse(SpeechReview.isClose(["at","32"], ["at","23"]))
        XCTAssertFalse(SpeechReview.isClose(["at","two"], ["at","three"]))
        XCTAssertFalse(SpeechReview.isClose(["count","twentyone"], ["count","twentytwo"]))
        XCTAssertFalse(SpeechReview.isClose(["right"], ["left"]))
    }

    func testNoReplayForProvisionalTextOrClearSlowSpeech() throws {
        let raw = tokens("I can hear you")
        var calls = 0
        let input = (0..<32_000).map { Float($0 % 2400) / 12_000 }
        var stream = ParakeetStream(review: true)
        try input.withUnsafeBufferPointer {
            let preview = try stream.append($0, preview: true) { _ in calls += 1; return raw }
            XCTAssertEqual(preview?.text, "I can hear you")
        }
        XCTAssertEqual(calls, 1)
        let clear = SpeechReview.Reading(words: [.init(text: "Yes.", sample: 0)], score: 0.99)
        _ = try SpeechReview.review(clear, audio: input) { _ in XCTFail("Replayed clear slow audio"); return [] }
        let finished = try stream.finish { _ in
            calls += 1
            if calls == 2 { return raw }
            throw SpeechFailure.unavailable
        }
        XCTAssertEqual(finished, "I can hear you")
    }

    private func tokens(_ text: String) -> [ParakeetModel.Token] {
        text.split(separator: " ").enumerated().map {
            .init(text: " " + $0.element, sample: $0.offset * 1_280, probability: 0.8)
        }
    }
}
