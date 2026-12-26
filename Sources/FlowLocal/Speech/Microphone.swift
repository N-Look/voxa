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

    func start(uid: String, feed: AudioFeed, prime: Bool = false,
               onRouteChange: @escaping @MainActor () -> Void) throws -> AVAudioFormat {
        guard mic == nil, AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
            throw SpeechFailure.microphone
        }
        let audio = AVAudioEngine()
        let input = audio.inputNode
        try Microphone.select(uid, input: input)
        let hardware = input.inputFormat(forBus: 0)
        guard hardware.channelCount > 0, hardware.sampleRate > 0 else { throw SpeechFailure.microphone }
        let format = input.outputFormat(forBus: 0)
        guard format.channelCount > 0, format.sampleRate > 0 else { throw SpeechFailure.microphone }
        mic = audio
        if prime { feed.primeAppleSpeech(format) }
        input.installTap(onBus: 0, bufferSize: 1024, format: nil, block: feed.tap())
        let identifier = ObjectIdentifier(audio)
        observer = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: audio, queue: nil
        ) { [weak self] _ in
            Task { @MainActor in
                guard let mic = self?.mic, ObjectIdentifier(mic) == identifier else { return }
                onRouteChange()
            }
        }
        do {
            audio.prepare()
            try audio.start()
            return format
        } catch {
            stop()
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
