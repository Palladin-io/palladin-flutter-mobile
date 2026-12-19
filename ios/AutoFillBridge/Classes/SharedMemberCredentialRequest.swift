import Foundation

struct SharedMemberCandidate {
    let id: String
    let label: String
    let domains: [String]
    var username: String? = nil
}

/// An OS passkey assertion. iOS has verified that the caller may use `rpId`
/// (Safari origin or the app's associated domains) and owns the client data.
struct SharedPasskeyAssertionRequest {
    let rpId: String
    let clientDataHash: Data
    let allowedCredentials: [Data]

    var arguments: [String: Any] {
        ["rpId": rpId, "clientDataHash": WebAuthnBase64URL.encode(clientDataHash),
         "allowCredentials": allowedCredentials.map(WebAuthnBase64URL.encode)]
    }
}

/// The signed assertion, already bound to this request's rpId and client data.
struct SharedPasskeyAssertion {
    let credentialID: Data
    let authenticatorData: Data
    let signature: Data
    let userHandle: Data
}

enum WebAuthnBase64URL {
    static func encode(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    static func decode(_ text: String) -> Data? {
        guard text.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }) else { return nil }
        var base64 = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        base64 += String(repeating: "=", count: (4 - base64.count % 4) % 4)
        return Data(base64Encoded: base64)
    }
}

/// Native owns the OS destination and one operation's lifetime. Only the
/// callback of its own successful crypto opening may admit metadata/selection.
final class SharedMemberCredentialRequest {
    let id = UUID().uuidString
    let source: SharedMemberSourceFence
    let snapshot: SharedMemberSourceSnapshot
    let verifiedHosts: Set<String>
    let passkey: SharedPasskeyAssertionRequest?
    private let started = ProcessInfo.processInfo.systemUptime
    private let lock = NSRecursiveLock()
    private var attempt: UUID?
    private var authenticated = false
    private var canceled = false
    private var selected: (id: String, host: String)?
    private(set) var candidates: [SharedMemberCandidate] = []

    init(source: SharedMemberSourceFence, snapshot: SharedMemberSourceSnapshot, verifiedHosts: Set<String>) throws {
        self.source = source; self.snapshot = snapshot; self.verifiedHosts = verifiedHosts; passkey = nil
        try validate()
    }

    /// A passkey request has exactly its OS-provided rpId and never a manual mode.
    init(source: SharedMemberSourceFence, snapshot: SharedMemberSourceSnapshot, passkey: SharedPasskeyAssertionRequest) throws {
        guard AutoFillCredentialRecord.normalizeDomain(passkey.rpId) == passkey.rpId,
              passkey.clientDataHash.count == 32 else { throw SharedMemberSourceError.invalid }
        self.source = source; self.snapshot = snapshot; verifiedHosts = [passkey.rpId]; self.passkey = passkey
        try validate()
    }

    private var remainingMs: Int { max(0, Int((120 - (ProcessInfo.processInfo.systemUptime - started)) * 1000)) }

    var arguments: [String: Any] {
        if let passkey {
            return ["id": id, "remainingMs": remainingMs, "mode": "PASSKEY", "passkey": passkey.arguments]
        }
        return ["id": id, "remainingMs": remainingMs,
         "mode": verifiedHosts.isEmpty ? "MANUAL_NATIVE" : "WEB",
         "verifiedHosts": verifiedHosts.sorted(), "usernameOnly": false]
    }

    func validate() throws {
        lock.lock(); defer { lock.unlock() }
        guard !canceled, ProcessInfo.processInfo.systemUptime - started < 120 else { throw SharedMemberSourceError.stale }
        try source.withCurrentSource(snapshot, requireActive: true) {}
    }

    func beginAuthentication() throws -> UUID {
        lock.lock(); defer { lock.unlock() }
        try validate()
        guard attempt == nil, !authenticated else { throw SharedMemberSourceError.stale }
        let token = UUID(); attempt = token
        return token
    }

