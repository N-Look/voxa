import AVFoundation
import XCTest
@testable import FlowLocal

/// Optional evaluation on labelled, public speech. Never log words or sample audio.
/// Keep the scoring rule identical for all engines (including number formatting).
final class RecognitionBenchmark: XCTestCase {
    static func words(_ text: String) -> [String] {
        text.lowercased().filter { !"'’".contains($0) }
            .split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    static func distance(_ reference: [String], _ received: [String]) -> Int {
        var row = Array(0...reference.count)
        for (i, token) in received.enumerated() {
            var next = [i + 1]
            for (j, expected) in reference.enumerated() {
                next.append(min(row[j + 1] + 1, next[j] + 1, row[j] + (expected == token ? 0 : 1)))
            }
            row = next
        }
        return row[reference.count]
    }

    func testWordScoring() {
        let expected = Self.words("It’s time, isn't it?")
        XCTAssertEqual(Self.distance(expected, Self.words("ITS time isn't it")), 0)
        XCTAssertEqual(Self.distance(expected, Self.words("It's about time isn't it")), 1)
        XCTAssertEqual(Self.distance(expected, Self.words("It's late")), 3)
        XCTAssertEqual(Self.distance(expected, []), 4)
    }

    @MainActor
    func testPublicSpeech() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let path = env["FLOW_BENCHMARK"] else { throw XCTSkip("Opt-in labelled speech comparison") }
        let root = URL(fileURLWithPath: path)
        let rows = try String(contentsOf: root.appendingPathComponent("references.tsv"), encoding: .utf8)
            .split(separator: "\n")
        let mode = env["FLOW_BENCHMARK_ENGINE"] ?? "apple"
        if mode == "parakeet-long" {
            try compareChapters(rows, at: root)
            return
        }
        guard mode == "parakeet" || mode == "apple" else {
            XCTFail("Select apple, parakeet or parakeet-long")
            return
        }
        let engine: SpeechEngine = mode == "parakeet" ? .parakeet : .analyzer
        if engine == .parakeet { try await ParakeetService.shared.prepare(at: ParakeetTests.directory) }
        var errors = 0, count = 0, failures = 0, exact = 0
        var seconds = 0.0
        var slowest = Duration.zero
        let start = ContinuousClock.now
        for (i, row) in rows.enumerated() {
            let columns = row.split(separator: "\t", maxSplits: 1)
            guard columns.count == 2 else { XCTFail("Malformed reference"); return }
            let url = root.appendingPathComponent(String(columns[0]) + ".flac")
            let audio = try AVAudioFile(forReading: url)
            seconds += Double(audio.length) / audio.processingFormat.sampleRate
            let reference = Self.words(String(columns[1]))
            count += reference.count
            let clipStart = ContinuousClock.now
            do {
                let text = try await LocalSpeech.transcribeFixture(url, engine: engine, realtime: false,
                                                                  review: env["FLOW_REVIEW_TEST"] == "1") { _ in }
                let score = Self.distance(reference, Self.words(text))
                errors += score
                if score == 0 { exact += 1 }
            } catch {
                failures += 1
                errors += reference.count
                let reason = (error as? SpeechFailure)?.errorDescription ?? "Other engine error"
                print("BENCHMARK failure index=\(i) elapsed=\(clipStart.duration(to: .now)) reason=\(reason)")
            }
            slowest = max(slowest, clipStart.duration(to: .now))
        }
        XCTAssertGreaterThan(count, 0)
        print("BENCHMARK \(mode) clips=\(rows.count) audio=\(Int(seconds))s words=\(count) errors=\(errors) " +
              "WER=\(String(format: "%.2f", 100.0 * Double(errors) / Double(count)))% " +
              "exact=\(exact) failures=\(failures) slowest=\(slowest) elapsed=\(start.duration(to: .now))")
        XCTAssertEqual(failures, 0)
    }

    /// Splice the labelled clips from each chapter in recording order. This
    /// makes the recognizer cross sentence boundaries at arbitrary syllables.
    /// Score the whole chapter, including all words at window boundaries.
    private func compareChapters(_ rows: [Substring], at root: URL) throws {
        let model = try ParakeetModel(directory: ParakeetTests.directory)
        let chapters = Dictionary(grouping: rows) { row in
            row.split(separator: "-", maxSplits: 2).prefix(2).joined(separator: "-")
        }
        let formatter = DictationFormatter(DictationSettings())
        var frames = 0, errors = 0, afterCleanup = 0, words = 0, longest = 0
        for key in chapters.keys.sorted() {
            var stream = ParakeetStream(), reference: [String] = []
            let firstFrame = frames
            for row in (chapters[key] ?? []).sorted() {
                let columns = row.split(separator: "\t", maxSplits: 1)
                guard columns.count == 2 else { XCTFail("Malformed reference"); return }
                reference += Self.words(String(columns[1]))
                let file = try AVAudioFile(forReading: root.appendingPathComponent(String(columns[0]) + ".flac"))
                let format = file.processingFormat
                guard format.sampleRate == Double(ParakeetModel.rate), format.channelCount == 1 else {
                    XCTFail("Expected mono 16 kHz speech")
                    return
                }
                let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 8_192))
                while file.framePosition < file.length {
                    try file.read(into: buffer)
                    let count = Int(buffer.frameLength)
                    guard count > 0 else { throw SpeechFailure.audio }
                    let samples = UnsafeBufferPointer(start: try XCTUnwrap(buffer.floatChannelData)[0], count: count)
                    _ = try stream.append(samples, preview: false, recognize: model.recognize)
                    frames += count
                }
            }
            let result = try stream.finish(recognize: model.recognize)
            XCTAssertFalse(result.isEmpty)
            longest = max(longest, frames - firstFrame)
            words += reference.count
            errors += Self.distance(reference, Self.words(result))
            afterCleanup += Self.distance(reference, Self.words(formatter.format(result)))
        }
        XCTAssertGreaterThan(words, 0)
        print("CHAPTERS takes=\(chapters.count) clips=\(rows.count) seconds=\(frames / ParakeetModel.rate) " +
              "longest=\(longest / ParakeetModel.rate)s words=\(words) errors=\(errors) " +
              "WER=\(String(format: "%.2f", 100.0 * Double(errors) / Double(max(words, 1))))% " +
              "smartErrors=\(afterCleanup)")
    }
}
