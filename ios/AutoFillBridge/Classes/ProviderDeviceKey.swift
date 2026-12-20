import Foundation
import Security

/// The server registration of one account's device key. Not secret; it lives
/// next to the key so the extension uses exactly the account, organization and
/// API origin the app registered it with.
struct ProviderDeviceKeyBinding: Codable, Equatable {
    let keyId: String
    let userId: String
    let organizationId: String
    let apiBaseUrl: String

    var arguments: [String: Any] {
        ["keyId": keyId, "userId": userId, "organizationId": organizationId, "apiBaseUrl": apiBaseUrl]
    }
}

enum ProviderDeviceKeyError: Error { case unavailable, invalid }

/// The Credential Provider device key: a non-exportable P-256 key generated in
/// the Secure Enclave, usable only while this device is unlocked and never
/// synchronized. It lives in the dedicated per-flavor provider-key Keychain
/// group that only the app and its Credential Provider are entitled to; the
/// key proves possession (RFC 9449 style) and grants nothing by itself.
struct ProviderDeviceKey {
    let accessGroup: String
    private static let service = "io.palladin.mobile.provider-key"

    init(accessGroup: String) { self.accessGroup = accessGroup }

    init(bundle: Bundle = .main) throws {
        guard let group = bundle.object(forInfoDictionaryKey: "PalladinProviderKeyKeychainGroup") as? String,
              !group.isEmpty, !group.contains("$("), group.hasSuffix(".provider-key") else {
            throw ProviderDeviceKeyError.unavailable
        }
        accessGroup = group
    }

    /// Replaces this account's key and binding; returns the public key as the
    /// raw affine coordinates (32 bytes each) for its JWK.
    func create(userId: String) throws -> (x: Data, y: Data) {
        let account = try Self.account(userId)
        delete(userId: account)
        var error: Unmanaged<CFError>?
        guard let access = SecAccessControlCreateWithFlags(
            nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly, .privateKeyUsage, &error) else {
            throw ProviderDeviceKeyError.unavailable
        }
        let attributes: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
            kSecAttrKeySizeInBits as String: 256,
            kSecAttrTokenID as String: kSecAttrTokenIDSecureEnclave,
            kSecPrivateKeyAttrs as String: [
                kSecAttrIsPermanent as String: true,
                kSecAttrApplicationTag as String: tag(account),
                kSecAttrAccessControl as String: access,
                kSecAttrAccessGroup as String: accessGroup,
            ] as [String: Any],
        ]
        // No software fallback: without a Secure Enclave the provider cannot save passkeys.
        guard let key = SecKeyCreateRandomKey(attributes as CFDictionary, &error),
              let publicKey = SecKeyCopyPublicKey(key),
              let point = SecKeyCopyExternalRepresentation(publicKey, &error) as Data?,
              point.count == 65, point.first == 0x04 else {
            delete(userId: account)
            throw ProviderDeviceKeyError.unavailable
        }
        return (point.subdata(in: 1..<33), point.subdata(in: 33..<65))
    }

    func bind(_ binding: ProviderDeviceKeyBinding) throws {
        let account = try Self.account(binding.userId)
        guard privateKey(account) != nil else { throw ProviderDeviceKeyError.unavailable }
        let data = try JSONEncoder().encode(binding)
        SecItemDelete(itemQuery(account) as CFDictionary)
        var item = itemQuery(account)
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else { throw ProviderDeviceKeyError.unavailable }
    }

    func binding(userId: String) -> ProviderDeviceKeyBinding? {
        guard let account = try? Self.account(userId), privateKey(account) != nil else { return nil }
        var query = itemQuery(account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data,
              let binding = try? JSONDecoder().decode(ProviderDeviceKeyBinding.self, from: data),
              binding.userId.lowercased() == account else { return nil }
        return binding
    }

    func publicPoint(userId: String) -> (x: Data, y: Data)? {
        guard let account = try? Self.account(userId), let key = privateKey(account),
              let publicKey = SecKeyCopyPublicKey(key),
              let point = SecKeyCopyExternalRepresentation(publicKey, nil) as Data?,
              point.count == 65, point.first == 0x04 else { return nil }
        return (point.subdata(in: 1..<33), point.subdata(in: 33..<65))
    }

    /// ES256 signature (IEEE P1363 r||s, 64 bytes) as JWS requires.
    func sign(userId: String, message: Data) throws -> Data {
        guard let key = privateKey(try Self.account(userId)) else { throw ProviderDeviceKeyError.unavailable }
        var error: Unmanaged<CFError>?
        guard let der = SecKeyCreateSignature(key, .ecdsaSignatureMessageX962SHA256, message as CFData, &error) as Data?,
              let raw = Self.rawSignature(der) else { throw ProviderDeviceKeyError.unavailable }
        return raw
    }

    func delete(userId: String) {
        guard let account = try? Self.account(userId) else { return }
        SecItemDelete(itemQuery(account) as CFDictionary)
        SecItemDelete([
            kSecClass as String: kSecClassKey,
            kSecAttrApplicationTag as String: tag(account),
            kSecAttrAccessGroup as String: accessGroup,
        ] as CFDictionary)
    }

    /// Removes every account's key and binding, e.g. on logout.
    func deleteAll() {
        SecItemDelete([
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecAttrAccessGroup as String: accessGroup,
        ] as CFDictionary)
        SecItemDelete([
            kSecClass as String: kSecClassKey,
            kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
            kSecAttrAccessGroup as String: accessGroup,
        ] as CFDictionary)
    }

    private func privateKey(_ account: String) -> SecKey? {
        var item: CFTypeRef?
        let query: [String: Any] = [
            kSecClass as String: kSecClassKey,
            kSecAttrApplicationTag as String: tag(account),
            kSecAttrAccessGroup as String: accessGroup,
            kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
            kSecReturnRef as String: true,
        ]
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let item else { return nil }
        return (item as! SecKey)
    }

    private func itemQuery(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: Self.service,
         kSecAttrAccount as String: account,
         kSecAttrAccessGroup as String: accessGroup,
         kSecAttrSynchronizable as String: false]
    }

    private func tag(_ account: String) -> Data { Data((Self.service + "." + account).utf8) }

    private static func account(_ userId: String) throws -> String {
        guard let id = UUID(uuidString: userId) else { throw ProviderDeviceKeyError.invalid }
        return id.uuidString.lowercased()
    }

    /// DER `SEQUENCE { INTEGER r, INTEGER s }` → fixed 32-byte r and s.
    static func rawSignature(_ der: Data) -> Data? {
        let bytes = [UInt8](der)
        guard bytes.count >= 8, bytes[0] == 0x30, Int(bytes[1]) == bytes.count - 2 else { return nil }
        var index = 2
        func integer() -> [UInt8]? {
            guard index + 2 <= bytes.count, bytes[index] == 0x02 else { return nil }
            let length = Int(bytes[index + 1])
            index += 2
            guard length > 0, index + length <= bytes.count else { return nil }
            var value = Array(bytes[index..<(index + length)])
            index += length
            while value.count > 32, value.first == 0 { value.removeFirst() }
            guard value.count <= 32 else { return nil }
            return [UInt8](repeating: 0, count: 32 - value.count) + value
        }
        guard let r = integer(), let s = integer(), index == bytes.count else { return nil }
        return Data(r + s)
    }
}
