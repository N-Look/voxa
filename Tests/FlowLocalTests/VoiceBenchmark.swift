import Accelerate
import AVFoundation
import XCTest
@testable import FlowLocal

/// Opt-in comparison on public LibriSpeech clips. No microphones, input
/// monitoring, profile files, source audio or transcripts in the test log.
final class VoiceBenchmark: XCTestCase {
    func testPublicSpeakers() throws {
        let env = ProcessInfo.processInfo.environment
        guard let folder = env["FLOW_SPEAKER_BENCHMARK"] else { throw XCTSkip("Opt-in public speech mixtures") }
        let root = URL(filePath: folder)
        let lines = try String(contentsOf: root.appending(path: "references.tsv"), encoding: .utf8).split(separator: "\n")
        let grouped = Dictionary(grouping: lines) { String($0.prefix(while: { $0 != "-" })) }
        let ids = grouped.keys.sorted()
        guard ids.count >= 4, grouped.values.allSatisfy({ $0.count >= 12 }) else {
            return XCTFail("Prepare at least 12 clips per speaker")
        }
        func clip(_ index: Int, _ k: Int) throws -> ([Float], [String]) {
            let row = grouped[ids[index % ids.count]]![k].split(separator: "\t", maxSplits: 1)
            let file = try AVAudioFile(forReading: root.appending(path: String(row[0]) + ".flac"))
            let format = file.processingFormat
            guard format.sampleRate == 16_000, format.channelCount == 1 else { throw SpeechFailure.audio }
            let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(file.length)))
            try file.read(into: buffer)
            let a = Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
            let gain = 0.06 / max(0.001, sqrt(vDSP.sumOfSquares(a) / Float(a.count)))
            return (a.map { $0 * gain }, RecognitionBenchmark.words(String(row[1])))
        }
        let models = try VoiceModels(directory: VoiceTests.models)
        let recognizer = try ParakeetModel(directory: ParakeetTests.directory)
        func score(_ samples: [Float], _ reference: [String]) throws -> Int {
            var stream = ParakeetStream(review: env["FLOW_REVIEW_TEST"] == "1")
            _ = try samples.withUnsafeBufferPointer {
                try stream.append($0, preview: false, recognize: recognizer.recognize)
            }
            let raw = try stream.finish(recognize: recognizer.recognize)
            return RecognitionBenchmark.distance(reference, RecognitionBenchmark.words(raw))
        }
        let shortRuns = Int(env["FLOW_SHORT_RUNS"] ?? "1") ?? 1
        var enrolled = 0, matches = 0, falseMatches = 0, mixed = 0
        var shortOwn = 0, shortOther = 0, shortCount = 0
        var referenceCount = 0, errors = Array(repeating: 0, count: 4)
        for i in ids.indices {
            try autoreleasepool {
                var example: [Float] = []
                for k in 0..<4 where example.count < 128_000 { example += try clip(i, k).0 }
                guard let profile = try? models.enroll(Array(example.prefix(128_000))) else { return }
                enrolled += 1
                func filter(_ x: [Float]) throws -> ([Float], Bool) {
                    let take = try VoiceFilter(models: models, profile: profile)
                    var output: [Float] = []
                    for start in stride(from: 0, to: x.count, by: 1_024) {
                        output += try take.push(Array(x[start..<min(start + 1_024, x.count)]))
                    }
                    output += try take.push([], final: true)
                    XCTAssertEqual(output.count, x.count)
                    return (output, take.matched)
                }
                let (own, expected) = try clip(i, 5)
                var other = try clip(i + 2, 5).0
                while other.count < own.count { other += other }
                other = Array(other.prefix(own.count))
                let mixture = zip(own, other).map { $0 + 0.6 * $1 }
                let clean = try filter(own)
                let background = try filter(other)
                let isolated = try filter(mixture)
                if clean.1 { matches += 1 }
                if background.1 { falseMatches += 1 }
                if isolated.1 { mixed += 1 }
                referenceCount += expected.count
                for (variant, signal) in [own, clean.0, mixture, isolated.0].enumerated() {
                    errors[variant] += try score(signal, expected)
                }
                for j in 0..<min(8, shortRuns) {
                    let a = try clip(i, 4 + j).0
                    let b = try clip(i + 2 + 4 * j, 4 + j).0
                    guard a.count >= 15_000, b.count >= 15_000 else { continue }
                    shortCount += 1
                    if try filter(Array(a.prefix(15_000))).1 { shortOwn += 1 }
                    if try filter(Array(b.prefix(15_000))).1 { shortOther += 1 }
                }
            }
        }
        print("VOICE speakers=\(ids.count) enrolled=\(enrolled) accepted=\(matches) wrong=\(falseMatches) mixed=\(mixed)")
        print("VOICE words=\(referenceCount) clean=\(errors[0]) filteredClean=\(errors[1]) overlap=\(errors[2]) filteredOverlap=\(errors[3])")
        print("VOICE short=\(shortCount) accepted=\(shortOwn) wrong=\(shortOther)")
        XCTAssertEqual(enrolled, ids.count)
        XCTAssertGreaterThanOrEqual(matches, enrolled * 9 / 10)
        XCTAssertLessThan(errors[3], errors[2])
    }
}