    func authenticationSucceeded(_ token: UUID, rows: [[String: Any]]) throws {
        lock.lock(); defer { lock.unlock() }
        try validate()
        guard attempt == token, !authenticated else { throw SharedMemberSourceError.stale }
        var seen = Set<String>()
        let parsed = try rows.map { row -> SharedMemberCandidate in
            guard let selection = row["selectionId"] as? String, selection.hasPrefix(id + "/"),
                  seen.insert(selection).inserted, let label = row["label"] as? String,
                  let domains = row["domains"] as? [String], !domains.isEmpty,
                  verifiedHosts.isEmpty || !verifiedHosts.isDisjoint(with: domains),
                  passkey == nil || domains == [passkey!.rpId] else { throw SharedMemberSourceError.invalid }
            return SharedMemberCandidate(id: selection, label: label, domains: domains, username: row["username"] as? String)
        }
        candidates = parsed; authenticated = true; attempt = nil
    }

    func prepareSelection(id: String, host: String, manualConfirmed: Bool) throws -> [String: Any] {
        lock.lock(); defer { lock.unlock() }
        try validate()
        guard authenticated, selected == nil,
              let candidate = candidates.first(where: { $0.id == id }), candidate.domains.contains(host),
              verifiedHosts.isEmpty ? manualConfirmed : verifiedHosts.contains(host) else { throw SharedMemberSourceError.stale }
        selected = (id, host)
        return ["selectionId": id, "selectedHost": host, "manualConfirmed": manualConfirmed]
    }

    func complete(_ response: [String: Any], handoff: (String, String) throws -> Void) throws {
        lock.lock(); defer { lock.unlock() }
        try validate()
        guard passkey == nil, authenticated, let selected,
              response["requestId"] as? String == id,
              response["selectionId"] as? String == selected.id,
              response["selectedHost"] as? String == selected.host,
              let username = response["username"] as? String, let password = response["password"] as? String,
              currentLease(response["accessContext"]) else {
            throw SharedMemberSourceError.stale
        }
        // Do not dispatch away from this lock: admission and invalidation share
        // the source flock. Dart has already checked the full crypto/lease contract.
        try source.withCurrentSource(snapshot, requireActive: true) {
            canceled = true
            try handoff(username, password)
        }
    }

    /// The signature already covers this request's client data hash and rpId;
    /// native rechecks the selection, allowed credentials and lease.
    func completePasskey(_ response: [String: Any], handoff: (SharedPasskeyAssertion) throws -> Void) throws {
        lock.lock(); defer { lock.unlock() }
        try validate()
        guard let passkey, authenticated, let selected,
              response["requestId"] as? String == id,
              response["selectionId"] as? String == selected.id,
              let credentialID = (response["credentialId"] as? String).flatMap(WebAuthnBase64URL.decode),
              let authenticatorData = (response["authenticatorData"] as? String).flatMap(WebAuthnBase64URL.decode),
              let signature = (response["signature"] as? String).flatMap(WebAuthnBase64URL.decode),
              let userHandle = (response["userHandle"] as? String).flatMap(WebAuthnBase64URL.decode),
              authenticatorData.count >= 37, !signature.isEmpty, !credentialID.isEmpty,
              passkey.allowedCredentials.isEmpty || passkey.allowedCredentials.contains(credentialID),
              currentLease(response["accessContext"]) else {
            throw SharedMemberSourceError.stale
        }
        try source.withCurrentSource(snapshot, requireActive: true) {
            canceled = true
            try handoff(SharedPasskeyAssertion(credentialID: credentialID, authenticatorData: authenticatorData,
                signature: signature, userHandle: userHandle))
        }
    }

    private func currentLease(_ value: Any?) -> Bool {
        guard let context = value as? [String: Any],
              context["principalId"] as? String == snapshot.claims.principalId,
              context["organizationId"] as? String == snapshot.claims.organizationId,
              context["organizationMembershipGeneration"] as? String == snapshot.claims.organizationMembershipGeneration,
              context["offlinePolicy"] as? String == snapshot.claims.offlinePolicy,
              context["offlinePolicyVersion"] as? Int == snapshot.claims.offlinePolicyVersion,
              snapshot.claims.offlinePolicy != "disabled",
              let expiry = context["notAfter"] as? String, let notAfter = Self.instant(expiry) else { return false }
        return notAfter > Date()
    }

    func cancel() {
        lock.lock(); defer { lock.unlock() }
        canceled = true; authenticated = false; attempt = nil; selected = nil; candidates.removeAll()
    }

    private static func instant(_ value: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: value) ?? ISO8601DateFormatter().date(from: value)
    }
}
