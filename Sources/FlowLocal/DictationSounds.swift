import AVFoundation

/// Feed brief in-memory effects to a separate output player. In particular,
/// neither opening an output device nor an output error may delay capture.
@MainActor
final class DictationSounds {
    private let output = Output()
    private var request: Task<Void, Never>?

    func play(_ cue: Cue) { schedule(cue) }
    func stop() { schedule(nil) }

    private func schedule(_ cue: Cue?) {
        request?.cancel()
        request = Task { [output] in await output.replace(with: cue) }
    }

    private actor Output {
        private var player: AVAudioPlayer?

        func replace(with cue: Cue?) {
            guard !Task.isCancelled else { return }
            player?.stop()
            player = nil
            guard let cue, let next = try? AVAudioPlayer(data: cue.audio),
                  !Task.isCancelled, next.play() else { return }
            player = next
        }
    }

    enum Cue: CaseIterable, Sendable {
        case start, finish, cancel

        /// Short, low-level sweeps with soft edges. Keep the opening cue
        /// particularly short to limit bleed into the microphone.
        var audio: Data {
            let (from, to, milliseconds, gain): (Double, Double, Int, Double) = switch self {
            case .start: (670, 1_290, 36, 1_000)
            case .finish: (880, 430, 60, 1_350)
            case .cancel: (420, 275, 48, 1_250)
            }
            let rate = 16_000
            let count = rate * milliseconds / 1_000
            let size = UInt32(count * 2)

            // Mono, 16-bit PCM WAV. Playback respects the system output level.
            var data = Data(capacity: 44 + Int(size))
            func append<T: FixedWidthInteger>(_ value: T) {
                withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
            }
            data.append(contentsOf: "RIFF".utf8)
            append(36 + size)
            data.append(contentsOf: "WAVEfmt ".utf8)
            append(UInt32(16))
            append(UInt16(1)) // PCM
            append(UInt16(1)) // channels
            append(UInt32(rate))
            append(UInt32(rate * 2))
            append(UInt16(2)) // bytes per frame
            append(UInt16(16)) // bits per sample
            data.append(contentsOf: "data".utf8)
            append(size)
            for index in 0..<count {
                let t = Double(index) / Double(rate)
                let progress = Double(index) / Double(count - 1)
                let phase = 2 * Double.pi * t * (from + (to - from) * progress / 2)
                let attack = sin(min(1, t / 0.004) * .pi / 2)
                let envelope = attack * (1 - progress) * (1 - progress)
                let wave = sin(phase) + 0.1 * sin(2 * phase)
                append(Int16(gain * envelope * wave))
            }
            return data
        }
    }
}
