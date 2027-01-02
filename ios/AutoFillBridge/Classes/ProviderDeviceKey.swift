import CryptoKit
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

/// The device key as Secure Enclave key blobs, which only this device's Secure
/// Enclave can use. Both components are required whenever ML-DSA-65 is present:
/// the JOSE composite `ML-DSA-65-ES256` (RFC 10073 id-MLDSA65-ECDSA-P256-SHA512
/// with an empty context, draft-ietf-jose-pq-composite-sigs-07).
struct ProviderDeviceKeyMaterial: Codable, Equatable {
    let p256: Data
    let mlDsa65: Data?

    private static let prefix = Data("CompositeAlgorithmSignatures2025".utf8)
    private static let label = Data("COMPSIG-MLDSA65-ECDSA-P256-SHA512".utf8)

    /// CryptoKit has no "hardware lacks ML-DSA" error. A Secure Enclave that
    /// makes a P-256 key but twice no ML-DSA key counts as such and keeps
    /// P-256 alone; any failure of P-256 itself, or a device that already had
    /// both, throws so that the next preparation retries.
    static func generate(
        replacesHybrid: Bool,
        makeP256: () throws -> Data = makeP256,
        makeMlDsa65: (() throws -> Data)? = makeMlDsa65IfSupported
    ) throws -> ProviderDeviceKeyMaterial {
        let p256 = try makeP256()
        if let makeMlDsa65, let mlDsa65 = (try? makeMlDsa65()) ?? (try? makeMlDsa65()) {
            return ProviderDeviceKeyMaterial(p256: p256, mlDsa65: mlDsa65)
        }
        guard !replacesHybrid else { throw ProviderDeviceKeyError.unavailable }
        return ProviderDeviceKeyMaterial(p256: p256, mlDsa65: nil)
    }

    func publicJwk() throws -> [String: String] {
        let point = try SecureEnclave.P256.Signing.PrivateKey(dataRepresentation: p256).publicKey.x963Representation
        guard let mlDsa65 else { return Self.p256Jwk(point) }
        guard #available(iOS 26.0, macOS 26.0, *) else { throw ProviderDeviceKeyError.unavailable }
        let key = try SecureEnclave.MLDSA65.PrivateKey(dataRepresentation: mlDsa65)
        return ["kty": "AKP", "alg": "ML-DSA-65-ES256",
                "pub": WebAuthnBase64URL.encode(key.publicKey.rawRepresentation + point)]
    }

    /// The JWS signature: r||s for ES256, ML-DSA-65 || DER ECDSA for the composite.
    func sign(_ message: Data) throws -> Data {
        let p256Key = try SecureEnclave.P256.Signing.PrivateKey(dataRepresentation: p256)
        guard let mlDsa65 else { return try p256Key.signature(for: message).rawRepresentation }
        guard #available(iOS 26.0, macOS 26.0, *) else { throw ProviderDeviceKeyError.unavailable }
        let representative = Self.prefix + Self.label + Data([0]) + Data(SHA512.hash(data: message))
        let mlDsaSignature = try SecureEnclave.MLDSA65.PrivateKey(dataRepresentation: mlDsa65)
            .signature(for: representative, context: Self.label)
        return mlDsaSignature + (try p256Key.signature(for: representative).derRepresentation)
    }

    /// From an X9.63 uncompressed point.
    static func p256Jwk(_ point: Data) -> [String: String] {
        ["kty": "EC", "crv": "P-256", "x": WebAuthnBase64URL.encode(Data(point.dropFirst().prefix(32))),
         "y": WebAuthnBase64URL.encode(Data(point.suffix(32)))]
    }

    private static func makeP256() throws -> Data {
        try SecureEnclave.P256.Signing.PrivateKey(accessControl: accessControl()).dataRepresentation
    }

    private static var makeMlDsa65IfSupported: (() throws -> Data)? {
        guard #available(iOS 26.0, macOS 26.0, *) else { return nil }
        return { try SecureEnclave.MLDSA65.PrivateKey(accessControl: accessControl()).dataRepresentation }
    }

    private static func accessControl() throws -> SecAccessControl {
        guard let access = SecAccessControlCreateWithFlags(
            nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly, .privateKeyUsage, nil) else {
            throw ProviderDeviceKeyError.unavailable
        }
        return access
    }
}

