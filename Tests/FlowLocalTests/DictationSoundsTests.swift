import AVFoundation
import XCTest
@testable import FlowLocal

final class DictationSoundsTests: XCTestCase {
    private func samples(_ data: Data) -> [Float] {
        data.dropFirst(44).withUnsafeBytes { bytes in
            bytes.bindMemory(to: Int16.self).map { Float(Int16(littleEndian: $0)) / 32_768 }
        }
    }

    func testDistinctShortQuietEffectsWithSmoothEnds() throws {
        let effects = DictationSounds.Cue.allCases.map(\.audio)
        XCTAssertEqual(Set(effects).count, 3)
        for effect in effects {
            // Decode the header without preparing or starting an output device.
            let player = try AVAudioPlayer(data: effect)
            XCTAssertEqual(player.numberOfChannels, 1)
            XCTAssertEqual(player.format.sampleRate, Double(ParakeetModel.rate))
            XCTAssertTrue((0.03...0.10).contains(player.duration))
            let pcm = samples(effect)
            XCTAssertEqual(pcm.count, Int((player.duration * Double(ParakeetModel.rate)).rounded()))
            XCTAssertEqual(pcm.first, 0)
            XCTAssertEqual(pcm.last, 0)
            let peak = try XCTUnwrap(pcm.map(abs).max())
            XCTAssertTrue((0.02...0.05).contains(peak))
            XCTAssertLessThan(pcm.prefix(8).map(abs).max() ?? 1, 0.01)
            XCTAssertLessThan(pcm.suffix(80).map(abs).max() ?? 1, 0.002)
        }
    }

    func testStartRisesAndFinishFalls() {
        func crossings(_ pcm: ArraySlice<Float>) -> Int {
            zip(pcm, pcm.dropFirst()).filter { $0 <= 0 && $1 > 0 }.count
        }
        for cue in [DictationSounds.Cue.start, .finish] {
            let pcm = samples(cue.audio)
            let half = pcm.count / 2
            let early = crossings(pcm.prefix(half))
            let late = crossings(pcm.suffix(half))
            if cue == .start { XCTAssertGreaterThan(late, early) }
            else { XCTAssertLessThan(late, early) }
        }
    }

    func testSimulatedStartSoundLeakageIntoRoomNoise() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["FLOW_PARAKEET_TEST"] == "1")
        let model = try ParakeetModel(directory: ParakeetTests.directory)
        // Only the opening sound is played during capture. Model a tenfold
        // attenuation between speaker and mic over the AcousticTests noise floor.
        let wave = samples(DictationSounds.Cue.start.audio)
        for (lead, pad) in [(0, 8_000), (800, 4_000), (1_600, 8_000), (3_200, 12_800)] {
            var seed: UInt64 = 1
            let audio = (0..<(wave.count + lead + pad)).map { i -> Float in
                seed = seed &* 6_364_136_223_846_793_005 &+ 1
                let white = Float(seed >> 40) / Float(1 << 24) - 0.5
                let hum = sin(Float(i) * .pi * 120 / Float(ParakeetModel.rate))
                let spill = wave.indices.contains(i - lead) ? 0.1 * wave[i - lead] : 0
                return 0.004 * white + 0.001 * hum + spill
            }
            var stream = ParakeetStream(review: true)
            let preview = try audio.withUnsafeBufferPointer {
                try stream.append($0, preview: true, recognize: model.recognize)
            }
            XCTAssertTrue(preview?.text.isEmpty ?? true, "Unexpected preview after \(lead) frames")
            XCTAssertEqual(try stream.finish(recognize: model.recognize), "", "Sound after \(lead) frames")
        }
    }
}
