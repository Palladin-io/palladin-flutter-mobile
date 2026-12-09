// Frozen Dart projections removed in CVT-690; the removal gate compares them
// with the shared core.
import 'package:mobile_palladin/features/vault/domain/entities/custom_field.dart';
import 'package:mobile_palladin/features/vault/domain/entities/sign_in_method.dart';
import 'package:mobile_palladin/features/vault/domain/entities/vault_plaintext.dart';

abstract final class ReferenceProjector {
  static MemberIndex memberIndex(MemberSecret secret) {
    final content = secret.content;
    final credential = content is CredentialSecretContent ? content : null;
    final custom = content.customFields
        .where((field) => (field.kind == 'text' || field.kind == 'multiline'))
        .take(20)
        .map(
          (field) => MemberIndexCustomField(
            id: field.fieldId,
            label: field.label,
            value: field.value as String,
          ),
        )
        .toList(growable: false);
    return MemberIndex(
      entryType: secret.entryType,
      memberLabel: secret.memberLabel,
      description: secret.description,
      icon: secret.icon,
      color: secret.color,
      username: credential?.username,
      urlDomain: credential?.urlDomain,
      customIndex: custom,
    );
  }

  static Map<String, Object?>? agentDiscovery(MemberSecret secret) {
    if (!secret.discoverable) return null;
    final values = _allValues(secret);
    // Discovery carries string values only (shared @palladin/crypto rule);
    // structured custom values such as a sign-in binding are never emitted.
    final fields = [
      for (final entry in secret.agentFieldAccess.entries)
        if (entry.value == AgentFieldAccess.discovery &&
            entry.key != 'agentLabel' &&
            entry.key != 'entryType' &&
            values[entry.key] is String)
          ProjectedAgentField(id: entry.key, value: values[entry.key]),
      ?_signInDiscovery(secret),
    ]..sort((left, right) => left.id.compareTo(right.id));
    return {
      'schema': 'palladin.agent-discovery.v1',
      'entryType': secret.entryType.name,
      'agentLabel': secret.agentLabel,
      'capabilities': _capabilities(secret),
      'fields': fields.map((field) => field.toJson()).toList(),
      if (secret.content case ScriptSecretContent(execution: final value?))
        'execution': value,
    };
  }

  /// The single discoverable, well-formed sign-in method of a Credential.
  /// Ambiguous methods are never exposed and the account is never included.
  static ProjectedAgentField? _signInDiscovery(MemberSecret secret) {
    if (secret.entryType != VaultEntryType.credential) return null;
    if (secret.content.customFields.any(
      (field) => field.kind == SignInMethodField.collectionType,
    )) {
      final value = SignInMethodField.collectionDiscovery(
        [
          for (final field in secret.content.customFields)
            CustomField(
              id: field.fieldId,
              label: '',
              type: CustomFieldType.unknown,
              rawType: field.kind,
              value: field.value,
            ),
        ],
        {
          for (final access in secret.agentFieldAccess.entries)
            if (access.value == AgentFieldAccess.discovery) access.key,
        },
      );
      return value == null
          ? null
          : ProjectedAgentField(
              id: SignInMethodField.collectionDiscoveryFieldId,
              value: value,
            );
    }
    final discoverable = secret.content.customFields
        .where(
          (field) =>
              field.kind == SignInMethodField.type &&
              secret.agentFieldAccess[field.fieldId] ==
                  AgentFieldAccess.discovery,
        )
        .toList(growable: false);
    if (discoverable.length != 1) return null;
    final binding = SignInMethodField.parseValue(discoverable.single.value);
    if (binding == null) return null;
    return ProjectedAgentField(
      id: SignInMethodField.discoveryFieldId,
      value: SignInMethodField.discoveryValue(binding),
    );
  }

  static Map<String, Object?> _allValues(MemberSecret secret) => {
    'memberLabel': secret.memberLabel,
    'agentLabel': secret.agentLabel,
    'description': secret.description,
    'icon': secret.icon?.toJson(),
    'color': secret.color,
    'entryType': secret.entryType.name,
    ...secret.content.fieldValues(),
    for (final field in secret.content.customFields) field.fieldId: field.value,
  };

  static List<String> _capabilities(MemberSecret secret) =>
      switch (secret.entryType) {
        VaultEntryType.script => const ['exec'],
        VaultEntryType.creditCard => const ['inject'],
        _ => const ['get', 'exec', 'inject'],
      };
}
