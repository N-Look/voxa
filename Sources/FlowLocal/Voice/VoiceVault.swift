import CryptoKit
import Foundation
import Security

protocol VoiceKeyStore: Sendable {
    func key(create: Bool) throws -> SymmetricKey
    func remove() throws
}

/// One application-specific key in the local login keychain. No recordings,
/// passwords from other services, or synchronizable items are accessed.
private struct LocalVoiceKey: VoiceKeyStore {
    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "local.flowclone.FlowLocal.voice",
         kSecAttrAccount as String: "local-profile-v1",
         kSecAttrSynchronizable as String: false]
    }

    func key(create: Bool) throws -> SymmetricKey {
        var search = query
        search[kSecReturnData as String] = true
        var item: CFTypeRef?
        let result = SecItemCopyMatching(search as CFDictionary, &item)
        if result == errSecSuccess, let data = item as? Data, data.count == 32 {
            return SymmetricKey(data: data)
        }
        guard create, result == errSecItemNotFound else { throw VoiceError.storage }
        let secret = SymmetricKey(size: .bits256)
        var record = query
        record[kSecValueData as String] = secret.withUnsafeBytes { Data($0) }
        record[kSecAttrLabel as String] = "Flow Local · My Voice"
        guard SecItemAdd(record as CFDictionary, nil) == errSecSuccess else { throw VoiceError.storage }
        return secret
    }

    func remove() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw VoiceError.storage }
    }
}

struct VoiceVault: Sendable {
    static let standard = VoiceVault(
        directory: URL.applicationSupportDirectory.appending(path: "local.flowclone.FlowLocal/MyVoice"),
        keys: LocalVoiceKey()
    )
    let directory: URL
    let keys: any VoiceKeyStore
    var file: URL { directory.appending(path: "Profile.v1") }
    var exists: Bool { FileManager.default.fileExists(atPath: file.path) }
    private let schema = Data("Flow Local / VoxLock + ECAPA / 1".utf8)

    func save(_ profile: VoiceProfile) throws {
        try profile.validate()
        var dir = directory
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        var attributes = URLResourceValues()
        attributes.isExcludedFromBackup = true
        try dir.setResourceValues(attributes)
        var payload = Data()
        for values in [profile.reference.magnitude, profile.reference.context, profile.signature] {
            values.withUnsafeBytes { payload.append(contentsOf: $0) }
        }
        let sealed = try AES.GCM.seal(payload, using: keys.key(create: true), authenticating: schema)
        guard let bytes = sealed.combined else { throw VoiceError.storage }
        try bytes.write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }

    func read() throws -> VoiceProfile {
        let magnitude = 257 * 376, context = 512 * 298
        let payloadSize = (magnitude + context + 192) * MemoryLayout<Float>.stride
        guard exists, try file.resourceValues(forKeys: [.fileSizeKey]).fileSize == payloadSize + 28
        else { throw VoiceError.invalidProfile }
        let box = try AES.GCM.SealedBox(combined: Data(contentsOf: file))
        let raw = try AES.GCM.open(box, using: keys.key(create: false), authenticating: schema)
        guard raw.count == payloadSize else { throw VoiceError.invalidProfile }
        let floats = raw.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        let reference = VoiceReference(magnitude: Array(floats.prefix(magnitude)),
                                       context: Array(floats[magnitude..<(magnitude + context)]))
        let profile = VoiceProfile(reference: reference, signature: Array(floats.suffix(192)))
        try profile.validate()
        return profile
    }

    func forget() throws {
        try keys.remove()
        if exists { try FileManager.default.removeItem(at: file) }
    }
}
