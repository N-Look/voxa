import AVFoundation
import Foundation
import Speech

enum SpeechEngine: String, Sendable {
    case analyzer, legacy, parakeet

    var label: String {
        switch self {
        case .analyzer: "Apple Speech"
        case .legacy: "Apple Dictation"
        case .parakeet: "Parakeet v2"
        }
    }
}

enum SpeechFailure: LocalizedError {
    case unavailable, microphone, missingInput, audio, overrun, interrupted, timeout

    var errorDescription: String? {
        switch self {
        case .unavailable: "On-device English recognition is unavailable."
        case .microphone: "Check microphone access and the selected input device."
        case .missingInput: "Selected microphone unavailable. Choose another input in Voxa."
        case .audio: "The microphone or audio format changed."
        case .overrun: "Dictation fell behind. Check the available text."
        case .interrupted: "Local speech recognition stopped unexpectedly."
        case .timeout: "Recognition timed out. Check the available text."
        }
    }
}

/// A single press and release. Capture, callbacks and completion are all
/// serialized on the main actor. The analyzer consumes the audio independently.
@MainActor
final class LocalSpeech {
    enum MicrophoneEvent { case opened, stopped, cancelled }
    var onMicrophone: ((MicrophoneEvent) -> Void)?
    private static let english = Locale(identifier: "en_CA")
    private enum Phase { case idle, listening, released, finishing, closed }

    private let engine: SpeechEngine
    private let microphoneUID: String
    private let review: Bool
    private let feed = AudioFeed()
    private var phase = Phase.idle
    private let capture = MicrophoneCapture()
    private let voice: VoiceProfile?
    private let voiceService: VoiceService
    private var filtering: Task<Void, Never>?
    private var verified: AudioFeed?
    private var analyzer: SpeechAnalyzer?
    private var recognizer: SFSpeechRecognizer?
    private var recognition: SFSpeechRecognitionTask?
    private var preparation: Task<Void, Never>?
    private var reader: Task<Void, Never>?
    private var deadline: Task<Void, Never>?
    private var pendingStop: CheckedContinuation<String, Error>?
    private var onText: ((String) -> Void)?
    private var onLevel: ((Float) -> Void)?
    private var onFailure: ((String) -> Void)?
    private(set) var settledText = ""

    init(engine: SpeechEngine, microphoneUID: String = "", review: Bool = false,
         voice: VoiceProfile? = nil, voiceService: VoiceService = .shared) {
        self.engine = engine
        self.microphoneUID = microphoneUID
        self.review = review
        self.voice = voice
        self.voiceService = voiceService
    }

    /// On some systems AssetInventory reports "supported" even when shared
    /// English assets can already transcribe. Probe preparation without ever
    /// requesting an installation, reserving a locale or accessing the mic.
    static func availableEngine() async -> SpeechEngine? {
        if let (module, format) = await installedModule() {
            let probe = SpeechAnalyzer(modules: [module])
            do {
                try await probe.prepareToAnalyze(in: format)
                await probe.cancelAndFinishNow()
                return .analyzer
            } catch {
                await probe.cancelAndFinishNow()
            }
        }
        return SFSpeechRecognizer(locale: english)?.supportsOnDeviceRecognition == true ? .legacy : nil
    }

