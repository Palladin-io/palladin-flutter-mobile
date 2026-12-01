import 'agent_key_protection.dart';

/// An existing logical API key the new Agent may be bound to.
class AgentPairingApiKey {
  const AgentPairingApiKey({
    required this.apiKeyId,
    required this.name,
    required this.keyHint,
  });

  final String apiKeyId;
  final String name;

  /// Backend-shortened `prefix…suffix` hint; never the secret.
  final String keyHint;
}

/// A browser-pairing request claimed by the current member.
class AgentPairingClaim {
  const AgentPairingClaim({
    required this.pairingId,
    required this.publicKeyHint,
    required this.expiresAt,
    required this.canCreateApiKey,
    required this.apiKeys,
    this.hostname,
    this.ip,
    this.displayName,
    this.reservedDisplayName,
    this.type,
    this.keyProtection,
  });

  final String pairingId;
  final String? hostname;
  final String? ip;
  final String? displayName;
  final String? reservedDisplayName;
  final String? type;
  final String publicKeyHint;
  final DateTime expiresAt;
  final bool canCreateApiKey;
  final List<AgentPairingApiKey> apiKeys;
  final AgentKeyProtection? keyProtection;

  /// The name the runtime or a previous reservation already supplied.
  String? get suppliedDisplayName {
    final name = reservedDisplayName ?? displayName;
    return name == null || name.isEmpty ? null : name;
  }
}

/// Failure classes of the pairing endpoints; localized in presentation.
enum AgentPairingErrorKind {
  /// The route value is not a pairing UUID; no request was sent.
  invalidPairingId,

  /// 404: expired, already completed, or another organization's request.
  notFound,

  /// 409: the display name is already used.
  nameConflict,
  forbidden,
  validation,
  networkError,
  unknown,
}

class AgentPairingException implements Exception {
  const AgentPairingException(this.kind);

  final AgentPairingErrorKind kind;

  @override
  String toString() => 'AgentPairingException(${kind.name})';
}
