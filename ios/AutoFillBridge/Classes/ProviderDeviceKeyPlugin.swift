import CryptoKit
import Flutter
import Foundation

/// Runner-only channel: the app creates, registers and revokes the device key.
/// Signing is reserved to the Credential Provider runtime.
final class ProviderDeviceKeyPlugin: NSObject, FlutterPlugin {
    private let key = try? ProviderDeviceKey()
    private var pending: (userId: String, material: ProviderDeviceKeyMaterial)?

    static func register(with registrar: FlutterPluginRegistrar) {
        registrar.addMethodCallDelegate(ProviderDeviceKeyPlugin(), channel: FlutterMethodChannel(
            name: "io.palladin.mobile/provider-device-key", binaryMessenger: registrar.messenger()))
    }

    func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        let arguments = call.arguments as? [String: Any] ?? [:]
        guard #available(iOS 17.0, *), SecureEnclave.isAvailable, let key else {
            result(call.method == "isAvailable" ? false : FlutterError(code: "unavailable", message: nil, details: nil))
            return
        }
        do {
            switch call.method {
            case "isAvailable":
                result(true)
            case "create":
                let userId = arguments["userId"] as? String ?? ""
                let material = try key.generate(userId: userId)
                let jwk = try material.publicJwk()
                pending = (userId, material)
                result(jwk)
            case "bind":
                guard let keyId = arguments["keyId"] as? String, let userId = arguments["userId"] as? String,
                      let organizationId = arguments["organizationId"] as? String,
                      let apiBaseUrl = arguments["apiBaseUrl"] as? String,
                      let pending, pending.userId == userId else { throw ProviderDeviceKeyError.invalid }
                try key.bind(ProviderDeviceKeyBinding(keyId: keyId, userId: userId,
                    organizationId: organizationId, apiBaseUrl: apiBaseUrl), material: pending.material)
                self.pending = nil
                result(nil)
            case "binding":
                result(key.binding(userId: arguments["userId"] as? String ?? "")?.arguments)
            case "deleteAll":
                pending = nil
                key.deleteAll(); result(nil)
            default:
                result(FlutterMethodNotImplemented)
            }
        } catch {
            result(FlutterError(code: "unavailable", message: nil, details: nil))
        }
    }
}
