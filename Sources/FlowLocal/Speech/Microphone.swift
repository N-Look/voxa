import AVFoundation
import CoreAudio

/// Store the stable UID, not the transient hardware ID. Setting the engine's
/// input unit never changes the Mac's default audio device.
struct Microphone: Identifiable, Equatable {
    let id: String
    let name: String
    let hardwareID: AudioDeviceID

    static func available() -> [Microphone] {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        let system = AudioObjectID(kAudioObjectSystemObject)
        var bytes: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &bytes) == noErr, bytes > 0 else {
            return []
        }
        var devices = [AudioDeviceID](repeating: 0, count: Int(bytes) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &bytes, &devices) == noErr else {
            return []
        }
        return devices.compactMap { device -> Microphone? in
            var input = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreams,
                                                   mScope: kAudioObjectPropertyScopeInput,
                                                   mElement: kAudioObjectPropertyElementMain)
            var size: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(device, &input, 0, nil, &size) == noErr, size > 0,
                  let uid = string(device, kAudioDevicePropertyDeviceUID),
                  let name = string(device, kAudioObjectPropertyName) else { return nil }
            return Microphone(id: uid, name: name, hardwareID: device)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private static func string(_ device: AudioDeviceID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                                mElement: kAudioObjectPropertyElementMain)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout.size(ofValue: value))
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value?.takeRetainedValue() as String?
    }

    static func select(_ uid: String, input: AVAudioInputNode) throws {
        guard !uid.isEmpty else { return }
        guard let device = available().first(where: { $0.id == uid }) else {
            throw SpeechFailure.missingInput
        }
        do { try input.auAudioUnit.setDeviceID(device.hardwareID) }
        catch { throw SpeechFailure.microphone }
        guard input.auAudioUnit.deviceID == device.hardwareID else { throw SpeechFailure.missingInput }
    }
}

/// Shared capture lifecycle for dictation and user-initiated voice setup.
@MainActor
final class MicrophoneCapture {
    private var mic: AVAudioEngine?
    private var observer: NSObjectProtocol?

    struct Tap {
        private let deviceID: AudioDeviceID
        let format: AVAudioFormat

        init(on input: AVAudioInputNode, feed: AudioFeed, prime: Bool) throws {
            deviceID = input.auAudioUnit.deviceID
            // After setDeviceID the output bus can still describe the system
            // default (e.g. 24 kHz AirPods for a 48 kHz MacBook mic). A nil tap
            // format would inherit that stale rate and fail to start with -10868.
            format = input.inputFormat(forBus: 0)
            guard format.channelCount > 0, format.sampleRate > 0 else { throw SpeechFailure.microphone }
            if prime { feed.primeAppleSpeech(format) }
            input.installTap(onBus: 0, bufferSize: 1024, format: format, block: feed.tap())
        }

        // Selecting a mic can post a delayed configuration change even
        // while the requested device is delivering valid audio.
        func isActive(in engine: AVAudioEngine) -> Bool {
            guard engine.isRunning else { return false }
            let input = engine.inputNode
            return input.auAudioUnit.deviceID == deviceID
                && input.inputFormat(forBus: 0) == format && input.outputFormat(forBus: 0) == format
        }
    }

    func start(uid: String, feed: AudioFeed, prime: Bool = false,
               onRouteChange: @escaping @MainActor () -> Void) throws -> AVAudioFormat {
        guard mic == nil, AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
            throw SpeechFailure.microphone
        }
        let audio = AVAudioEngine()
        let input = audio.inputNode
        try Microphone.select(uid, input: input)
        let tap = try Tap(on: input, feed: feed, prime: prime)
        mic = audio
        // The engine can use an aggregate device for System default. Its
        // device ID alone doesn't identify the physical microphone.
        let defaultUID = uid.isEmpty ? AVCaptureDevice.default(for: .audio)?.uniqueID : nil
        let checkRoute: @MainActor @Sendable () -> Void = { [weak self, weak audio] in
            guard let audio, self?.mic === audio else { return }
            if tap.isActive(in: audio) {
                if !uid.isEmpty { return }
                if let defaultUID, AVCaptureDevice.default(for: .audio)?.uniqueID == defaultUID { return }
            }
            onRouteChange()
        }
        observer = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: audio, queue: nil
        ) { _ in
            Task { @MainActor in checkRoute() }
        }
        do {
            audio.prepare()
            try audio.start()
            return tap.format
        } catch {
            stop()
            if (error as NSError).code == kAudioUnitErr_FormatNotSupported { throw SpeechFailure.audio }
            throw error
        }
    }

    func stop() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        mic?.stop()
        mic?.inputNode.removeTap(onBus: 0)
        mic = nil
    }
}
