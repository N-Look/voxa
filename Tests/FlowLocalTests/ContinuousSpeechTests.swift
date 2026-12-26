import AVFoundation
import XCTest
@testable import FlowLocal

final class ContinuousSpeechTests: XCTestCase {
    @MainActor
    func testRealTimePreviewAndRelease() async throws {
        guard let setting = ProcessInfo.processInfo.environment["FLOW_REALTIME_SECONDS"],
              let seconds = Double(setting), (1...3_600).contains(seconds) else {
            throw XCTSkip("Optional real-time test with a local synthetic voice")
        }
        try await ParakeetService.shared.prepare(at: ParakeetTests.directory)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
        defer { try? FileManager.default.removeItem(at: file) }
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/say")
        process.arguments = ["-o", file.path, "--data-format=LEI16@48000", "-v", "Samantha",
            "Please move the review to Thursday at three. [[slnc 3000]] " +
            "I would like to walk down the road. [[slnc 5000]] " +
            "Tomorrow the weather will be partly cloudy."]
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
        let audio = try AVAudioFile(forReading: file)
        let count = Int(ceil(seconds * audio.processingFormat.sampleRate / Double(audio.length)))
        let preview = TranscriptView()
        let start = ContinuousClock.now
        var first: Duration?
        var release = start
        var updates = 0, report = 0
        func reportStatus(_ detail: String) {
            var stats = rusage()
            _ = getrusage(RUSAGE_SELF, &stats)
            let log = "LIVE \(detail) updates=\(updates) peakMB=\(stats.ru_maxrss / 1_048_576)\n"
            FileHandle.standardError.write(Data(log.utf8))
        }
        let result = try await LocalSpeech.transcribeFixture(file, engine: .parakeet, repetitions: count, review: true,
            onRelease: { release = .now }) { text in
                preview.update(text: text, settled: "", width: 440)
                let elapsed = start.duration(to: .now)
                first = first ?? elapsed
                updates += 1
                if elapsed.components.seconds >= report {
                    reportStatus("elapsed=\(elapsed)")
                    report += 300
                }
            }
        let latency = release.duration(to: .now)
        let anchors = ["review", "thursday", "road", "weather", "cloudy"]
        let expected = Array(repeating: anchors, count: count).flatMap { $0 }
        let transcript = RecognitionBenchmark.words(result).map { $0 == "3" ? "three" : $0 }
        let actual = transcript.filter(anchors.contains)
        let errors = RecognitionBenchmark.distance(expected, actual)
        let phrase = RecognitionBenchmark.words(
            "Please move the review to Thursday at three. I would like to walk down the road. " +
            "Tomorrow the weather will be partly cloudy.")
        let reference = Array(repeating: phrase, count: count).flatMap { $0 }
        let allErrors = transcript == reference ? 0 : RecognitionBenchmark.distance(reference, transcript)
        reportStatus("elapsed=\(start.duration(to: .now)) anchors=\(expected.count) errors=\(errors) " +
                     "words=\(reference.count) wordErrors=\(allErrors) release=\(latency)")
        XCTAssertGreaterThan(updates, count * 4)
        XCTAssertEqual(errors, 0)
        XCTAssertEqual(allErrors, 0)
        XCTAssertLessThan(try XCTUnwrap(first), .seconds(2))
        XCTAssertLessThan(latency, .seconds(2))
        XCTAssertEqual(actual.last, "cloudy")
    }
}
