import 'package:unorm_dart/unorm_dart.dart' as unicode;

import '../../../../core/url/credential_host.dart';
import '../../../vault/domain/entities/agent_visibility_policy.dart'
    as visibility;
import '../../../vault/domain/entities/custom_field.dart';
import '../../../vault/domain/entities/totp_config.dart';
import '../../../vault/domain/entities/vault_plaintext.dart';
import '../../../vault/data/services/new_entry_field_access.dart';
import '../../domain/entities/submission_review.dart';

/// Frozen by palladin-protocol contracts/agent-submission; payload v2 adds
/// typed custom fields and sparse updates, and v4 is v2 whose `url` may be any
/// address. v3 belongs to MCP servers, which are reviewed on the web panel.
const submissionPayloadV1Schema = 'palladin.agent-submission-payload.v1';
const submissionPayloadV2Schema = 'palladin.agent-submission-payload.v2';
const submissionPayloadV4Schema = 'palladin.agent-submission-payload.v4';

const _entryTypeKey = 0;
const _entryTypeCredential = 1;

/// The core verified this payload against the submission contract; these
/// readers only map it. Secrets enter an Entry exactly as the Agent sent them.
final class SubmissionPayload {
  SubmissionPayload(Map<String, dynamic> json)
    : schema = json['schema'] as String? ?? '',
      entryType = switch ((json['identity'] as Map?)?['entryType']) {
        _entryTypeKey => SubmissionEntryType.key,
        _entryTypeCredential => SubmissionEntryType.credential,
        _ => SubmissionEntryType.unknown,
      },
      label = json['label'] as String?,
      description = json['description'] as String?,
      content = Map<String, dynamic>.from(json['content'] as Map? ?? const {}) {
    if (schema != submissionPayloadV1Schema && !isSparse) {
      throw const SubmissionException(SubmissionErrorKind.unverified);
    }
  }

  final String schema;
  final SubmissionEntryType entryType;
  final String? label;
  final String? description;
  final Map<String, dynamic> content;

  /// Payloads with custom fields, a description and optional values (v2, v4).
  bool get isSparse =>
      schema == submissionPayloadV2Schema ||
      schema == submissionPayloadV4Schema;
  String? get username => content['username'] as String?;
  String? get password => content['password'] as String?;
  String? get value => content['value'] as String?;
  String? get url => content['url'] as String?;
  String? get notes => content['notes'] as String?;

  List<Map<String, dynamic>> get customFields => [
    for (final field in content['customFields'] as List? ?? const [])
      if (field is Map) Map<String, dynamic>.from(field),
  ];

  /// A sparse update can be saved as new only when every required value
  /// and label exists.
  bool get canCreateEntry =>
      !isSparse ||
      (switch (entryType) {
            SubmissionEntryType.credential =>
              (username?.isNotEmpty ?? false) &&
                  (password?.isNotEmpty ?? false),
            SubmissionEntryType.key => value?.isNotEmpty ?? false,
            SubmissionEntryType.unknown => false,
          } &&
          customFields.every((field) => field['label'] is String));

  bool get replacesSecret => !isSparse || password != null;

  /// Proposed custom fields for review.
  List<SubmissionCustomField> get reviewFields => [
    for (final field in customFields)
      SubmissionCustomField(
        id: field['id'] as String,
        label: field['label'] as String?,
        type: CustomFieldType.fromWire(field['type'] as String?),
        value: field['value'] is String ? field['value'] as String : '',
        totp: field['value'] is Map
            ? TotpConfig.fromJson(Map<String, dynamic>.from(field['value']))
            : null,
      ),
  ];

  /// Vault protocol 2 fails closed on non-NFC strings, so such a submission
  /// is refused rather than altered.
  void assertNfcSecrets() {
    for (final value in content.values) {
      if (value is String && unicode.nfc(value) != value) {
        throw const SubmissionException(SubmissionErrorKind.secretNotNfc);
      }
    }
  }
}

/// Website host of a submitted credential URL; only http(s) URLs qualify.
String? submissionHost(String? url) {
  final uri = url == null ? null : Uri.tryParse(url);
  if (uri == null || (uri.scheme != 'https' && uri.scheme != 'http')) {
    return null;
  }
  return boundaryCredentialHost(url!);
}

