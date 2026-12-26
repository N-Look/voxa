import Foundation

struct VoiceVault: Sendable {
    static let standard = VoiceVault(
        directory: URL.applicationSupportDirectory.appending(path: "local.flowclone.FlowLocal/MyVoice"),
        keys: FlowKeychainKey.voice
    )
    let directory: URL
    let keys: any LocalKeyStore
    private var vault: LocalVault {
        LocalVault(directory: directory, fileName: "Profile.v1", context: "Flow Local / VoxLock + ECAPA / 1", keys: keys)
    }
    var file: URL { vault.file }
    var exists: Bool { vault.exists }

    func save(_ profile: VoiceProfile) throws {
        try profile.validate()
        var payload = Data()
        for values in [profile.reference.magnitude, profile.reference.context, profile.signature] {
            values.withUnsafeBytes { payload.append(contentsOf: $0) }
        }
        try vault.save(payload)
    }

    func read() throws -> VoiceProfile {
        let magnitude = 257 * 376, context = 512 * 298
        let payloadSize = (magnitude + context + 192) * MemoryLayout<Float>.stride
        guard exists, try file.resourceValues(forKeys: [.fileSizeKey]).fileSize == payloadSize + 28
        else { throw VoiceError.invalidProfile }
        let raw = try vault.read()
        guard raw.count == payloadSize else { throw VoiceError.invalidProfile }
        let floats = raw.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        let reference = VoiceReference(magnitude: Array(floats.prefix(magnitude)),
                                       context: Array(floats[magnitude..<(magnitude + context)]))
        let profile = VoiceProfile(reference: reference, signature: Array(floats.suffix(192)))
        try profile.validate()
        return profile
    }

    func forget() throws { try vault.forget() }
}
