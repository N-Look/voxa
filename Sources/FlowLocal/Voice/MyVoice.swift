import Accelerate
import CoreML
import Foundation

/// Non-audio reference features. They still contain sensitive information
/// about the speaker and the setup phrase, and are encrypted before storage.
struct VoiceProfile: Sendable {
    let reference: VoiceReference
    let signature: [Float]

    func validate() throws {
        guard reference.magnitude.count == 257 * 376, reference.context.count == 512 * 298,
              signature.count == 192, (0.999...1.001).contains(vDSP.sumOfSquares(signature)),
              reference.magnitude.allSatisfy(\.isFinite), reference.context.allSatisfy(\.isFinite) else {
            throw VoiceError.invalidProfile
        }
    }
}

/// All model calls run on the voice service, away from the microphone callback.
final class VoiceModels {
    let directory: URL
    let separator: MLModel
    let encoder: SpeakerEncoder

    init(directory: URL) throws {
        self.directory = directory
        separator = try VoiceTensor.model(directory, "VoxLockChunk")
        encoder = try SpeakerEncoder(directory: directory.appending(path: "chirp-speaker-v2"))
    }

    func enroll(_ audio: [Float]) throws -> VoiceProfile {
        let clean = try Self.enrollmentSample(audio)
        let split = clean.count / 2
        let first = try encoder.embedding(Array(clean.prefix(split)))
        let second = try encoder.embedding(Array(clean.dropFirst(split)))
        guard vDSP.dot(first, second) >= 0.20 else { throw VoiceError.setup }
        let full = try encoder.embedding(clean)
        let blend = full.indices.map { full[$0] + 0.5 * (first[$0] + second[$0]) }
        let scale = sqrt(vDSP.sumOfSquares(blend))
        let signature = blend.map { $0 / scale }
        let sample = Self.strongestThreeSeconds(clean)
        let reference = try VoiceReference(directory: directory, sample: sample)
        let result = VoiceProfile(reference: reference, signature: signature)
        try result.validate()
        return result
    }

    /// Discard idle time at both ends and reject silence, constant background,
    /// very brief speech and severe clipping instead of saving a bad reference.
    static func enrollmentSample(_ input: [Float]) throws -> [Float] {
        guard (64_000...160_000).contains(input.count), input.allSatisfy(\.isFinite),
              input.lazy.filter({ abs($0) >= 0.995 }).count < input.count / 100 else { throw VoiceError.setup }
        let block = 320
        let levels = stride(from: 0, through: input.count - block, by: block).map { i in
            sqrt(vDSP.sumOfSquares(input[i..<i + block]) / Float(block))
        }
        let sorted = levels.sorted()
        let soft = sorted[sorted.count / 10], loud = sorted[sorted.count * 9 / 10]
        let threshold = max(0.0003, loud * 0.12, soft * 1.8)
        guard loud > 0.001, loud > soft * 2.5, levels.filter({ $0 > threshold }).count >= 120,
              let start = levels.firstIndex(where: { $0 > threshold }),
              let end = levels.lastIndex(where: { $0 > threshold }), end - start >= 180 else { throw VoiceError.setup }
        let slice = Array(input[(start * block)..<((end + 1) * block)])
        let gain = 0.06 / sqrt(vDSP.sumOfSquares(slice) / Float(slice.count))
        return slice.map { max(-1, min(1, $0 * gain)) }
    }

    static func strongestThreeSeconds(_ input: [Float]) -> [Float] {
        let block = 160
        var best = 0, start = 0
        var power = vDSP.sumOfSquares(input.prefix(48_000))
        var high = power
        while start + 48_000 + block <= input.count {
            power -= vDSP.sumOfSquares(input[start..<start + block])
            start += block
            power += vDSP.sumOfSquares(input[start + 48_000 - block..<start + 48_000])
            if power > high { high = power; best = start }
        }
        return Array(input[best..<best + 48_000])
    }
}

/// Process one hold. Audio is separated before verification, so two people
/// talking over each other aren't compared to a single-speaker profile.
/// A doubtful opening is held briefly, never sent speculatively to ASR.
final class VoiceFilter {
    private let separator: VoiceSeparator
    private let encoder: SpeakerEncoder
    private let signature: [Float]
    private var original: [Float] = []
    private var pending: [Float] = []
    private var comparison: [Float] = []
    private var processedSamples = 0
    private var history: [Float] = []
    private var peakPower: Float = 0
    private var quietFrames = 0
    private var firstBlock = true
    private(set) var matched = false
    private(set) var finished = false

