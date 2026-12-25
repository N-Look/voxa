import AVFoundation
import XCTest
@testable import FlowLocal

/// Controlled audio only. These checks never open an input device.
final class AcousticTests: XCTestCase {
    private let rate = ParakeetModel.rate
    private func synthesize(_ file: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        process.arguments = ["-o", file.path, "--data-format=LEI16@16000", "-v", "Samantha",
                             "Please move the review to Thursday at three."]
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
    }

    private func score(_ audio: [Float], with model: ParakeetModel) throws -> [String] {
        var stream = ParakeetStream()
        try audio.withUnsafeBufferPointer { samples in
            for start in stride(from: 0, to: samples.count, by: 512) {
                let end = min(start + 512, samples.count)
                _ = try stream.append(.init(rebasing: samples[start..<end]), preview: false,
                                      recognize: model.recognize)
            }
        }
        let result = try stream.finish(recognize: model.recognize)
        return RecognitionBenchmark.words(result).map { $0 == "3" ? "three" : $0 }
    }

    func testQuietSpeechRoomNoiseAndNonSpeech() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["FLOW_PARAKEET_TEST"] == "1")
        let model = try ParakeetModel(directory: ParakeetTests.directory)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
        defer { try? FileManager.default.removeItem(at: file) }
        try synthesize(file)
        let source = try AVAudioFile(forReading: file)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: source.processingFormat,
                                                   frameCapacity: AVAudioFrameCount(source.length)))
        try source.read(into: buffer)
        let pcm = try XCTUnwrap(buffer.floatChannelData)[0]
        let speech = Array(UnsafeBufferPointer(start: pcm, count: Int(buffer.frameLength)))
        let expected = ["please", "move", "the", "review", "to", "thursday", "at", "three"]
        var seed: UInt64 = 1
        var room: [Float] = []
        for sample in 0..<(rate * 3 + speech.count) {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1
            let white = Float(seed >> 40) / Float(1 << 24) - 0.5
            let hum = sin(Float(sample) * .pi * 120 / Float(rate))
            room.append(0.004 * white + 0.001 * hum)
        }
        XCTAssertTrue(try score(room, with: model).isEmpty, "A fan or steady hiss must not produce a word")
        var clicks = room
        for i in [rate, rate * 2, rate * 2 + 4_800] {
            for j in 0..<160 { clicks[i + j] += 0.1 * sin(Float(j) * 1.8) * exp(-Float(j) / 50) }
        }
        XCTAssertTrue(try score(clicks, with: model).isEmpty, "Short clicks must not produce a word")
        XCTAssertEqual(try score(speech.map { $0 * 0.01 }, with: model), expected)
        for index in speech.indices { room[rate + index] += speech[index] }
        XCTAssertEqual(try score(room, with: model), expected)
    }

    @MainActor
    func testTenWarmStartsAndReleases() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["FLOW_LATENCY_TEST"] == "1")
        try await ParakeetService.shared.prepare(at: ParakeetTests.directory)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
        defer { try? FileManager.default.removeItem(at: file) }
        try synthesize(file)
        var preview: [Duration] = [], final: [Duration] = []
        let display = TranscriptView()
        for _ in 0..<10 {
            display.clear()
            let start = ContinuousClock.now
            var first: Duration?, release = start
            let result = try await LocalSpeech.transcribeFixture(file, engine: .parakeet,
                onRelease: { release = .now }) { text in
                    display.update(text: text, settled: "", width: 440)
                    if !display.isHidden { first = first ?? start.duration(to: .now) }
                }
            final.append(release.duration(to: .now))
            preview.append(try XCTUnwrap(first))
            XCTAssertEqual(RecognitionBenchmark.words(result).map { $0 == "3" ? "three" : $0 },
                           ["please", "move", "the", "review", "to", "thursday", "at", "three"])
        }
        preview.sort()
        final.sort()
        let midPreview = (preview[4] + preview[5]) / 2
        let midFinal = (final[4] + final[5]) / 2
        print("WARM firstMedian=\(midPreview) firstMax=\(preview[9]) releaseMedian=\(midFinal) releaseMax=\(final[9])")
        XCTAssertLessThan(midPreview, .seconds(1))
        XCTAssertLessThan(midFinal, .milliseconds(500))
    }
}