/// Builds the complete MemberSecret of a new Entry. Custom fields proposed by
/// the Agent are never shared with Agents until the owner changes that.
MemberSecret newEntrySecretFromSubmission(
  SubmissionPayload payload, {
  required String label,
  String? iconReference,
}) {
  if (!payload.canCreateEntry) {
    throw const SubmissionException(SubmissionErrorKind.unverified);
  }
  payload.assertNfcSecrets();
  final name = unicode.nfc(label.trim());
  if (name.isEmpty) {
    throw const SubmissionException(SubmissionErrorKind.unverified);
  }
  final custom = [
    for (final field in payload.customFields)
      VaultCustomField(
        id: VaultCustomField.bareId(field['id'] as String),
        label: field['label'] as String,
        kind: field['type'] as String,
        value: switch (field['value']) {
          final Map totp => CredentialSecretContent.canonicalTotp(totp),
          final other => other,
        },
      ),
  ];
  final MemberSecretContent content = switch (payload.entryType) {
    SubmissionEntryType.credential => CredentialSecretContent(
      username: payload.username ?? '',
      password: payload.password ?? '',
      url: _nfc(payload.url),
      urlDomain: submissionHost(payload.url),
      totp: null,
      notes: _nfc(payload.notes),
      customFields: custom,
    ),
    SubmissionEntryType.key => KeySecretContent(
      value: payload.value ?? '',
      url: _nfc(payload.url),
      notes: _nfc(payload.notes),
      customFields: custom,
    ),
    SubmissionEntryType.unknown => throw const SubmissionException(
      SubmissionErrorKind.unverified,
    ),
  };
  final type = payload.entryType == SubmissionEntryType.key
      ? VaultEntryType.key
      : VaultEntryType.credential;
  return MemberSecret(
    entryType: type,
    memberLabel: name,
    agentLabel: name,
    description: payload.isSparse ? payload.description : null,
    icon: VaultPlaintextIcon.fromReference(iconReference),
    color: null,
    discoverable: true,
    content: content,
    agentFieldAccess: {
      ...newEntryFieldAccess(type, content),
      for (final field in custom) field.fieldId: AgentFieldAccess.never,
    },
  );
}

/// The next revision of an existing Entry after an update submission, in the
/// adapted content shape `CanonicalEntryDetailService.update` consumes. Only
/// fields present in the payload change; existing custom fields keep their
/// Agent access and new ones are never shared.
final class SubmissionUpdate {
  const SubmissionUpdate({
    required this.label,
    required this.description,
    required this.content,
    required this.policy,
  });

  final String label;
  final String description;
  final Map<String, dynamic> content;
  final visibility.AgentVisibilityPolicy policy;
}

SubmissionUpdate mergeSubmissionUpdate({
  required SubmissionPayload payload,
  required SubmissionEntryType currentType,
  required String currentLabel,
  required String? currentDescription,
  required Map<String, dynamic> currentContent,
  required visibility.AgentVisibilityPolicy currentPolicy,
}) {
  if (payload.entryType != currentType ||
      currentType == SubmissionEntryType.unknown) {
    throw const SubmissionException(SubmissionErrorKind.typeMismatch);
  }
  payload.assertNfcSecrets();
  final proposed = payload.content;
  final content = Map<String, dynamic>.from(currentContent);
  final access = Map<String, visibility.AgentFieldAccess>.of(
    currentPolicy.fields,
  );
  for (final key in const ['username', 'password', 'value']) {
    final value = proposed[key];
    if (value is String) content[key] = value;
  }
  if (proposed.containsKey('url')) {
    content['url'] = proposed['url'];
    if (currentType == SubmissionEntryType.credential) {
      content['urlDomain'] = submissionHost(payload.url);
    }
    // A submission never widens Agent access to a newly added Key URL.
    if (currentType == SubmissionEntryType.key) {
      access.putIfAbsent('url', () => visibility.AgentFieldAccess.never);
    }
  }
  if (proposed.containsKey('notes')) content['notes'] = proposed['notes'];
  if (payload.isSparse) {
    final fields = [
      for (final field in content['fields'] as List? ?? const [])
        if (field is Map) Map<String, dynamic>.from(field),
    ];
    for (final field in payload.customFields) {
      final id = VaultCustomField.bareId(field['id'] as String);
      final index = fields.indexWhere((existing) => existing['id'] == id);
      final existing = index < 0 ? null : fields[index];
      if (existing != null && existing['type'] != field['type']) {
        throw const SubmissionException(SubmissionErrorKind.unverified);
      }
      final label = field['label'] as String? ?? existing?['label'] as String?;
      if (label == null || label.isEmpty) {
        throw const SubmissionException(SubmissionErrorKind.unverified);
      }
      final next = {
        'id': id,
        'label': label,
        'type': field['type'],
        'value': switch (field['value']) {
          final Map totp => CredentialSecretContent.canonicalTotp(totp),
          final other => other,
        },
        'agentVisible': existing?['agentVisible'] ?? false,
      };
      if (existing != null) {
        fields[index] = next;
      } else {
        fields.add(next);
        access[id] = visibility.AgentFieldAccess.never;
      }
    }
    content['fields'] = fields;
  }
  final rename = payload.label?.trim();
  return SubmissionUpdate(
    label: rename == null || rename.isEmpty
        ? currentLabel
        : unicode.nfc(rename),
    description:
        (payload.isSparse ? payload.description : null) ??
        currentDescription ??
        '',
    content: content,
    policy: currentPolicy.copyWith(fields: access),
  );
}

String? _nfc(String? value) => value == null ? null : unicode.nfc(value);
