import Accelerate
import CoreML
import Foundation

/// SpeechBrain ECAPA-TDNN. The speaker encoder checks *who* is speaking.
/// The separator alone can leave an unrelated solo voice almost unchanged.
final class SpeakerEncoder {
    private let model: MLModel
    private let basis: [Float]
    private let mel: [Float]

    init(directory: URL) throws {
        model = try VoiceTensor.model(directory, "speaker")
        // These are the two pinned, little-endian Float32 NPY 1.0 constants.
        func load(_ name: String, count: Int) throws -> [Float] {
            let data = try Data(contentsOf: directory.appending(path: name + ".npy"))
            guard data.count == 128 + count * 4, data.prefix(8) == Data([147, 78, 85, 77, 80, 89, 1, 0]),
                  data[8] == 118, data[9] == 0 else { throw VoiceError.unavailable }
            return data.dropFirst(128).withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        }
        mel = try load("mel_filterbank", count: 80 * 201)
        let window = try load("window", count: 400)
        // Fold the Hann window into a real DFT matrix so Accelerate can
        // transform all 25 ms frames together, including the Nyquist bin.
        var weights = [Float](repeating: 0, count: 402 * 400)
        for k in 0...200 {
            for t in 0..<400 {
                let phase = Double(k * t) * .pi / 200
                weights[k * 400 + t] = Float(cos(phase)) * window[t]
                weights[(k + 201) * 400 + t] = Float(sin(phase)) * window[t]
            }
        }
        basis = weights
    }

    func embedding(_ audio: [Float]) throws -> [Float] {
        guard (1_600...160_000).contains(audio.count), audio.allSatisfy(\.isFinite) else {
            throw VoiceError.processing
        }
        let frames = audio.count / 160 + 1
        var padded = Array(audio[1...200].reversed())
        padded += audio
        padded += audio.dropLast().suffix(200).reversed()
        var slices = [Float]()
        slices.reserveCapacity(frames * 400)
        for i in 0..<frames {
            let start = i * 160
            slices += padded[start..<(start + 400)]
        }
        var columns = [Float](repeating: 0, count: slices.count)
        vDSP_mtrans(slices, 1, &columns, 1, 400, vDSP_Length(frames))
        var dft = [Float](repeating: 0, count: 402 * frames)
        vDSP_mmul(basis, 1, columns, 1, &dft, 1, 402, vDSP_Length(frames), 400)
        let size = 201 * frames
        var power = [Float](repeating: 0, count: size)
        for i in 0..<size { power[i] = dft[i] * dft[i] + dft[size + i] * dft[size + i] }
        var bands = [Float](repeating: 0, count: 80 * frames)
        vDSP_mmul(mel, 1, power, 1, &bands, 1, 80, vDSP_Length(frames), 201)
        // Match training's log-power dynamic range and per-band centering.
        let floor = max(1e-10, (bands.max() ?? 0) * 1e-8)
        var features = [Float16](repeating: 0, count: bands.count)
        for b in 0..<80 {
            let range = b * frames..<(b + 1) * frames
            var sum: Float = 0
            for i in range {
                bands[i] = 10 * log10(max(floor, bands[i]))
                sum += bands[i]
            }
            let mean = sum / Float(frames)
            for i in range { features[i] = Float16(bands[i] - mean) }
        }
        let input = MLMultiArray(MLShapedArray(scalars: features, shape: [1, 80, frames]))
        let prediction = try model.prediction(from: MLDictionaryFeatureProvider(dictionary: ["mel_features": input]))
        guard let result = prediction.featureValue(for: "embedding")?.multiArrayValue,
              result.count == 192 else { throw VoiceError.processing }
        let vector = MLShapedArray<Float16>(converting: result).scalars.map(Float.init)
        let length = sqrt(vDSP.sumOfSquares(vector))
        guard length > 0, length.isFinite else { throw VoiceError.processing }
        return vector.map { $0 / length }
    }
}
