import AVFoundation
import Combine
import Foundation
import Speech

@MainActor
final class VoiceSetup: ObservableObject {
    enum Phase { case idle, loading, recording, processing, saving, removing }

    private let defaults: UserDefaults
    private let service: VoiceService
    private let capture = MicrophoneCapture()
    private var task: Task<Void, Never>?
    private var watchdog: Task<Void, Never>?
    private var input: AudioFeed?
    private var generation = UUID()
    private static let preference = "myVoice.enabled"
    let available: Bool
    var changed: () -> Void = {}
    @Published private(set) var phase = Phase.idle { didSet { changed() } }
    @Published private(set) var enabled: Bool
    @Published private(set) var configured: Bool
    @Published private(set) var progress: Double = 0
    @Published private(set) var level: Float = 0
    @Published private(set) var issue: String?
    private(set) var profile: VoiceProfile?

    var busy: Bool { phase != .idle }
    var canCancel: Bool { phase == .recording || phase == .processing }
    var ready: Bool { !busy && (!enabled || profile != nil) }

    init(defaults: UserDefaults = .standard, service: VoiceService = .shared,
         available: Bool = VoiceService.bundledModel != nil, configured: Bool = VoiceVault.standard.exists) {
        self.defaults = defaults
        self.service = service
        self.available = available
        self.configured = configured
        enabled = defaults.bool(forKey: Self.preference)
    }

    /// When enabled, never fall through to unfiltered recognition during
    /// loading or if the keychain, profile, or model cannot be read.
    func restoreIfNeeded() {
        guard enabled, !busy, profile == nil else { return }
        phase = .loading
        issue = nil
        task = Task { [weak self, service] in
            do {
                let restored = try await service.restore()
                guard !Task.isCancelled, let self else { return }
                self.profile = restored
                self.configured = true
                self.phase = .idle
            } catch {
                guard !Task.isCancelled else { return }
                self?.fail((error as? VoiceError) ?? .invalidProfile)
            }
        }
    }

    func setEnabled(_ newValue: Bool) {
        guard !busy, !newValue || configured && available else { return }
        enabled = newValue
        defaults.set(enabled, forKey: Self.preference)
        issue = nil
        if enabled {
            restoreIfNeeded()
        } else {
            profile = nil
            Task { await service.unload() }
        }
        changed()
    }

    /// The only path that opens a microphone outside a dictation. Setup
    /// ends at eight seconds, on cancellation, on loss of input, or on lock.
    func start(microphoneUID: String) {
        guard !busy, available else { return }
        issue = nil
        let incoming = AudioFeed()
        input = incoming
        progress = 0
        level = 0
        phase = .recording
        let token = UUID()
        generation = token
        do {
            let source = try capture.start(uid: microphoneUID, feed: incoming) { [weak self] in
                guard self?.phase == .recording else { return }
                self?.fail(SpeechFailure.audio)
            }
            guard let mono = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1) else {
                throw SpeechFailure.audio
            }
            let stream = try incoming.inputs(from: source, to: mono) { [weak self] value in
                if self?.generation == token { self?.level = value }
            }
            watchdog = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(11)) } catch { return }
                if self?.generation == token, self?.phase == .recording { self?.fail(SpeechFailure.microphone) }
            }
            task = Task { [weak self] in
                do {
                    var recording = [Float]()
                    let limit = VoiceService.enrollmentFrames
                    recording.reserveCapacity(limit)
                    for try await packet in stream {
                        guard let self, self.generation == token, !Task.isCancelled else { return }
                        let audio = packet.buffer
                        guard let samples = audio.floatChannelData?[0] else { throw SpeechFailure.audio }
                        recording += UnsafeBufferPointer(start: samples, count: min(Int(audio.frameLength), limit - recording.count))
                        self.progress = Double(recording.count) / Double(limit)
                        if recording.count == limit { break }
                    }
                    guard let self, self.generation == token, !Task.isCancelled else { return }
                    self.stopRecording()
                    self.phase = .processing
                    let result = try await self.service.enroll(recording)
                    recording.removeAll(keepingCapacity: false)
                    guard self.generation == token, !Task.isCancelled else { return }
                    self.phase = .saving
                    try await self.service.save(result)
                    self.profile = result
                    self.configured = true
                    self.enabled = true
                    self.defaults.set(true, forKey: Self.preference)
                    self.phase = .idle
                } catch {
                    guard !Task.isCancelled, self?.generation == token else { return }
                    self?.fail(error)
                }
            }
        } catch { fail(error) }
    }

    func cancel() {
        guard canCancel else { return }
        generation = UUID()
        task?.cancel()
        stopRecording()
        phase = .idle
    }

    func forget() {
        guard !busy else { return }
        phase = .removing
        task = Task { [weak self, service] in
            do {
                try await service.forget()
                guard let self else { return }
                self.profile = nil
                self.issue = nil
                self.configured = false
                self.enabled = false
                self.defaults.set(false, forKey: Self.preference)
                self.phase = .idle
            } catch { self?.fail(VoiceError.storage) }
        }
    }

    private func stopRecording() {
        watchdog?.cancel()
        watchdog = nil
        capture.stop()
        input?.cancel()
        input = nil
        level = 0
    }

    private func fail(_ error: Error) {
        task?.cancel()
        stopRecording()
        if let error = error as? VoiceError { issue = error.localizedDescription }
        else if let error = error as? SpeechFailure { issue = error.localizedDescription }
        else { issue = phase == .saving ? VoiceError.storage.localizedDescription : VoiceError.setup.localizedDescription }
        phase = .idle
    }
}