/// The Credential Provider device key: non-exportable, generated in the Secure
/// Enclave, usable only while this device is unlocked and never synchronized.
/// One item in the dedicated per-flavor provider-key Keychain group, which only
/// the app and its Credential Provider are entitled to, holds the key blobs
/// with their server binding. The key proves possession (RFC 9449 style) and
/// grants nothing by itself.
struct ProviderDeviceKey {
    private struct Record: Codable {
        let binding: ProviderDeviceKeyBinding
        let material: ProviderDeviceKeyMaterial
    }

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

    /// A new key for this account. Nothing is stored until `bind`, so the
    /// current key keeps working if registration fails or never finishes.
    func generate(userId: String) throws -> ProviderDeviceKeyMaterial {
        let current = record(try Self.account(userId))
        return try ProviderDeviceKeyMaterial.generate(replacesHybrid: current?.material.mlDsa65 != nil)
    }

    /// Replaces this account's key and binding in one Keychain write.
    func bind(_ binding: ProviderDeviceKeyBinding, material: ProviderDeviceKeyMaterial) throws {
        let account = try Self.account(binding.userId)
        let value: [String: Any] = [
            kSecValueData as String: try JSONEncoder().encode(Record(binding: binding, material: material)),
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        ]
        var status = SecItemUpdate(itemQuery(account) as CFDictionary, value as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(itemQuery(account).merging(value) { $1 } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw ProviderDeviceKeyError.unavailable }
        deleteLegacyKey(account)
    }

    func binding(userId: String) -> ProviderDeviceKeyBinding? {
        guard let account = try? Self.account(userId) else { return nil }
        let binding = record(account)?.binding ?? legacyBinding(account)
        return binding?.userId.lowercased() == account ? binding : nil
    }

    func publicJwk(userId: String) throws -> [String: String] {
        let account = try Self.account(userId)
        if let record = record(account) { return try record.material.publicJwk() }
        guard let key = legacyKey(account), let publicKey = SecKeyCopyPublicKey(key),
              let point = SecKeyCopyExternalRepresentation(publicKey, nil) as Data?,
              point.count == 65, point.first == 0x04 else { throw ProviderDeviceKeyError.unavailable }
        return ProviderDeviceKeyMaterial.p256Jwk(point)
    }

    func sign(userId: String, message: Data) throws -> Data {
        let account = try Self.account(userId)
        if let record = record(account) { return try record.material.sign(message) }
        guard let key = legacyKey(account),
              let der = SecKeyCreateSignature(key, .ecdsaSignatureMessageX962SHA256, message as CFData, nil) as Data? else {
            throw ProviderDeviceKeyError.unavailable
        }
        return try P256.Signing.ECDSASignature(derRepresentation: der).rawRepresentation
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

    private func record(_ account: String) -> Record? {
        itemData(account).flatMap { try? JSONDecoder().decode(Record.self, from: $0) }
    }

    private func itemData(_ account: String) -> Data? {
        var query = itemQuery(account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess else { return nil }
        return item as? Data
    }

    // Keys enrolled before the blob record are a permanent P-256 Keychain key
    // beside a bare binding. They stay usable until the app binds a new key.
    private func legacyBinding(_ account: String) -> ProviderDeviceKeyBinding? {
        guard legacyKey(account) != nil else { return nil }
        return itemData(account).flatMap { try? JSONDecoder().decode(ProviderDeviceKeyBinding.self, from: $0) }
    }

    private func legacyKey(_ account: String) -> SecKey? {
        var item: CFTypeRef?
        var query = legacyKeyQuery(account)
        query[kSecReturnRef as String] = true
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let item else { return nil }
        return (item as! SecKey)
    }

    private func deleteLegacyKey(_ account: String) {
        SecItemDelete(legacyKeyQuery(account) as CFDictionary)
    }

    private func legacyKeyQuery(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassKey,
         kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
         kSecAttrApplicationTag as String: Data((Self.service + "." + account).utf8),
         kSecAttrAccessGroup as String: accessGroup]
    }

    private func itemQuery(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: Self.service,
         kSecAttrAccount as String: account,
         kSecAttrAccessGroup as String: accessGroup,
         kSecAttrSynchronizable as String: false]
    }

    private static func account(_ userId: String) throws -> String {
        guard let id = UUID(uuidString: userId) else { throw ProviderDeviceKeyError.invalid }
        return id.uuidString.lowercased()
    }
}