    init(models: VoiceModels, profile: VoiceProfile) throws {
        try profile.validate()
        separator = try VoiceSeparator(model: models.separator, reference: profile.reference)
        encoder = models.encoder
        signature = profile.signature
    }

    func push(_ samples: [Float], final: Bool = false) throws -> [Float] {
        guard !finished, samples.allSatisfy(\.isFinite) else { throw VoiceError.processing }
        original += samples
        let filtered = try separator.push(samples, final: final)
        var result: [Float] = []
        var offset = 0
        while offset < filtered.count {
            try Task.checkCancellation()
            let count = min(VoiceSeparator.hop - (firstBlock ? 256 : 0), filtered.count - offset)
            firstBlock = false
            let slice = Array(filtered[offset..<offset + count])
            let newUtterance = beginsAfterPause(original.prefix(count))
            if newUtterance {
                result += try finishPhrase()
                history.removeAll()
            }
            processedSamples += count
            let raw = Array(original.prefix(count))
            original.removeFirst(count)
            result += try check(slice, raw: raw, final: final && offset + count == filtered.count)
            offset += count
        }
        if final {
            finished = true
            result += rejectPending()
            guard original.isEmpty else { throw VoiceError.processing }
        }
        return result
    }

    /// Invalidate the previous match at a pause, including one split across
    /// two model windows. Silence must not give a new speaker prior credit.
    private func beginsAfterPause(_ input: ArraySlice<Float>) -> Bool {
        var reset = false
        let frame = 320
        for start in stride(from: input.startIndex, to: input.endIndex, by: frame) {
            let chunk = input[start..<min(start + frame, input.endIndex)]
            let power = vDSP.sumOfSquares(chunk) / Float(chunk.count)
            peakPower = max(power, peakPower * 0.98)
            if power < max(1e-9, peakPower * 0.0008) {
                quietFrames += chunk.count
            } else {
                if quietFrames >= 6_400 { reset = true }
                quietFrames = 0
            }
        }
        return reset
    }

    private func similarity(_ samples: [Float]) throws -> Float {
        guard samples.count >= 3_200 else { return 0 }
        return try vDSP.dot(encoder.embedding(samples), signature)
    }

    private func check(_ audio: [Float], raw: [Float], final: Bool) throws -> [Float] {
        let energy = vDSP.sumOfSquares(audio)
        let inputEnergy = vDSP.sumOfSquares(raw)
        // Strong attenuation means the separator heard the background. An
        // amplitude-normalizing ASR could otherwise amplify faint residue.
        guard energy > Float(audio.count) * 1e-9, energy > 0.006 * inputEnergy else {
            let remaining = try finishPhrase()
            history.removeAll()
            return remaining + [Float](repeating: 0, count: audio.count)
        }
        pending += audio
        comparison += raw
        let hop = VoiceSeparator.hop
        let score = try similarity(pending)
        let threshold: Float = pending.count < 16_000 ? 0.43 : (pending.count < 32_000 ? 0.35 : 0.32)
        if score >= threshold { return acceptPending() }
        if !history.isEmpty {
            // A short ending may contain only the end of a word. Use prior
            // verified context within this continuous utterance only.
            let trailing = final && pending.count < 6_400
            let combined = try similarity(history + pending)
            if (score >= 0.10 || trailing) && combined >= 0.31 { return acceptPending() }
        }
        if final { return try finishPhrase() }
        if pending.count >= hop * 3 - 256 {
            history.removeAll()
            comparison.removeFirst(hop)
            pending.removeFirst(hop)
            return [Float](repeating: 0, count: hop)
        }
        return []
    }

    /// A short reply may end before the normal verification window fills.
    /// Require a strong foreground signal and corroborate it with a second
    /// embedding taken before separation. Only separated audio can be emitted.
    private func finishPhrase() throws -> [Float] {
        guard processedSamples <= 22_400 || !history.isEmpty,
              pending.count >= 3_200,
              vDSP.sumOfSquares(pending) > 0.04 * vDSP.sumOfSquares(comparison) else { return rejectPending() }
        let filtered = try similarity(pending)
        let input = try similarity(comparison)
        if filtered >= 0.20, (filtered + input) * 0.5 >= 0.30 { return acceptPending() }
        return rejectPending()
    }

    private func acceptPending() -> [Float] {
        matched = true
        history = Array((history + pending).suffix(VoiceSeparator.hop * 2))
        defer { pending = []; comparison = [] }
        return pending
    }

    private func rejectPending() -> [Float] {
        defer { pending = []; comparison = [] }
        return [Float](repeating: 0, count: pending.count)
    }
}
