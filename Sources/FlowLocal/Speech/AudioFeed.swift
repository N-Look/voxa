import Accelerate
import AVFoundation
import Speech
import Synchronization

/// A tap's buffer can be reused as soon as its callback returns. Only owned
/// copies cross into the asynchronous reader. Overload fails the entire take
/// instead of silently omitting part of a sentence.
final class AudioFeed: Sendable {
    private enum Packet: Sendable {
        case audio(AnalyzerInput)
        case flush
    }

    private let stream: AsyncThrowingStream<Packet, Error>
    private let writer: AsyncThrowingStream<Packet, Error>.Continuation
    private let receivedAudio = Atomic(false)
    var hasAudio: Bool { receivedAudio.load(ordering: .acquiring) }

    init() {
        // Also holds the opening words while the model starts. At 48 kHz
        // and 1,024 frames/tap this covers the three-second startup deadline
        // plus the final flush. A slow reader cannot retain the whole take.
        (stream, writer) = AsyncThrowingStream.makeStream(bufferingPolicy: .bufferingOldest(160))
    }

    func tap() -> AVAudioNodeTapBlock {
        { [self] buffer, _ in
            guard buffer.frameLength > 0 else { return }
            guard let copy = AVAudioPCMBuffer(pcmFormat: buffer.format, frameCapacity: buffer.frameLength) else {
                writer.finish(throwing: SpeechFailure.audio)
                return
            }
            copy.frameLength = buffer.frameLength
            let source = UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList)
            let target = UnsafeMutableAudioBufferListPointer(copy.mutableAudioBufferList)
            for (input, output) in zip(source, target) {
                guard let from = input.mData, let to = output.mData, input.mDataByteSize >= output.mDataByteSize else {
                    writer.finish(throwing: SpeechFailure.audio)
                    return
                }
                memcpy(to, from, Int(output.mDataByteSize))
            }
            append(copy)
        }
    }

    /// Give Apple Speech an initial silent context when speech starts on
    /// the very first frame. This packet alone never counts as microphone audio.
    func primeAppleSpeech(_ format: AVAudioFormat) {
        let frames = AVAudioFrameCount(format.sampleRate * 0.35)
        guard frames > 0, let silence = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { return }
        silence.frameLength = frames
        for channel in UnsafeMutableAudioBufferListPointer(silence.mutableAudioBufferList) {
            if let data = channel.mData { memset(data, 0, Int(channel.mDataByteSize)) }
        }
        send(.audio(AnalyzerInput(buffer: silence)))
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        guard buffer.frameLength > 0 else { return }
        send(.audio(AnalyzerInput(buffer: buffer)))
        receivedAudio.store(true, ordering: .releasing)
    }

    private func send(_ packet: Packet) {
        if case .dropped = writer.yield(packet) {
            writer.finish(throwing: SpeechFailure.overrun)
        }
    }

    func finish() {
        send(.flush)
        writer.finish()
    }

    func cancel() {
        writer.finish(throwing: CancellationError())
    }

    /// Conversion and metering run when the recognizer requests a buffer,
    /// outside the audio callback. The stream has exactly one consumer.
    func inputs(
        from source: AVAudioFormat, to target: AVAudioFormat,
        level: @escaping @MainActor @Sendable (Float) -> Void
    ) throws -> some AsyncSequence<AnalyzerInput, Error> & Sendable {
        let resampler = try Resampler(from: source, to: target)
        return stream.compactMap { packet in
            try Task.checkCancellation()
            switch packet {
            case .audio(let input):
                guard input.buffer.format == source else { throw SpeechFailure.audio }
                await level(Self.level(input.buffer))
                return try resampler.convert(input)
            case .flush:
                return try resampler.convert(nil)
            }
        }
    }

    private static func level(_ buffer: AVAudioPCMBuffer) -> Float {
        guard let channels = buffer.floatChannelData, buffer.frameLength > 0 else { return 0 }
        var loudest: Float = 0
        for channel in 0..<Int(buffer.format.channelCount) {
            var rms: Float = 0
            vDSP_rmsqv(channels[channel], vDSP_Stride(buffer.stride), &rms, vDSP_Length(buffer.frameLength))
            loudest = max(loudest, rms)
        }
        return max(0, min(1, (20 * log10(max(loudest, 0.000_001)) + 60) / 50))
    }
}

/// AVAudioConverter holds state across buffers. It is confined to one
/// sequential AsyncIterator, including the final drain of the sample-rate filter.
private final class Resampler: @unchecked Sendable {
    private let converter: AVAudioConverter?
    private let mono: AVAudioFormat?

    init(from input: AVAudioFormat, to target: AVAudioFormat) throws {
        // During a call macOS can expose the built-in mic as three or more
        // discrete channels. AVAudioConverter reports success for those but
        // outputs silence, so mix them to mono before converting.
        var source = input
        if input.channelCount > 2 {
            guard let mixed = AVAudioFormat(standardFormatWithSampleRate: input.sampleRate, channels: 1) else {
                throw SpeechFailure.audio
            }
            mono = mixed
            source = mixed
        } else {
            mono = nil
        }
        if source == target {
            converter = nil
        } else {
            guard let instance = AVAudioConverter(from: source, to: target) else { throw SpeechFailure.audio }
            if source.channelCount > 1 && target.channelCount == 1 { instance.downmix = true }
            converter = instance
        }
    }

    private func mix(_ buffer: AVAudioPCMBuffer, to format: AVAudioFormat) throws -> AnalyzerInput {
        guard let channels = buffer.floatChannelData,
              let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: buffer.frameLength),
              let mixed = output.floatChannelData?[0] else { throw SpeechFailure.audio }
        output.frameLength = buffer.frameLength
        let frames = vDSP_Length(buffer.frameLength)
        var scale = 1 / Float(buffer.format.channelCount)
        vDSP_vclr(mixed, 1, frames)
        for channel in 0..<Int(buffer.format.channelCount) {
            vDSP_vsma(channels[channel], vDSP_Stride(buffer.stride), &scale, mixed, 1, mixed, 1, frames)
        }
        return AnalyzerInput(buffer: output)
    }

    func convert(_ packet: AnalyzerInput?) throws -> AnalyzerInput? {
        var input = packet
        if let packet, let mono { input = try mix(packet.buffer, to: mono) }
        guard let converter else { return input }
        let ratio = converter.outputFormat.sampleRate / converter.inputFormat.sampleRate
        let capacity = AVAudioFrameCount(ceil(Double(input?.buffer.frameLength ?? 0) * ratio)) + 512
        guard let output = AVAudioPCMBuffer(pcmFormat: converter.outputFormat, frameCapacity: capacity) else {
            throw SpeechFailure.audio
        }
        let provided = Atomic(false)
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, flag in
            guard let input else {
                flag.pointee = .endOfStream
                return nil
            }
            guard !provided.exchange(true, ordering: .relaxed) else {
                flag.pointee = .noDataNow
                return nil
            }
            flag.pointee = .haveData
            return input.buffer
        }
        guard status != .error, error == nil else { throw SpeechFailure.audio }
        return output.frameLength == 0 ? nil : AnalyzerInput(buffer: output)
    }
}
