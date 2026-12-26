import CryptoKit
import Foundation
import Security

protocol LocalKeyStore: Sendable {
    func key(create: Bool) throws -> SymmetricKey
    func remove() throws
}

enum LocalVaultError: Error { case storage }

/// Separate non-synchronizing items let either feature be erased independently.
struct FlowKeychainKey: LocalKeyStore {
    static let voice = FlowKeychainKey(service: "local.flowclone.FlowLocal.voice",
                                       account: "local-profile-v1", label: "Flow Local · My Voice")
    static let history = FlowKeychainKey(service: "local.flowclone.FlowLocal.history",
                                         account: "local-history-v1", label: "Flow Local · History")
    private let service: String
    private let account: String
    private let label: String

    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account,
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
        guard create, result == errSecItemNotFound else { throw LocalVaultError.storage }
        let secret = SymmetricKey(size: .bits256)
        var record = query
        record[kSecValueData as String] = secret.withUnsafeBytes { Data($0) }
        record[kSecAttrLabel as String] = label
        guard SecItemAdd(record as CFDictionary, nil) == errSecSuccess else { throw LocalVaultError.storage }
        return secret
    }

    func remove() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw LocalVaultError.storage }
    }
}

/// Seal in memory before creating even a temporary file. Use a distinct
/// authenticated context per file type so payloads can't be interchanged.
struct LocalVault: Sendable {
    let directory: URL
    let fileName: String
    let context: String
    let keys: any LocalKeyStore
    var file: URL { directory.appending(path: fileName) }
    var exists: Bool { FileManager.default.fileExists(atPath: file.path) }

    func save(_ payload: Data) throws {
        var dir = directory
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        var attributes = URLResourceValues()
        attributes.isExcludedFromBackup = true
        try dir.setResourceValues(attributes)
        let sealed = try AES.GCM.seal(payload, using: keys.key(create: true), authenticating: Data(context.utf8))
        guard let bytes = sealed.combined else { throw LocalVaultError.storage }
        try bytes.write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }

    func read() throws -> Data {
        let box = try AES.GCM.SealedBox(combined: Data(contentsOf: file))
        return try AES.GCM.open(box, using: keys.key(create: false), authenticating: Data(context.utf8))
    }

    func forget() throws {
        try keys.remove()
        if exists { try FileManager.default.removeItem(at: file) }
    }
}
