import AVFoundation
import Foundation
import Speech

/// Serializes access to Core ML and the local keychain. Each hold gets an
/// independent separator and speaker gate, including during rapid holds.
actor VoiceService {
    static var bundledModel: URL? { Bundle.main.url(forResource: "MyVoice", withExtension: nil) }
    static let shared = VoiceService(directory: bundledModel)
    private let directory: URL?
    private let vault: VoiceVault
    private var models: VoiceModels?

    init(directory: URL?, vault: VoiceVault = .standard) {
        self.directory = directory
        self.vault = vault
    }

    func prepare() throws {
        guard models == nil else { return }
        guard let directory else { throw VoiceError.unavailable }
        do { models = try VoiceModels(directory: directory) }
        catch { throw VoiceError.unavailable }
    }

    func unload() { models = nil }

    func restore() throws -> VoiceProfile {
        try prepare()
        return try vault.read()
    }

    func save(_ profile: VoiceProfile) throws {
        try Task.checkCancellation()
        try vault.save(profile)
    }

    func forget() throws {
        models = nil
        try vault.forget()
    }

    static let enrollmentFrames = 8 * 16_000

    func enroll(_ recording: [Float]) throws -> VoiceProfile {
        try Task.checkCancellation()
        try prepare()
        guard let models else { throw VoiceError.unavailable }
        return try models.enroll(recording)
    }

    /// Input is mono Float32 at 16 kHz. Only the result of VoiceFilter may
    /// enter the second feed. A model error never switches to the raw feed.
    func filter(inputs: some AsyncSequence<AnalyzerInput, Error> & Sendable,
                profile: VoiceProfile, output: AudioFeed) async throws {
        try prepare()
        guard let models, let format = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1)
        else { throw VoiceError.unavailable }
        let stream = try VoiceFilter(models: models, profile: profile)
        func send(_ samples: [Float]) throws {
            try Task.checkCancellation()
            guard stream.matched, !samples.isEmpty else { return }
            let count = AVAudioFrameCount(samples.count)
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count),
                  let data = buffer.floatChannelData?[0] else { throw SpeechFailure.audio }
            buffer.frameLength = count
            data.update(from: samples, count: samples.count)
            output.append(buffer)
        }
        for try await input in inputs {
            try Task.checkCancellation()
            let audio = input.buffer
            guard audio.format == format, let data = audio.floatChannelData?[0] else { throw SpeechFailure.audio }
            let packet = Array(UnsafeBufferPointer(start: data, count: Int(audio.frameLength)))
            try send(stream.push(packet))
        }
        try send(stream.push([], final: true))
        guard stream.matched else { throw VoiceError.noMatch }
        output.finish()
    }
}