    private static func installedModule() async -> (SpeechTranscriber, AVAudioFormat)? {
        guard SpeechTranscriber.isAvailable,
              let locale = await SpeechTranscriber.supportedLocale(equivalentTo: english),
              await SpeechTranscriber.installedLocales.contains(locale) else { return nil }
        let module = SpeechTranscriber(locale: locale, preset: .progressiveTranscription)
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module]) else {
            return nil
        }
        return (module, format)
    }

    func start(
        onText: @escaping (String) -> Void,
        onLevel: @escaping (Float) -> Void,
        onFailure: @escaping (String) -> Void
    ) async throws {
        try Task.checkCancellation()
        guard phase == .idle else { throw CancellationError() }
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else { throw SpeechFailure.microphone }
        if engine == .legacy, SFSpeechRecognizer.authorizationStatus() != .authorized {
            throw SpeechFailure.unavailable
        }
        self.onText = onText
        self.onLevel = onLevel
        self.onFailure = onFailure
        do {
            let format = try capture.start(uid: microphoneUID, feed: feed,
                                           prime: engine == .analyzer && voice == nil) { [weak self] in
                guard self?.phase == .listening else { return }
                self?.fail(SpeechFailure.audio)
            }
            beginRecognition(source: format)
            onMicrophone?(.opened)
        } catch {
            cancel()
            throw error
        }
    }

    /// Opening the microphone is the only synchronous part of a press.
    /// The feed buffers audio even if release precedes model initialization.
    private func beginRecognition(source: AVAudioFormat) {
        phase = .listening
        armDeadline()
        preparation = Task { [weak self] in
            guard let self, self.phase != .closed else { return }
            do {
                try await self.prepare(source: source)
                if self.phase == .listening { self.deadline?.cancel() }
            } catch { self.fail(error) }
        }
    }

    private func armDeadline(after timeout: Duration = .seconds(3)) {
        deadline?.cancel()
        deadline = Task { [weak self] in
            do { try await Task.sleep(for: timeout) } catch { return }
            guard !Task.isCancelled else { return }
            self?.fail(SpeechFailure.timeout)
        }
    }

    private func prepare(source: AVAudioFormat) async throws {
        var format = source
        var destination = feed
        if let voice {
            guard let mono = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1) else {
                throw SpeechFailure.audio
            }
            let output = AudioFeed()
            verified = output
            if engine == .analyzer { output.primeAppleSpeech(mono) }
            // Meter the live mic for immediate feedback while verification
            // buffers speech. The meter only receives a scalar volume level.
            let input = try feed.inputs(from: source, to: mono) { [weak self] level in
                guard self?.phase == .listening else { return }
                self?.onLevel?(level)
            }
            filtering = Task { [weak self, voiceService] in
                do { try await voiceService.filter(inputs: input, profile: voice, output: output) }
                catch {
                    guard !Task.isCancelled else { return }
                    self?.fail((error as? VoiceError) ?? .processing)
                }
            }
            format = mono
            destination = output
        }
        try await prepareRecognizer(feed: destination, source: format)
    }

    private func prepareRecognizer(feed: AudioFeed, source: AVAudioFormat) async throws {
        let meter: @MainActor @Sendable (Float) -> Void = { [weak self] level in
            guard self?.phase == .listening, self?.voice == nil else { return }
            self?.onLevel?(level)
        }
        switch engine {
        case .parakeet:
            guard let format = AVAudioFormat(standardFormatWithSampleRate: Double(ParakeetModel.rate),
                                             channels: 1) else { throw SpeechFailure.audio }
            let inputs = try feed.inputs(from: source, to: format, level: meter)
            reader = Task { [weak self] in
                do {
                    let final = try await ParakeetService.shared.transcribe(inputs: inputs, review: self?.review ?? false) { [weak self] text, settled in
                        guard let self, self.phase != .closed else { return }
                        self.settledText = settled
                        self.onText?(text)
                    }
                    guard let self, self.phase != .closed else { return }
                    self.settledText = final
                    if !final.isEmpty { self.onText?(final) }
                    self.complete()
                } catch { self?.fail(error) }
            }
        case .analyzer:
            guard let (module, target) = await Self.installedModule() else { throw SpeechFailure.unavailable }
            guard phase != .closed else { throw CancellationError() }
            let inputs = try feed.inputs(from: source, to: target, level: meter)
            let session = SpeechAnalyzer(modules: [module], options: .init(priority: .userInitiated, modelRetention: .lingering))
            analyzer = session
            try await session.start(inputSequence: inputs)
            guard phase != .closed else {
                await session.cancelAndFinishNow()
                throw CancellationError()
            }
            reader = Task { [weak self] in
                do {
                    for try await result in module.results {
                        guard let self, self.phase != .closed else { return }
                        // Each result replaces the current provisional phrase.
                        // Apple includes the separator in the following phrase.
                        let text = self.settledText + String(result.text.characters)
                        if result.isFinal { self.settledText = text }
                        self.onText?(text)
                    }
                    self?.complete()
                } catch { self?.fail(error) }
            }
        case .legacy:
            guard SFSpeechRecognizer.authorizationStatus() == .authorized,
                  let local = SFSpeechRecognizer(locale: Self.english),
                  local.supportsOnDeviceRecognition else { throw SpeechFailure.unavailable }
            // Mono also keeps a call's multichannel mic format from the recognizer.
            guard let target = source.channelCount > 2
                ? AVAudioFormat(standardFormatWithSampleRate: source.sampleRate, channels: 1) : source else {
                throw SpeechFailure.audio
            }
            let inputs = try feed.inputs(from: source, to: target, level: meter)
            let request = SFSpeechAudioBufferRecognitionRequest()
            request.requiresOnDeviceRecognition = true
            request.shouldReportPartialResults = true
            request.taskHint = .dictation
            recognizer = local
            recognition = local.recognitionTask(with: request) { [weak self] result, error in
                Task { @MainActor in
                    guard let self, self.phase != .closed else { return }
                    if let result {
                        let text = result.bestTranscription.formattedString
                        if result.isFinal { self.settledText = text }
                        self.onText?(text)
                        if result.isFinal { self.complete() }
                    }
                    if let error { self.fail(error) }
                }
            }
            reader = Task { [weak self] in
                do {
                    for try await input in inputs { request.append(input.buffer) }
                    request.endAudio()
                } catch { self?.fail(error) }
            }
        }
    }

    func endCapture() {
        guard phase == .listening else { return }
        phase = .released
        capture.stop()
        onMicrophone?(.stopped)
        onMicrophone = nil
    }

    func stop() async throws -> String {
        endCapture()
        guard phase == .released else { throw CancellationError() }
        phase = .finishing
        // A key tap can end before the first audio callback. The analyzer
        // cannot finalize a stream with no sample times, so close it now.
        guard feed.hasAudio else {
            cancel()
            return ""
        }
        return try await withCheckedThrowingContinuation { continuation in
            pendingStop = continuation
            feed.finish()
            // Under sustained load Apple's finalization can outlast the
            // startup watchdog. Capture has stopped. A result still completes
            // immediately, and cancellation or a changed target blocks paste.
            armDeadline(after: .seconds(engine == .analyzer || voice != nil ? 8 : 3))
            // Legacy ends when its reader reaches the sealed feed. Analyzer
            // needs an explicit finish, and start must have returned first.
            guard engine == .analyzer else { return }
            Task { [weak self, preparation] in
                await preparation?.value
                await self?.filtering?.value
                guard self?.phase == .finishing, let analyzer = self?.analyzer else { return }
                do { try await analyzer.finalizeAndFinishThroughEndOfInput() }
                catch { self?.fail(error) }
            }
        }
    }

    private func complete() {
        guard phase == .finishing else {
            fail(SpeechFailure.interrupted)
            return
        }
        let text = settledText.trimmingCharacters(in: .whitespacesAndNewlines)
        close(with: .success(text))
    }

    private func fail(_ error: Error) {
        guard phase != .closed else { return }
        let reason: Error
        if let voice = error as? VoiceError { reason = voice }
        else { reason = error as? SpeechFailure ?? .interrupted }
        let notify = phase == .listening || phase == .released ? onFailure : nil
        close(with: .failure(reason))
        notify?(reason.localizedDescription)
    }

    func cancel() {
        close(with: .failure(CancellationError()))
    }

    private func close(with result: Result<String, Error>) {
        guard phase != .closed else { return }
        let wasListening = phase == .listening
        phase = .closed
        capture.stop()
        if wasListening { onMicrophone?(.cancelled) }
        onMicrophone = nil
        deadline?.cancel()
        preparation?.cancel()
        preparation = nil
        reader?.cancel()
        filtering?.cancel()
        filtering = nil
        verified?.cancel()
        verified = nil
        if case .failure = result {
            feed.cancel()
            recognition?.cancel()
            if let analyzer { Task { await analyzer.cancelAndFinishNow() } }
        }
        analyzer = nil
        recognition = nil
        recognizer = nil
        onLevel = nil
        onText = nil
        onFailure = nil
        settledText = ""
        pendingStop?.resume(with: result)
        pendingStop = nil
    }

    /// Feed a local test recording through the same bounded stream, resampler,
    /// partial-result handling and release path, without opening a microphone.
    static func transcribeFixture(
        _ file: URL, engine: SpeechEngine = .analyzer, realtime: Bool = true,
        repetitions: Int = 1, review: Bool = false, voice: VoiceProfile? = nil, voiceService: VoiceService = .shared,
        onRelease: () -> Void = {},
        onText: @escaping (String) -> Void
    ) async throws -> String {
        guard file.isFileURL else { throw SpeechFailure.audio }
        let audio = try AVAudioFile(forReading: file)
        let format = audio.processingFormat
        let take = LocalSpeech(engine: engine, review: review, voice: voice, voiceService: voiceService)
        defer { take.cancel() }
        take.onText = onText
        if engine == .analyzer && voice == nil { take.feed.primeAppleSpeech(format) }
        take.beginRecognition(source: format)
        let start = ContinuousClock.now
        var frames = 0
        for _ in 0..<max(1, repetitions) {
            audio.framePosition = 0
            while audio.framePosition < audio.length {
                guard take.phase == .listening,
                      let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: realtime ? 2048 : 8192) else {
                    throw SpeechFailure.interrupted
                }
                try audio.read(into: buffer)
                guard buffer.frameLength > 0 else { break }
                take.feed.append(buffer)
                if realtime {
                    frames += Int(buffer.frameLength)
                    try await Task.sleep(until: start + .seconds(Double(frames) / format.sampleRate),
                                         clock: .continuous)
                }
            }
        }
        onRelease()
        return try await take.stop()
    }
}
