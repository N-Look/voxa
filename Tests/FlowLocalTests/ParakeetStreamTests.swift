import AVFoundation
import XCTest
@testable import FlowLocal

final class ParakeetStreamTests: XCTestCase {
    typealias Word = ParakeetStream.Word

    func testSpaceTokenSeparatesNumbersWithoutSplittingPunctuation() throws {
        var stream = ParakeetStream()
        let pcm = [Float](repeating: 0.08, count: 5_120) + [Float](repeating: 0, count: 4_800)
        let recognize: ParakeetStream.Recognize = { _ in
            [" Meet", " at", " ", "3", ":", "15", " ", "p", ".", "m", "."].enumerated().map {
                .init(text: $0.element, sample: $0.offset * 1280, probability: 1)
            }
        }
        _ = try pcm.withUnsafeBufferPointer {
            try stream.append($0, preview: false, recognize: recognize)
        }
        XCTAssertEqual(try stream.finish(recognize: recognize), "Meet at 3:15 p.m.")
    }

    func testMultipleLongPausesSettlePhrasesButDoNotEndAHold() throws {
        var stream = ParakeetStream()
        let silence = [Float](repeating: 0, count: 3 * ParakeetModel.rate)
        let signal = (0..<32_000).map { Float($0 % 1280) / 9_000 }
        var calls = 0
        let recognize: ParakeetStream.Recognize = { audio in
            calls += 1
            XCTAssertLessThan(audio.count, 5 * ParakeetModel.rate)
            return [.init(text: " phrase\(calls)", sample: 12_800, probability: 1)]
        }
        for i in 1...4 {
            let update = try (signal + silence).withUnsafeBufferPointer {
                try stream.append($0, preview: false, recognize: recognize)
            }
            XCTAssertEqual(update?.settled, (1...i).map { "phrase\($0)" }.joined(separator: " "))
        }
        XCTAssertEqual(try stream.finish(recognize: recognize), "phrase1 phrase2 phrase3 phrase4")
        XCTAssertEqual(calls, 4)
    }

    func testWindowOverlapPrefersAQuietGapWithoutTrimmingContinuousSpeech() {
        let rate = ParakeetModel.rate
        var audio = [Float](repeating: 0.07, count: ParakeetModel.capacity)
        XCTAssertNil(ParakeetStream.pause(audio))
        let from = 11 * rate
        let to = from + rate / 3
        audio.replaceSubrange(from..<to, with: repeatElement(0, count: to - from))
        let boundary = ParakeetStream.pause(audio) ?? 0
        XCTAssertGreaterThan(boundary, from)
        XCTAssertLessThan(boundary, to)
    }

    func testShortSpeechCanRecoverWhenSilentPrefixMasksAWord() throws {
        var stream = ParakeetStream()
        let pcm = [Float](repeating: 0.12, count: 4_000) + [Float](repeating: 0, count: 1_000)
        var lengths: [Int] = []
        let recognize: ParakeetStream.Recognize = { samples in
            lengths.append(samples.count)
            return samples.first == 0 ? [] : [.init(text: " Yes.", sample: 0, probability: 1)]
        }
        _ = try pcm.withUnsafeBufferPointer {
            try stream.append($0, preview: false, recognize: recognize)
        }
        XCTAssertEqual(try stream.finish(recognize: recognize), "Yes.")
        XCTAssertEqual(lengths, [20_840, 8_840])
    }

    func testStationaryFanAndDigitalSilenceDoNotPassTheGate() throws {
        var stream = ParakeetStream()
        let tone = (0..<48_000).map { Float(sin(2 * Double.pi * 110 * Double($0) / 16_000)) * 0.04 }
        XCTAssertFalse(ParakeetStream.hasVariation(tone))
        XCTAssertFalse(ParakeetStream.hasVariation([Float](repeating: 0, count: 16_000)))
        XCTAssertTrue(ParakeetStream.hasVariation(tone.map { $0 * 0.001 } + [Float](repeating: 0, count: 2_000)))
        let unexpected: ParakeetStream.Recognize = { _ in XCTFail("Stationary tone reached the decoder"); return [] }
        try tone.withUnsafeBufferPointer { samples in
            XCTAssertNil(try stream.append(samples, preview: true, recognize: unexpected))
        }
        XCTAssertEqual(try stream.finish(recognize: unexpected), "")
    }

