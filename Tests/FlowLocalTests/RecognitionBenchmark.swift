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
        let engine: SpeechEngine = mode == "parakeet" ? .parakeet : .analyzer
        if engine == .parakeet { try await ParakeetService.shared.prepare(at: ParakeetTests.directory) }
        var errors = 0, count = 0, failures = 0, exact = 0
        var seconds = 0.0
        let start = ContinuousClock.now
        for row in rows {
            let columns = row.split(separator: "\t", maxSplits: 1)
            guard columns.count == 2 else { XCTFail("Malformed reference"); return }
            let url = root.appendingPathComponent(String(columns[0]) + ".flac")
            let audio = try AVAudioFile(forReading: url)
            seconds += Double(audio.length) / audio.processingFormat.sampleRate
            let reference = Self.words(String(columns[1]))
            count += reference.count
            do {
                let text = try await LocalSpeech.transcribeFixture(url, engine: engine, realtime: false) { _ in }
                let score = Self.distance(reference, Self.words(text))
                errors += score
                if score == 0 { exact += 1 }
            } catch {
                failures += 1
                errors += reference.count
            }
        }
        XCTAssertGreaterThan(count, 0)
        print("BENCHMARK \(mode) clips=\(rows.count) audio=\(Int(seconds))s words=\(count) errors=\(errors) " +
              "WER=\(String(format: "%.2f", 100.0 * Double(errors) / Double(count)))% " +
              "exact=\(exact) failures=\(failures) elapsed=\(start.duration(to: .now))")
        XCTAssertEqual(failures, 0)
    }
}
