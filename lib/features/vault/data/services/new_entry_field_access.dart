import '../../domain/entities/vault_plaintext.dart';

/// One policy for ordinary creation and received independent copies. This
/// creates visibility metadata, not an Agent grant or permission to deliver.
Map<String, AgentFieldAccess> newEntryFieldAccess(
  VaultEntryType type,
  MemberSecretContent content, {
  bool discoverDescription = false,
  bool exposeUsername = false,
  bool exposeDomain = false,
  Set<String> discoverableCustomFieldIds = const {},
}) => {
  if (type != VaultEntryType.bankAccount)
    ..._agentFieldAccess(
      type,
      content,
      discoverDescription: discoverDescription,
      exposeUsername: exposeUsername,
      exposeDomain: exposeDomain,
      discoverableCustomFieldIds: discoverableCustomFieldIds,
    )
  else
    for (final id in [
      'memberLabel',
      'agentLabel',
      'description',
      'icon',
      'color',
      'entryType',
      ...content.fieldValues().keys,
      for (final field in content.customFields) field.fieldId,
    ])
      id: AgentFieldAccess.never,
};

Map<String, AgentFieldAccess> _agentFieldAccess(
  VaultEntryType type,
  MemberSecretContent content, {
  required bool discoverDescription,
  required bool exposeUsername,
  required bool exposeDomain,
  required Set<String> discoverableCustomFieldIds,
}) => {
  'memberLabel': AgentFieldAccess.never,
  'agentLabel': AgentFieldAccess.discovery,
  'description': discoverDescription
      ? AgentFieldAccess.discovery
      : AgentFieldAccess.never,
  'icon': AgentFieldAccess.never,
  'color': AgentFieldAccess.never,
  'entryType': AgentFieldAccess.discovery,
  for (final id in content.fieldValues().keys)
    id: switch ((type, id)) {
      (VaultEntryType.credential, 'credential.username') =>
        exposeUsername
            ? AgentFieldAccess.discovery
            : AgentFieldAccess.onGrantValue,
      (VaultEntryType.credential, 'credential.urlDomain') =>
        exposeDomain ? AgentFieldAccess.discovery : AgentFieldAccess.never,
      (VaultEntryType.credential, 'credential.totp') =>
        AgentFieldAccess.onGrantDerived,
      (VaultEntryType.script, 'script.interpreter') =>
        AgentFieldAccess.discovery,
      (VaultEntryType.script, 'script.source' || 'script.refs') =>
        AgentFieldAccess.onGrantRuntime,
      (VaultEntryType.creditCard, 'creditCard.billingAddress') =>
        (content as CreditCardSecretContent).billingAddress == null
            ? AgentFieldAccess.never
            : AgentFieldAccess.onGrantRuntime,
      (VaultEntryType.creditCard, 'notes') => AgentFieldAccess.never,
      (VaultEntryType.creditCard, 'creditCard.cvv') => AgentFieldAccess.never,
      (VaultEntryType.creditCard, _) => AgentFieldAccess.onGrantRuntime,
      _ => AgentFieldAccess.onGrantValue,
    },
  for (final field in content.customFields)
    field.fieldId:
        !const {'text', 'multiline', 'concealed', 'totp'}.contains(field.kind)
        ? AgentFieldAccess.never
        : field.kind == 'totp'
        ? AgentFieldAccess.onGrantDerived
        : type == VaultEntryType.creditCard
        ? AgentFieldAccess.onGrantRuntime
        // A concealed value never reaches the organization-wide Discovery.
        : discoverableCustomFieldIds.contains(field.fieldId) &&
              field.kind != 'concealed' &&
              type != VaultEntryType.script
        ? AgentFieldAccess.discovery
        : type == VaultEntryType.script
        ? AgentFieldAccess.onGrantRuntime
        : AgentFieldAccess.onGrantValue,
};
