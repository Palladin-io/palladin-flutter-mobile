import Flutter
import Foundation
import Security
import sqflite_darwin

/// One short-lived engine uses the app's existing Dart crypto and readonly DB.
/// No app registrar, network bootstrap, analytics or persistent plaintext bridge.
final class MemberCredentialRuntime {
    let request: SharedMemberCredentialRequest
    private var engine: FlutterEngine?
    private var channel: FlutterMethodChannel?
    private var opening: [String: Any]?
    private var onRows: (([SharedMemberCandidate]) -> Void)?
    private var onFailure: ((SharedMemberRuntimeFailure) -> Void)?
    private let handoff: (String, String) throws -> Void
    private let passkeyHandoff: (SharedPasskeyAssertion) throws -> Void
    private let registrationHandoff: (Data, Data) throws -> Void
    private var closed = false
    private var attempt: UUID?
    private var accountSecretReadable = false

    init(request: SharedMemberCredentialRequest, handoff: @escaping (String, String) throws -> Void,
         passkeyHandoff: @escaping (SharedPasskeyAssertion) throws -> Void = { _ in throw SharedMemberSourceError.invalid },
         registrationHandoff: @escaping (Data, Data) throws -> Void = { _, _ in throw SharedMemberSourceError.invalid }) {
        self.request = request; self.handoff = handoff; self.passkeyHandoff = passkeyHandoff
        self.registrationHandoff = registrationHandoff
    }

    func open(databaseURL: URL, masterPassword: String?, masterKey: Data?,
              rows: @escaping ([SharedMemberCandidate]) -> Void,
              failure: @escaping (SharedMemberRuntimeFailure) -> Void) throws {
        guard engine == nil, !closed, (masterPassword != nil) != (masterKey != nil) else { throw SharedMemberSourceError.stale }
        attempt = try request.beginAuthentication()
        var arguments: [String: Any] = ["databasePath": databaseURL.path, "request": request.arguments,
            "claims": request.snapshot.claims.arguments,
            "accountUnlock": try JSONSerialization.jsonObject(with: request.snapshot.accountUnlock)]
        if let masterPassword { arguments["masterPassword"] = masterPassword; accountSecretReadable = true }
        if let masterKey { arguments["masterKey"] = FlutterStandardTypedData(bytes: masterKey) }
        opening = arguments; onRows = rows; onFailure = failure
        // App Store forbids frameworks inside an extension: the Dart program and
        // Flutter runtime are embedded once in the host app (Runner.app/Frameworks).
        let hostFrameworks = Bundle.main.bundleURL
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Frameworks", isDirectory: true)
        guard let assets = Bundle(url: hostFrameworks.appendingPathComponent("App.framework")) else {
            close(); throw SharedMemberSourceError.unavailable
        }
        let project = FlutterDartProject(precompiledDartBundle: assets)
        let runtime = FlutterEngine(name: "palladin-credential-" + request.id, project: project, allowHeadlessExecution: true)
        engine = runtime
        guard runtime.run(withEntrypoint: "autoFillExtensionMain", libraryURI: "package:mobile_palladin/autofill_extension.dart") else {
            close(); throw SharedMemberSourceError.unavailable
        }
        if let registrar = runtime.registrar(forPlugin: "SqflitePlugin") { SqflitePlugin.register(with: registrar) }
        let bridge = FlutterMethodChannel(name: "io.palladin.mobile/autofill-extension", binaryMessenger: runtime.binaryMessenger)
        channel = bridge
        bridge.setMethodCallHandler { [weak self] call, result in self?.handle(call, result: result) ?? result(false) }
    }

    func select(_ candidate: SharedMemberCandidate, host: String, manualConfirmed: Bool) throws {
        let selection = try request.prepareSelection(id: candidate.id, host: host, manualConfirmed: manualConfirmed)
        guard !closed, let channel else { throw SharedMemberSourceError.stale }
        let method = request.registration != nil ? "selectPasskeyRegistration"
            : request.passkey != nil ? "selectPasskey" : "select"
        channel.invokeMethod(method, arguments: selection) { [weak self] value in
            guard let self, !self.closed else { return }
            if value is FlutterError { self.fail() }
        }
    }

