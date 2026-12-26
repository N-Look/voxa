import Accelerate
import AVFoundation
import Foundation
import Speech

/// Separate actor so loading the model and running Core ML never block a
/// shortcut event. One shared set of weights, independent windows per hold.
actor ParakeetService {
    static let shared = ParakeetService()
    static var bundledModel: URL? {
        Bundle.main.url(forResource: "Parakeet", withExtension: nil)
    }
    private var model: ParakeetModel?

    func prepare(at directory: URL) throws {
        guard model == nil else { return }
        let loaded = try ParakeetModel(directory: directory)
        _ = try loaded.recognize([Float](repeating: 0, count: ParakeetModel.rate))
        model = loaded
    }

    func unload() { model = nil }

    func transcribe(
        inputs: some AsyncSequence<AnalyzerInput, Error> & Sendable,
        review: Bool = false,
        onUpdate: @escaping @MainActor @Sendable (String, String) -> Void
    ) async throws -> String {
        guard let model else { throw SpeechFailure.unavailable }
        var stream = ParakeetStream(review: review)
        var nextPreview = ContinuousClock.now
        for try await input in inputs {
            try Task.checkCancellation()
            let pcm = input.buffer
            guard let data = pcm.floatChannelData, pcm.format.channelCount == 1,
                  pcm.format.sampleRate == Double(ParakeetModel.rate) else { throw SpeechFailure.audio }
            let samples = UnsafeBufferPointer(start: data[0], count: Int(pcm.frameLength))
            if let update = try stream.append(samples, preview: .now >= nextPreview, recognize: model.recognize) {
                await onUpdate(update.text, update.settled)
                nextPreview = .now + .milliseconds(320)
            }
        }
        try Task.checkCancellation()
        return try stream.finish(recognize: model.recognize)
    }
}

/// Each encoder window spans 15 seconds. Carry audio across the boundary so
/// even a word spoken right through it has both left and right context.
struct ParakeetStream {
    typealias Recognize = ([Float]) throws -> [ParakeetModel.Token]
    static let advance = 144 * ParakeetModel.stride
    static let overlap = ParakeetModel.capacity - advance
    struct Update { let text: String, settled: String }
    struct Word: Equatable {
        var text: String
        let sample: Int
        var key: String { text.lowercased().filter { $0.isLetter || $0.isNumber } }
    }

    private(set) var samples: [Float] = []
    private var pauses = PauseDetector()
    private var newSamples = 0
    private var lastPreview = 0
    private var prefix = ""
    private var carry: [Word] = []
    private var carryLength = Self.overlap
    private var lastText = ""
    private let review: Bool

    init(review: Bool = false) { self.review = review }

    mutating func append(_ buffer: UnsafeBufferPointer<Float>, preview: Bool,
                         recognize: Recognize) throws -> Update? {
        var result: Update?
        var start = 0
        while start < buffer.count {
            let n = min(8_192, buffer.count - start, ParakeetModel.capacity - samples.count)
            samples.append(contentsOf: buffer[start..<(start + n)])
            newSamples += n
            start += n
            if let cut = pauses.split(samples) {
                let words = try decode(Array(samples.prefix(cut)), recognize)
                prefix = Self.join(prefix, words)
                carry.removeAll()
                samples.removeFirst(cut)
                pauses = PauseDetector()
                newSamples = samples.count
                lastPreview = 0
                if !prefix.isEmpty && (lastText != prefix || !words.isEmpty) {
                    lastText = prefix
                    result = Update(text: prefix, settled: prefix)
                }
                continue
            }
            guard samples.count == ParakeetModel.capacity else { continue }

            let words = try decode(samples, recognize)
            let advance = Self.pause(samples) ?? Self.advance
            carryLength = samples.count - advance
            let final = words.prefix { $0.sample < advance }
            prefix = Self.join(prefix, final)
            carry = words.dropFirst(final.count).map { Word(text: $0.text, sample: $0.sample - advance) }
            lastText = Self.join(prefix, carry)
            result = Update(text: lastText, settled: prefix)
            samples.removeFirst(advance)
            pauses = PauseDetector()
            newSamples = 0
            lastPreview = 0
        }
        if preview && newSamples - lastPreview >= 6_400 {
            lastPreview = newSamples
            let text = Self.join(prefix, try decode(samples, recognize, provisional: true))
            if !text.isEmpty && text != lastText {
                lastText = text
                result = Update(text: text, settled: prefix)
            }
        }
        return result
    }

    func finish(recognize: Recognize) throws -> String {
        guard newSamples > 0 else { return lastText }
        guard samples.count >= 1_600 else { return "" }
        // A small synthetic quiet tail gives the final phoneme right context.
        // Never extend microphone capture beyond release.
        let padding = min(3_840, ParakeetModel.capacity - samples.count)
        return Self.join(prefix, try decode(samples, recognize, padding: padding))
    }

    /// A long silence can make the model skip an earlier sentence. Finalize
    /// that audio before decoding the next sentence, without ending the hold.
    /// Leave half a second of quiet context on each side of the split.
    private struct PauseDetector {
        private var cursor = 0
        private var quiet = 0
        private var peak: Float = 0

