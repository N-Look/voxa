import Foundation
import Accelerate

/// Waveform-similarity overlap-add at 16 kHz. Slow a short phrase down
/// without changing the speaker's pitch. Search +/- 10 ms around each frame.
enum Tempo {
    static func stretch(_ input: [Float], factor: Double) -> [Float] {
        let hop = 320, frame = 2 * hop, radius = 160
        guard input.count > 2 * frame, factor > 1 else { return input }
        let length = Int(Double(input.count) * factor)
        var output = [Float](repeating: 0, count: length)
        output.replaceSubrange(0..<frame, with: input.prefix(frame))
        var scores = [Float](repeating: 0, count: 2 * radius + 1)
        var energy: [Double] = [0]
        energy.reserveCapacity(input.count + 1)
        var sum: Double = 0
        for x in input { sum += Double(x * x); energy.append(sum) }
        input.withUnsafeBufferPointer { source in
            output.withUnsafeMutableBufferPointer { target in
                guard let x = source.baseAddress, let y = target.baseAddress else { return }
                for start in stride(from: hop, to: length - hop, by: hop) {
                    let count = min(frame, length - start)
                    let center = min(input.count - count, Int(Double(start) / factor))
                    let low = max(0, center - radius)
                    let high = min(input.count - count, center + radius)
                    var best = center, bestScore: Float = -1
                    if count == frame {
                        vDSP_conv(x + low, 1, y + start, 1, &scores, 1, vDSP_Length(high - low + 1), vDSP_Length(hop))
                        for pos in low...high {
                            let level = Float(energy[pos + hop] - energy[pos])
                            let score = scores[pos - low] / sqrt(max(1e-9, level))
                            if score > bestScore { best = pos; bestScore = score }
                        }
                    }
                    for i in 0..<hop {
                        let weight = Float(i) / Float(hop)
                        y[start + i] += weight * (x[best + i] - y[start + i])
                    }
                    (y + start + hop).update(from: x + best + hop, count: count - hop)
                }
            }
        }
        return output
    }
}