    private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        guard !closed else { result(false); return }
        switch call.method {
        case "ready":
            result(nil)
            guard let arguments = opening, let attempt, let channel else { fail(); return }
            opening = nil
            channel.invokeMethod("open", arguments: arguments) { [weak self] value in
                guard let self, !self.closed else { return }
                if (value as? FlutterError)?.code == "PASSKEY_DUPLICATE" { self.fail(.duplicatePasskey); return }
                do {
                    guard let rows = value as? [[String: Any]] else { throw SharedMemberSourceError.unavailable }
                    // This callback belongs to this request's actual successful
                    // KDF/private-key unwrap, not an external authenticated flag.
                    try self.request.authenticationSucceeded(attempt, rows: rows)
                    self.onRows?(self.request.candidates)
                } catch { self.fail() }
            }
        case "readAccountSecret":
            // One read per password attempt, for the snapshot's own account.
            guard accountSecretReadable else { result(nil); return }
            accountSecretReadable = false
            guard let account = try? JSONSerialization.jsonObject(with: request.snapshot.accountUnlock) as? [String: Any],
                  let accountID = account["accountId"] as? String,
                  var secret = SharedAccountSecret.read(accountID: accountID) else { result(nil); return }
            result(FlutterStandardTypedData(bytes: secret))
            secret.resetBytes(in: 0..<secret.count)
        case "providerKey":
            // Only a registration, only for the snapshot's own account.
            guard request.registration != nil, let key = try? ProviderDeviceKey(),
                  let binding = key.binding(userId: request.snapshot.claims.principalId),
                  let point = key.publicPoint(userId: binding.userId) else { result(nil); return }
            var arguments = binding.arguments
            arguments["x"] = WebAuthnBase64URL.encode(point.x)
            arguments["y"] = WebAuthnBase64URL.encode(point.y)
            result(arguments)
        case "providerKeySign":
            guard request.registration != nil, let message = call.arguments as? FlutterStandardTypedData,
                  !message.data.isEmpty, message.data.count <= 4096, let key = try? ProviderDeviceKey(),
                  let signature = try? key.sign(userId: request.snapshot.claims.principalId, message: message.data) else {
                result(nil); return
            }
            result(FlutterStandardTypedData(bytes: signature))
        case "validateSource":
            do { try request.validate(); result(true) } catch { result(false) }
        case "complete":
            do {
                guard let response = call.arguments as? [String: Any] else { throw SharedMemberSourceError.invalid }
                if request.registration != nil { try request.completeRegistration(response, handoff: registrationHandoff) }
                else if request.passkey != nil { try request.completePasskey(response, handoff: passkeyHandoff) }
                else { try request.complete(response, handoff: handoff) }
                result(true)
                DispatchQueue.main.async { [weak self] in self?.close() }
            } catch { result(false); fail() }
        default:
            result(FlutterMethodNotImplemented)
        }
    }

    private func fail(_ reason: SharedMemberRuntimeFailure = .unavailable) {
        let callback = onFailure
        close()
        callback?(reason)
    }

    func close() {
        guard !closed else { return }
        closed = true; request.cancel(); opening = nil; onRows = nil; onFailure = nil; attempt = nil
        accountSecretReadable = false
        guard let channel, let engine else { return }
        self.channel = nil; self.engine = nil
        // Runtime closes its readonly DB and wipes its key before engine teardown.
        channel.invokeMethod("close", arguments: nil) { _ in
            channel.setMethodCallHandler(nil)
            engine.destroyContext()
        }
    }
}

enum SharedMemberRuntimeFailure { case unavailable, duplicatePasskey }

/// Reads the app-written Secret Key item (flutter_secure_storage layout) from
/// the dedicated per-flavor Secret Key Keychain group. That group holds no
/// other key; the extension is not entitled to the app's general group.
enum SharedAccountSecret {
    static func read(accountID: String, bundle: Bundle = .main) -> Data? {
        guard let group = bundle.object(forInfoDictionaryKey: "PalladinSecretKeyKeychainGroup") as? String,
              !group.isEmpty, !group.contains("$("), group.hasSuffix(".secret-key"), !accountID.isEmpty else { return nil }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "flutter_secure_storage_service",
            kSecAttrAccount as String: "palladin.account-secret." + accountID.lowercased(),
            kSecAttrAccessGroup as String: group,
            kSecAttrSynchronizable as String: false,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              var encoded = item as? Data else { return nil }
        defer { encoded.resetBytes(in: 0..<encoded.count) }
        guard let text = String(data: encoded, encoding: .utf8) else { return nil }
        var base64 = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        base64 += String(repeating: "=", count: (4 - base64.count % 4) % 4)
        guard var secret = Data(base64Encoded: base64) else { return nil }
        guard secret.count == 32 else { secret.resetBytes(in: 0..<secret.count); return nil }
        return secret
    }
}
