import AVFoundation
import XCTest
@testable import FlowLocal

/// A reproducible supplement to read English. Synthetic voices are not a
/// substitute for testing a person's actual accent, mic or background noise.
final class DictationAccuracyTests: XCTestCase {
    private static let cases = [
        ("Thursday", "Thursday"),
        ("At three", "At 3"),
        ("Yes", "Yes"),
        ("Thanks", "Thanks"),
        ("Cancel", "Cancel"),
        ("Done", "Done"),
        ("Make it smaller", "Make it smaller"),
        ("Don't change the last word", "Don't change the last word"),
        ("Fix the recording when I release the key", "Fix the recording when I release the key"),
        ("Let's meet Tuesday, actually no, Thursday.", "Let's meet Thursday"),
        ("Take the blue folder. Scratch that. Take the green folder.", "Take the green folder"),
        ("There is actually no need to change it.", "There is actually no need to change it"),
        ("I actually enjoyed the movie.", "I actually enjoyed the movie"),
        ("Please save the draft [[slnc 1600]] before closing the window.", "Please save the draft before closing the window"),
        ("Open the Codex chat box and check the preview.", "Open the Codex chat box and check the preview"),
        ("Ask Claude Code to review the changes on GitHub.", "Ask Claude Code to review the changes on GitHub"),
        ("Use Parakeet to transcribe this on my Mac.", "Use Parakeet to transcribe this on my Mac"),
        ("I use Wispr Flow to dictate in English.", "I use Wispr Flow to dictate in English"),
        ("Check the API in the TypeScript file.", "Check the API in the TypeScript file"),
        ("Run all the tests and make a local commit.", "Run all the tests and make a local commit")
    ]

    @MainActor
    func testLocalDictationExamples() async throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["FLOW_DICTATION_TEST"] == "1")
        let engine: SpeechEngine = env["FLOW_BENCHMARK_ENGINE"] == "apple" ? .analyzer : .parakeet
        if engine == .parakeet { try await ParakeetService.shared.prepare(at: ParakeetTests.directory) }
        let formatter = DictationFormatter(DictationSettings())
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        var exact = 0, count = 0, errors = 0, missing = 0, clips = 0
        for (voice, rate) in [("Samantha", 175), ("Daniel", 210), ("Karen", 190), ("Rishi", 200)] {
            for (index, example) in Self.cases.enumerated() {
                let file = root.appendingPathComponent("\(voice)-\(index).wav")
                let process = Process()
                process.executableURL = URL(filePath: "/usr/bin/say")
                process.arguments = ["-o", file.path, "--data-format=LEI16@48000", "-v", voice,
                                     "-r", String(rate), example.0]
                try process.run()
                process.waitUntilExit()
                XCTAssertEqual(process.terminationStatus, 0)
                let audio = try AVAudioFile(forReading: file)
                let pcm = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: audio.processingFormat,
                                                         frameCapacity: AVAudioFrameCount(audio.length)))
                try audio.read(into: pcm)
                let samples = try XCTUnwrap(pcm.floatChannelData)[0]
                var length = Int(pcm.frameLength)
                // Release at the last audible sample, without a post-speech pause.
                while length > 1 && abs(samples[length - 1]) < 0.001 { length -= 1 }
                pcm.frameLength = AVAudioFrameCount(length)
                let trimmed = root.appendingPathComponent("cut.wav")
                let writer = try AVAudioFile(forWriting: trimmed, settings: audio.fileFormat.settings)
                try writer.write(from: pcm)
                writer.close()
                let raw = try await LocalSpeech.transcribeFixture(trimmed, engine: engine, realtime: false) { _ in }
                let result = formatter.format(raw)
                let expected = RecognitionBenchmark.words(example.1)
                let score = RecognitionBenchmark.distance(expected, RecognitionBenchmark.words(result))
                errors += score
                count += expected.count
                clips += 1
                if result.isEmpty { missing += 1 }
                if score == 0 { exact += 1 }
                else if env["FLOW_SHOW_SYNTHETIC"] == "1" {
                    print("SYNTH \(voice) \(index) \(raw) → \(result)")
                }
            }
        }
        print("DICTATION \(engine) clips=\(clips) words=\(count) errors=\(errors) exact=\(exact) empty=\(missing)")
        XCTAssertEqual(missing, 0)
        XCTAssertGreaterThan(exact, clips / 2)
    }
}