    func testRepeatedWordsInOverlapAreKeptOncePerUtterance() {
        let previous = [Word(text: "very", sample: 12_800), Word(text: "very", sample: 19_200),
                        Word(text: "very", sample: 25_600), Word(text: "good.", sample: 30_720)]
        let current = [Word(text: "Very", sample: 20_480), Word(text: "very", sample: 25_600),
                       Word(text: "good", sample: 32_000), Word(text: "idea.", sample: 41_000)]
        XCTAssertEqual(ParakeetStream.stitch(previous: previous, current: current).map(\.text),
                       ["very", "very", "very", "good", "idea."])
        XCTAssertEqual(ParakeetStream.stitch(previous: previous, current: []), previous)
        let later = [Word(text: "good.", sample: 56_000)]
        XCTAssertEqual(ParakeetStream.stitch(previous: previous, current: later), previous + later)
    }

    func testThirtyMinutesWithNoPausesOrLostBoundaryWords() throws {
        let duration = 1_800 * ParakeetModel.rate
        let interval = 5_120
        let pcm = (0..<13_477).map { Float($0 % 1_280) / 3_000 }
        var stream = ParakeetStream()
        var round = 0
        let decode: ParakeetStream.Recognize = { samples in
            let base = round * ParakeetStream.advance
            round += 1
            let end = min(duration, base + samples.count)
            let first = (base + interval - 1) / interval
            // Each window sees the same words with a little timing jitter.
            return stride(from: first * interval, to: end, by: interval).map { position in
                let offset = position - base + (round.isMultiple(of: 2) ? 0 : 640)
                return ParakeetModel.Token(text: " w\(position / interval)", sample: offset, probability: 1)
            }
        }
        for base in stride(from: 0, to: duration, by: pcm.count) {
            try pcm.withUnsafeBufferPointer { data in
                let input = UnsafeBufferPointer(rebasing: data.prefix(duration - base))
                _ = try stream.append(input, preview: false, recognize: decode)
                XCTAssertLessThan(stream.samples.count, ParakeetModel.capacity)
            }
        }
        let result = try stream.finish(recognize: decode)
        let expected = stride(from: 0, to: duration, by: interval).map { "w\($0 / interval)" }
        XCTAssertEqual(result.split(separator: " ").map(String.init), expected)
    }

    func testRealDecoderOnLongRepeatedSpeech() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["FLOW_PARAKEET_TEST"] == "1")
        let model = try ParakeetModel(directory: ParakeetTests.directory)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
        defer { try? FileManager.default.removeItem(at: file) }
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/say")
        process.arguments = ["-o", file.path, "--data-format=LEI16@16000", "-v", "Samantha", "-r", "195",
            "Yesterday I walked through the garden and found a little yellow bird. " +
            "Tomorrow we should take a train to the city. " +
            "Please send the invitation to the meeting on Thursday."]
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
        let audio = try AVAudioFile(forReading: file)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: audio.processingFormat,
                                                   frameCapacity: AVAudioFrameCount(audio.length)))
        try audio.read(into: buffer)
        let samples = UnsafeBufferPointer(start: try XCTUnwrap(buffer.floatChannelData)[0],
                                          count: Int(buffer.frameLength))
        let long = ProcessInfo.processInfo.environment["FLOW_LONG_TEST"] == "1"
        let count = long ? Int(ceil(1_800 * 16_000 / Double(samples.count))) : 5
        var stream = ParakeetStream()
        for _ in 0..<count {
            _ = try stream.append(samples, preview: false, recognize: model.recognize)
        }
        let text = try stream.finish(recognize: model.recognize)
        let anchors = ["yesterday", "garden", "bird", "tomorrow", "train", "city", "invitation", "thursday"]
        let actual = RecognitionBenchmark.words(text).filter(anchors.contains)
        let expected = Array(repeating: anchors, count: count).flatMap { $0 }
        let errors = RecognitionBenchmark.distance(expected, actual)
        print("Continuous speech seconds=\(count * samples.count / 16000) anchors=\(expected.count) errors=\(errors)")
        XCTAssertEqual(actual.first, anchors.first)
        XCTAssertEqual(actual.last, anchors.last)
        XCTAssertEqual(errors, 0)
    }
}
