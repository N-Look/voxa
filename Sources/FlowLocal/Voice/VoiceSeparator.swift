import Accelerate
import CoreML
import Foundation

enum VoiceError: LocalizedError {
    case unavailable, invalidProfile, setup, processing, noMatch, storage

    var errorDescription: String? {
        switch self {
        case .unavailable: "Voice models are missing. Use a build with My Voice or turn filtering off."
        case .invalidProfile: "Set up My Voice again or turn it off in Settings."
        case .setup: "Read the whole sentence in a quiet room, close to your microphone."
        case .processing: "My Voice couldn’t filter this recording. Please try again."
        case .noMatch: "My Voice didn’t hear a match. Try again closer to the mic."
        case .storage: "Couldn’t access the voice profile. Check your Mac’s keychain and try again."
        }
    }
}

enum VoiceTensor {
    static func input(_ samples: [Float], _ shape: [Int]) -> MLMultiArray {
        MLMultiArray(MLShapedArray(scalars: samples, shape: shape))
    }

    static func output(_ features: MLFeatureProvider, _ name: String, _ shape: [Int]) throws -> MLMultiArray {
        guard let values = features.featureValue(for: name)?.multiArrayValue,
              values.shape.map(\.intValue) == shape, values.dataType == .float32 else {
            throw VoiceError.processing
        }
        return values
    }

    static func floats(_ values: MLMultiArray) throws -> [Float] {
        let array = MLShapedArray<Float>(converting: values).scalars
        guard array.allSatisfy(\.isFinite) else { throw VoiceError.processing }
        return array
    }

    static func model(_ directory: URL, _ name: String, units: MLComputeUnits = .cpuOnly) throws -> MLModel {
        let config = MLModelConfiguration()
        config.computeUnits = units
        return try MLModel(contentsOf: directory.appending(path: name + ".mlmodelc"), configuration: config)
    }
}

struct VoiceReference: Sendable {
    let magnitude: [Float]
    let context: [Float]

    init(magnitude: [Float], context: [Float]) {
        self.magnitude = magnitude
        self.context = context
    }

    init(directory: URL, sample: [Float]) throws {
        guard sample.count == 48_000 else { throw VoiceError.setup }
        let encoder = try VoiceTensor.model(directory, "VoxLockEnroll")
        let inputs = try MLDictionaryFeatureProvider(dictionary: [
            "enroll": VoiceTensor.input(sample, [1, 48_000])
        ])
        let output = try encoder.prediction(from: inputs)
        magnitude = try VoiceTensor.floats(VoiceTensor.output(output, "enroll_mag", [1, 257, 376]))
        context = try VoiceTensor.floats(VoiceTensor.output(output, "context", [1, 512, 298]))
    }
}

/// One streaming VoxLock instance per hold. The LSTM state and synthesis
/// overlap survive each 800 ms block, but never cross the next key press.
final class VoiceSeparator {
    private let model: MLModel
    private let magnitude: MLMultiArray
    private let context: MLMultiArray
    private var h: MLMultiArray
    private var c: MLMultiArray
    private static let state = [6, 32, 256]
    static let hop = 12_800
    private static let overlap = 384
    private static let block = hop + overlap
    private static let window: [Float] = (0..<512).map { i in
        let value = 0.5 - 0.5 * cos(Double(i) * .pi / 256)
        return Float(value * value)
    }
    private var sum = [Float](repeating: 0, count: overlap)
    private var weight = [Float](repeating: 0, count: overlap)
    private var leading = 256
    private var buffer: [Float] = []

    init(model: MLModel, reference: VoiceReference) throws {
        self.model = model
        guard reference.magnitude.count == 257 * 376, reference.context.count == 512 * 298 else {
            throw VoiceError.invalidProfile
        }
        magnitude = VoiceTensor.input(reference.magnitude, [1, 257, 376])
        context = VoiceTensor.input(reference.context, [1, 512, 298])
        let zero = [Float](repeating: 0, count: 6 * 32 * 256)
        h = VoiceTensor.input(zero, Self.state)
        c = VoiceTensor.input(zero, Self.state)
    }

    func push(_ input: [Float], final: Bool = false) throws -> [Float] {
        buffer += input
        if leading > 0 {
            guard buffer.count > leading else { return final ? buffer.map { _ in 0 } : [] }
            guard final || buffer.count >= Self.block - leading else { return [] }
            buffer.insert(contentsOf: buffer[1...leading].reversed(), at: 0)
        }
        var result: [Float] = []
        while buffer.count >= Self.block || final && buffer.count > leading {
            let count = min(Self.hop, buffer.count)
            var input = Array(buffer.prefix(Self.block))
            if input.count < Self.block {
                let tail = input.dropLast().suffix(256).reversed()
                input += tail.prefix(Self.block - input.count)
                input += repeatElement(0, count: Self.block - input.count)
            }
            let frames = try predict(input)
            result += synthesize(frames)[leading..<count]
            leading = 0
            buffer.removeFirst(count)
        }
        return result
    }

    private func predict(_ input: [Float]) throws -> [Float] {
        try autoreleasepool {
            let features = try MLDictionaryFeatureProvider(dictionary: [
                "wav": VoiceTensor.input(input, [1, Self.block]), "enroll_mag": magnitude,
                "context": context, "h": h, "c": c
            ])
            let output = try model.prediction(from: features)
            h = try VoiceTensor.output(output, "h_out", Self.state)
            c = try VoiceTensor.output(output, "c_out", Self.state)
            return try VoiceTensor.floats(VoiceTensor.output(output, "frames", [1, 100, 512]))
        }
    }

    private func synthesize(_ frames: [Float]) -> [Float] {
        var audio = sum + [Float](repeating: 0, count: Self.hop)
        var gain = weight + [Float](repeating: 0, count: Self.hop)
        for i in 0..<100 {
            for j in 0..<512 {
                audio[i * 128 + j] += frames[i * 512 + j]
                gain[i * 128 + j] += Self.window[j]
            }
        }
        sum = Array(audio.suffix(Self.overlap))
        weight = Array(gain.suffix(Self.overlap))
        // Synthesis already includes the Hann window. Normalize the sum of
        // overlapping squared windows and restore the network's output scale.
        return (0..<Self.hop).map { gain[$0] > 1e-8 ? -0.5 * audio[$0] / gain[$0] : 0 }
    }
}