        mutating func split(_ samples: [Float]) -> Int? {
            let block = 320 // 20 ms
            let required = ParakeetModel.rate
            return samples.withUnsafeBufferPointer { data in
                guard let start = data.baseAddress else { return nil }
                while cursor + block <= data.count {
                    var power: Float = 0
                    vDSP_measqv(start + cursor, 1, &power, vDSP_Length(block))
                    cursor += block
                    peak = max(peak, power)
                    let floor = max(1e-10, min(1e-5, peak * 0.001))
                    quiet = power < floor ? quiet + block : 0
                    if quiet >= required { return cursor - required / 2 }
                }
                return nil
            }
        }
    }

    /// A constant tone can decode as "mm-hmm". Look for a change in the
    /// envelope before adding artificial trailing silence. The threshold is
    /// relative, so quiet speech can pass without an absolute volume gate.
    static func hasVariation(_ audio: [Float]) -> Bool {
        let block = 640
        var low = Float.infinity
        var high: Float = 0
        return audio.withUnsafeBufferPointer { data in
            guard let start = data.baseAddress, data.count >= 2 * block else { return false }
            for offset in stride(from: 0, through: data.count - block, by: block) {
                var power: Float = 0
                vDSP_measqv(start + offset, 1, &power, vDSP_Length(block))
                low = min(low, power)
                high = max(high, power)
                if high > 1e-10 && high > low * 1.65 { return true }
            }
            return false
        }
    }

    private func decode(_ audio: [Float], _ recognize: Recognize, padding: Int = 0,
                        provisional: Bool = false) throws -> [Word] {
        guard Self.hasVariation(audio) else { return carry }
        let padded = padding == 0 ? audio : audio + repeatElement(Float.zero, count: padding)
        var input = padded
        let tokens: [ParakeetModel.Token]
        if audio.count < 2 * ParakeetModel.rate {
            // The first word of a brief hold can start at frame zero. Add
            // leading context in memory. This window is too short to have
            // an overlap, so its token times are not used for stitching.
            let lead = [Float](repeating: 0, count: 12_000)
            input = lead + padded
            let short = try recognize(input)
            if short.isEmpty && padding > 0 {
                input = padded
                tokens = try recognize(input)
            } else { tokens = short }
        } else {
            tokens = try recognize(padded)
        }
        let original = SpeechReview.Reading(tokens: tokens)
        let words = review && !provisional
            ? try SpeechReview.review(original, audio: input, recognize: recognize) : original.words
        return Self.stitch(previous: carry, current: words, overlap: carryLength)
    }

    /// Choose a shared word near the middle of the overlap. Timing matters:
    /// repeating a phrase is intentional unless both windows heard it together.
    static func stitch(previous: [Word], current: [Word], overlap: Int = Self.overlap) -> [Word] {
        guard !previous.isEmpty else { return current }
        guard !current.isEmpty else { return previous }
        if let last = previous.last, let first = current.first,
           first.sample - last.sample > 4 * ParakeetModel.stride { return previous + current }
        let center = overlap / 2
        var anchor: (old: Int, new: Int, cost: Int)?
        for (j, right) in current.enumerated() where right.sample < overlap {
            let key = right.key
            guard !key.isEmpty else { continue }
            for (i, left) in previous.enumerated() {
                let drift = abs(left.sample - right.sample)
                guard drift <= 4 * ParakeetModel.stride, key == left.key else { continue }
                let cost = abs(left.sample - center) + drift * 4
                if cost < (anchor?.cost ?? .max) { anchor = (i, j, cost) }
            }
        }
        if let anchor {
            return Array(previous[..<anchor.old]) + current[anchor.new...]
        }
        // A quiet gap or completely revised words may leave no shared token.
        // Keep each side of a single time boundary, never two whole windows.
        return Array(previous.prefix { $0.sample < center }) + current.drop { $0.sample < center }
    }

    private static func join(_ prefix: String, _ words: some Collection<Word>) -> String {
        guard !words.isEmpty else { return prefix }
        let tail = words.map(\.text).joined(separator: " ")
        return prefix.isEmpty ? tail : prefix + " " + tail
    }
}

extension ParakeetStream {
    // In steady speech fall back to the normal overlap. When possible,
    // start the next encoder window inside a natural pause.
    static func pause(_ samples: [Float]) -> Int? {
        let block = 320 // 20ms
        return samples.withUnsafeBufferPointer { audio in
            guard let start = audio.baseAddress, audio.count == ParakeetModel.capacity else { return nil }
            var mean: Float = 0
            vDSP_measqv(start, 1, &mean, vDSP_Length(audio.count))
            guard mean > 1e-10 else { return nil }
            var lowest = mean * 0.025, center: Int?
            var run = 0
            for frame in 490..<656 {
                var energy: Float = 0
                vDSP_measqv(start + frame * block, 1, &energy, vDSP_Length(block))
                if energy < mean * 0.025 {
                    run += 1
                    if run >= 12 {
                        var candidate: Float = 0
                        let offset = (frame - 11) * block
                        vDSP_measqv(start + offset, 1, &candidate, vDSP_Length(12 * block))
                        if candidate < lowest {
                            center = offset + 6 * block
                            lowest = candidate
                        }
                    }
                } else {
                    run = 0
                }
            }
            return center
        }
    }
}
