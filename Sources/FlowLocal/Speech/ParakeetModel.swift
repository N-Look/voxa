import CoreML
import Foundation

/// A local English FastConformer-TDT decoder for the pinned Core ML conversion.
/// Call from one background task at a time. No recorder, history or networking.
final class ParakeetModel {
    static let rate = 16_000
    static let capacity = 15 * rate
    static let stride = 1_280 // 8 x 10 ms mel frames
    private static let blank = 1024
    private let preprocessor: MLModel
    private let encoder: MLModel
    private let decoder: MLModel
    private let joint: MLModel
    private let vocabulary: [String]

    struct Token {
        let text: String
        let sample: Int
        let probability: Float
    }

    enum Failure: Error { case invalidModel, invalidInput }

    init(directory: URL) throws {
        let data = try Data(contentsOf: directory.appendingPathComponent("parakeet_vocab.json"))
        let entries = try JSONDecoder().decode([String: String].self, from: data)
        vocabulary = try (0..<Self.blank).map { index in
            guard let piece = entries[String(index)] else { throw Failure.invalidModel }
            return piece.replacingOccurrences(of: "▁", with: " ")
        }
        func load(_ name: String, _ units: MLComputeUnits = .cpuOnly) throws -> MLModel {
            let configuration = MLModelConfiguration()
            configuration.computeUnits = units
            let file = directory.appendingPathComponent(name + ".mlmodelc")
            return try MLModel(contentsOf: file, configuration: configuration)
        }
        preprocessor = try load("Preprocessor")
        encoder = try load("Encoder", .cpuAndNeuralEngine)
        decoder = try load("Decoder")
        joint = try load("JointDecision")
    }

    func recognize(_ samples: [Float]) throws -> [Token] {
        guard !samples.isEmpty else { return [] }
        guard samples.count <= Self.capacity else { throw Failure.invalidInput }
        try Task.checkCancellation()
        // The preprocessor masks padding with audio_length. Only real frames
        // contribute to normalization, even for a one-word hold.
        let waveform = try Self.zeros([1, NSNumber(value: Self.capacity)])
        waveform.withUnsafeMutableBufferPointer(ofType: Float.self) { buffer, _ in
            _ = buffer.update(from: samples)
        }
        let length = try Self.scalar(samples.count)
        let mel = try preprocessor.prediction(from: MLDictionaryFeatureProvider(dictionary: [
            "audio_signal": waveform, "audio_length": length
        ]))
        let encoded = try encoder.prediction(from: mel)
        let frames = try encoded.array("encoder")
        let count = try encoded.array("encoder_length")[0].intValue
        guard frames.dataType == .float32, frames.shape == [1, 1024, 188], (0...188).contains(count) else {
            throw Failure.invalidModel
        }
        return try decode(frames: frames, count: count)
    }

    private func decode(frames: MLMultiArray, count: Int) throws -> [Token] {
        let row = try Self.zeros([1, 1024, 1])
        let target = try Self.scalar(Self.blank, shape: [1, 1])
        let length = try Self.scalar(1)
        var h = try Self.zeros([2, 1, 640])
        var c = try Self.zeros([2, 1, 640])
        var prediction: MLMultiArray?
        var tokens: [Token] = []
        var frame = 0
        var repeats = 0
        while frame < count {
            try Task.checkCancellation()
            try autoreleasepool {
                // A blank advances time but preserves both the cached language
                // prediction and recurrent state. Only a real label changes them.
                if prediction == nil {
                    let next = try decoder.prediction(from: MLDictionaryFeatureProvider(dictionary: [
                        "targets": target, "target_length": length, "h_in": h, "c_in": c
                    ]))
                    prediction = try next.array("decoder")
                    h = try next.array("h_out")
                    c = try next.array("c_out")
                }
                guard let step = prediction else { throw Failure.invalidModel }
                let channelStride = frames.strides[1].intValue
                let offset = frame * frames.strides[2].intValue
                frames.withUnsafeBufferPointer(ofType: Float.self) { source in
                    row.withUnsafeMutableBufferPointer(ofType: Float.self) { dest, _ in
                        for i in 0..<1024 { dest[i] = source[offset + i * channelStride] }
                    }
                }
                let result = try joint.prediction(from: MLDictionaryFeatureProvider(dictionary: [
                    "encoder_step": row, "decoder_step": step
                ]))
                let id = try result.array("token_id")[0].intValue
                let duration = try result.array("duration")[0].intValue
                guard (0...Self.blank).contains(id), (0...4).contains(duration) else {
                    throw Failure.invalidModel
                }
                if id != Self.blank {
                    if id != 0 {
                        let probability = try result.array("token_prob")[0].floatValue
                        tokens.append(Token(text: vocabulary[id], sample: frame * Self.stride,
                                            probability: probability))
                    }
                    target[0] = NSNumber(value: id)
                    prediction = nil
                    repeats += 1
                }
                // Zero duration is valid for subwords on the same audio frame.
                // Force progress on blanks or a pathological repeated label.
                if duration > 0 || id == Self.blank || repeats >= 10 {
                    frame += max(1, duration)
                    repeats = 0
                }
            }
        }
        return tokens
    }

    private static func scalar(_ value: Int, shape: [NSNumber] = [1]) throws -> MLMultiArray {
        let result = try MLMultiArray(shape: shape, dataType: .int32)
        result[0] = NSNumber(value: value)
        return result
    }

    private static func zeros(_ shape: [NSNumber]) throws -> MLMultiArray {
        let array = try MLMultiArray(shape: shape, dataType: .float32)
        array.withUnsafeMutableBufferPointer(ofType: Float.self) { buffer, _ in
            buffer.initialize(repeating: 0)
        }
        return array
    }
}

private extension MLFeatureProvider {
    func array(_ name: String) throws -> MLMultiArray {
        guard let value = featureValue(for: name)?.multiArrayValue else {
            throw ParakeetModel.Failure.invalidModel
        }
        return value
    }
}
