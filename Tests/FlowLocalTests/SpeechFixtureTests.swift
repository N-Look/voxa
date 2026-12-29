import AVFoundation
import Foundation
import XCTest
@testable import FlowLocal

final class SpeechFixtureTests: XCTestCase {
    @MainActor
    func testMicrophoneTapFollowsSelectedInputInsteadOfPreviousDevice() async throws {
        let airPods = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 24_000, channels: 1))
        let builtIn = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1))
        for (previous, selected) in [(airPods, builtIn), (builtIn, airPods)] {
            // Reproduce setDeviceID leaving the output bus at the previous
            // device's rate, entirely in manual mode with no live microphone.
            let engine = AVAudioEngine()
            try engine.enableManualRenderingMode(.offline, format: previous, maximumFrameCount: 1024)
            let input = engine.inputNode
            XCTAssertTrue(input.setManualRenderingInputPCMFormat(selected) { _ in nil })
            input.installTap(onBus: 0, bufferSize: 1024, format: previous) { _, _ in }
            input.removeTap(onBus: 0)
            XCTAssertEqual(input.inputFormat(forBus: 0), selected)
            XCTAssertEqual(input.outputFormat(forBus: 0), previous)

            let feed = AudioFeed()
            let tap = try MicrophoneCapture.Tap(on: input, feed: feed, prime: true)
            defer { input.removeTap(onBus: 0) }
            XCTAssertEqual(tap.format, selected)
            XCTAssertEqual(input.outputFormat(forBus: 0), selected)
            try engine.start()
            XCTAssertTrue(tap.isActive(in: engine))
            engine.stop()
            XCTAssertFalse(tap.isActive(in: engine))

            feed.finish()
            var frames = 0
            for try await packet in try feed.inputs(from: selected, to: selected, level: { _ in }) {
                frames += Int(packet.buffer.frameLength)
            }
            XCTAssertEqual(frames, Int(selected.sampleRate * 0.35))
        }
    }

    @MainActor
    func testSilentPreparationDoesNotCountAsMicrophoneAudio() async throws {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
        let feed = AudioFeed()
        feed.primeAppleSpeech(format)
        XCTAssertFalse(feed.hasAudio)
        feed.finish()
        var frames = 0
        let sequence = try feed.inputs(from: format, to: format) { level in
            XCTAssertEqual(level, 0)
        }
        for try await packet in sequence {
            frames += Int(packet.buffer.frameLength)
            let data = try XCTUnwrap(packet.buffer.floatChannelData)
            for channel in 0..<2 {
                XCTAssertTrue(UnsafeBufferPointer(start: data[channel], count: Int(packet.buffer.frameLength))
                    .allSatisfy { $0 == 0 })
            }
        }
        XCTAssertEqual(frames, 16_800)
    }

    @MainActor
    func testOverloadedFeedCannotSilentlyReturnATruncatedTake() async throws {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1))
        let feed = AudioFeed()
        let packet = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 160))
        packet.frameLength = 160
        try XCTUnwrap(packet.floatChannelData)[0].update(repeating: 0.01, count: 160)
        for _ in 0..<500 { feed.append(packet) }
        feed.finish()
        let sequence = try feed.inputs(from: format, to: format) { _ in }
        var delivered = 0
        do {
            for try await _ in sequence { delivered += 1 }
            XCTFail("A dropped packet was treated as a successful take")
        } catch SpeechFailure.overrun {
            XCTAssertGreaterThan(delivered, 0)
            XCTAssertLessThan(delivered, 500)
        }
    }

    @MainActor
    func testSpeechOnSecondChannelReachesMeterAndMonoRecognizer() async throws {
        let source = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
        let target = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1))
        let feed = AudioFeed()
        let pcm = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: source, frameCapacity: 4_800))
        pcm.frameLength = 4_800
        let channels = try XCTUnwrap(pcm.floatChannelData)
        channels[0].update(repeating: 0, count: 4_800)
        for i in 0..<4_800 { channels[1][i] = 0.2 * sin(Float(i) * 0.08) }
        var meter: Float = 0
        let inputs = try feed.inputs(from: source, to: target) { meter = $0 }
        feed.append(pcm)
        feed.finish()
        var peak: Float = 0
        for try await input in inputs {
            let channel = try XCTUnwrap(input.buffer.floatChannelData)[0]
            for i in 0..<Int(input.buffer.frameLength) { peak = max(peak, abs(channel[i])) }
        }
        XCTAssertGreaterThan(meter, 0.4)
        XCTAssertGreaterThan(peak, 0.04)
    }

    @MainActor
    private func makeFixture(_ text: String, at fixture: URL) async throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["FLOW_LOCAL_SPEECH_TEST"] == "1",
            "Set FLOW_LOCAL_SPEECH_TEST=1 to exercise the installed Apple speech model."
        )
        let engine = await LocalSpeech.availableEngine()
        XCTAssertEqual(engine, .analyzer)

        let synth = Process()
        synth.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        synth.arguments = ["-o", fixture.path, text]
        try synth.run()
        synth.waitUntilExit()
        XCTAssertEqual(synth.terminationStatus, 0)
    }

    @MainActor
    func testReleaseBeforeFirstAudioBufferReturnsEmpty() async throws {
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString).appendingPathExtension("caf")
        defer { try? FileManager.default.removeItem(at: file) }
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1))
        let empty = try AVAudioFile(forWriting: file, settings: format.settings)
        empty.close()
        let text = try await LocalSpeech.transcribeFixture(file, realtime: false) { _ in
            XCTFail("An empty take should not produce any transcript updates")
        }
        XCTAssertEqual(text, "")
    }

    @MainActor
    func testReleaseBeforeRecognitionStartsStillDrainsOpeningWords() async throws {
        let fixture = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString).appendingPathExtension("aiff")
        defer { try? FileManager.default.removeItem(at: fixture) }
        try await makeFixture("Let's move the review to Thursday.", at: fixture)

        // No suspension between beginRecognition and stop. The main actor
        // seals the stream before the scheduled preparation task can start.
        let text = try await LocalSpeech.transcribeFixture(fixture, realtime: false) { _ in }
        let anchors = ["move", "review", "thursday"]
        let words = text.lowercased().split { !$0.isLetter }.map(String.init)
        XCTAssertEqual(words.filter(anchors.contains), anchors)
    }

    @MainActor
    func testInstalledEnglishModelStreamsACompleteTake() async throws {
        let fixture = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString).appendingPathExtension("aiff")
        defer { try? FileManager.default.removeItem(at: fixture) }
        try await makeFixture(
            "Let's move the review to Thursday at three. [[slnc 1000]] " +
            "I would like to walk down the road. [[slnc 1000]] " +
            "Tomorrow the weather will be partly cloudy.", at: fixture
        )

        var updates: [String] = []
        let result = try await LocalSpeech.transcribeFixture(fixture) { updates.append($0) }
        XCTAssertGreaterThan(Set(updates).count, 3, "Expected live partial phrases")
        XCTAssertEqual(updates.last?.trimmingCharacters(in: .whitespacesAndNewlines), result)
        let anchors = ["review", "road", "weather", "cloudy"]
        let words = result.lowercased().split { !$0.isLetter }.map(String.init)
        XCTAssertEqual(words.filter(anchors.contains), anchors, "Missing, duplicated or reordered phrases")
    }

    /// During a call the built-in mic can expose its raw array as three or
    /// more discrete channels, which AVAudioConverter turns into silence.
    @MainActor
    func testCallMicrophoneChannelsAreMixedInsteadOfSilenced() async throws {
        for (rate, channels) in [(44_100.0, 3), (48_000.0, 4), (16_000.0, 9)] {
            let layout = try XCTUnwrap(AVAudioChannelLayout(
                layoutTag: kAudioChannelLayoutTag_DiscreteInOrder | UInt32(channels)))
            let source = AVAudioFormat(standardFormatWithSampleRate: rate, channelLayout: layout)
            let float = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1))
            let integer = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000,
                                                      channels: 1, interleaved: false))
            for target in [float, integer] {
                // Any one channel may be the only live one.
                for live in 0..<channels {
                    let feed = AudioFeed()
                    let tap = feed.tap()
                    let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: source, frameCapacity: 1024))
                    buffer.frameLength = 1024
                    let data = try XCTUnwrap(buffer.floatChannelData)
                    for _ in 0..<10 {
                        for channel in 0..<channels {
                            for frame in 0..<1024 { data[channel][frame] = channel == live ? 0.5 : 0 }
                        }
                        tap(buffer, AVAudioTime(sampleTime: 0, atRate: rate))
                    }
                    feed.finish()
                    var samples: [Float] = []
                    for try await packet in try feed.inputs(from: source, to: target, level: { _ in }) {
                        let output = packet.buffer
                        XCTAssertEqual(output.format, target)
                        for frame in 0..<Int(output.frameLength) {
                            if let floats = output.floatChannelData { samples.append(floats[0][frame]) }
                            else if let ints = output.int16ChannelData { samples.append(Float(ints[0][frame]) / 32_768) }
                        }
                    }
                    XCTAssertEqual(Double(samples.count), 10_240 * 16_000 / rate, accuracy: 2)
                    guard !samples.isEmpty else { return XCTFail("No audio from \(channels) channels") }
                    XCTAssertEqual(samples[samples.count / 2], 0.5 / Float(channels), accuracy: 0.01)
                }
            }
        }
    }

    @MainActor
    func testTapOwnsSamplesAndConvertsWithoutDroppingTheTail() async throws {
        for (rate, channels) in [(48_000.0, 2), (44_100.0, 1), (24_000.0, 1), (16_000.0, 1), (8_000.0, 1)] {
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
            // Queue three seconds at the normal 48 kHz tap cadence before
            // allowing the first read, as during a cold model launch.
            let chunks = Int(ceil(3 * rate / 1024))
            for index in 0..<chunks {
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
            XCTAssertEqual(meterValues.count, chunks)
            XCTAssertTrue(meterValues.allSatisfy { (0.79...0.81).contains($0) })
            XCTAssertEqual(Double(frames), Double(chunks) * 1024 * 16_000 / rate, accuracy: 1)
        }
    }
}
