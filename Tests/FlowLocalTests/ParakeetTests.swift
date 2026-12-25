import AVFoundation
import XCTest
@testable import FlowLocal

final class ParakeetTests: XCTestCase {
    static var directory: URL {
        URL(filePath: ProcessInfo.processInfo.environment["FLOW_PARAKEET_MODEL_DIR"] ?? ".build/Models/Parakeet")
    }

    func testEnglishDecoderOnShortHoldAndSilence() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["FLOW_PARAKEET_TEST"] == "1")
        let model = try ParakeetModel(directory: Self.directory)
        XCTAssertTrue(try model.recognize([]).isEmpty)
        XCTAssertThrowsError(try model.recognize([Float](repeating: 0, count: ParakeetModel.capacity + 1)))
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
        defer { try? FileManager.default.removeItem(at: file) }
        let say = Process()
        say.executableURL = URL(filePath: "/usr/bin/say")
        say.arguments = ["-v", "Samantha", "-o", file.path, "--data-format=LEI16@16000",
                         "Please move the review to Tuesday, actually no, Thursday at three."]
        try say.run()
        say.waitUntilExit()
        XCTAssertEqual(say.terminationStatus, 0)

        let audio = try AVAudioFile(forReading: file)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: audio.processingFormat,
                                                    frameCapacity: AVAudioFrameCount(audio.length)))
        try audio.read(into: buffer)
        let data = try XCTUnwrap(buffer.floatChannelData)
        let tokens = try model.recognize(Array(UnsafeBufferPointer(start: data[0], count: Int(buffer.frameLength))))
        let words = RecognitionBenchmark.words(tokens.map(\.text).joined())
        let anchors = ["please", "review", "tuesday", "actually", "no", "thursday"]
        XCTAssertEqual(words.filter(anchors.contains), anchors)
        XCTAssertEqual(tokens.map(\.sample), tokens.map(\.sample).sorted())
        XCTAssertTrue(try model.recognize([Float](repeating: 0, count: 32_000)).isEmpty)
    }
}
