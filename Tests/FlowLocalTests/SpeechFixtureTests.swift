import AVFoundation
import Foundation
import XCTest
@testable import FlowLocal

final class SpeechFixtureTests: XCTestCase {
    @MainActor
    func testInstalledEnglishModelStreamsACompleteTake() async throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["FLOW_LOCAL_SPEECH_TEST"] == "1",
            "Set FLOW_LOCAL_SPEECH_TEST=1 to exercise the installed Apple speech model."
        )
        let engine = await LocalSpeech.availableEngine()
        XCTAssertEqual(engine, .analyzer)

        let fixture = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString).appendingPathExtension("aiff")
        defer { try? FileManager.default.removeItem(at: fixture) }
        let synth = Process()
        synth.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        synth.arguments = [
            "-o", fixture.path,
            "Let's move the review to Thursday at three. [[slnc 1000]] " +
            "I would like to walk down the road. [[slnc 1000]] " +
            "Tomorrow the weather will be partly cloudy."
        ]
        try synth.run()
        synth.waitUntilExit()
        XCTAssertEqual(synth.terminationStatus, 0)

        var updates: [String] = []
        let result = try await LocalSpeech.transcribeFixture(fixture) { updates.append($0) }
        XCTAssertGreaterThan(Set(updates).count, 3, "Expected live partial phrases")
        XCTAssertEqual(updates.last?.trimmingCharacters(in: .whitespacesAndNewlines), result)
        let anchors = ["review", "road", "weather", "cloudy"]
        let words = result.lowercased().split { !$0.isLetter }.map(String.init)
        XCTAssertEqual(words.filter(anchors.contains), anchors, "Missing, duplicated or reordered phrases")
    }

    @MainActor
    func testTapOwnsSamplesAndConvertsWithoutDroppingTheTail() async throws {
        for (rate, channels) in [(48_000.0, 2), (44_100.0, 1), (16_000.0, 1), (8_000.0, 1)] {
            let source = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: rate,
                                                    channels: AVAudioChannelCount(channels)))
            let target = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000,
                                                    channels: 1, interleaved: false))
            let feed = AudioFeed()
            let tap = feed.tap()
            let pcm = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: source, frameCapacity: 1024))
            pcm.frameLength = 1024
            let data = try XCTUnwrap(pcm.floatChannelData)
            var meterValues: [Float] = []
            let inputs = try feed.inputs(from: source, to: target) { meterValues.append($0) }
            for index in 0..<20 {
                for channel in 0..<channels {
                    data[channel].update(repeating: 0.1, count: 1024)
                }
                tap(pcm, AVAudioTime(sampleTime: AVAudioFramePosition(index * 1024), atRate: rate))
                // Simulate reuse by the tap before the asynchronous reader runs.
                data[0].update(repeating: 0, count: 1024)
            }
            feed.finish()
            var frames = 0
            for try await input in inputs {
                XCTAssertEqual(input.buffer.format, target)
                frames += Int(input.buffer.frameLength)
            }
            XCTAssertEqual(meterValues.count, 20)
            XCTAssertTrue(meterValues.allSatisfy { (0.79...0.81).contains($0) })
            XCTAssertEqual(Double(frames), 20 * 1024 * 16_000 / rate, accuracy: 1)
        }
    }
}
