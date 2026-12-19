import 'dart:convert';

import 'package:palladin_crypto/palladin_crypto.dart' as core;

import '../../domain/entities/entry_entity.dart';

/// Agent grant projections of an authenticated canonical MemberSecret,
/// computed by the shared core. Approval UI keeps its policy field ids; this
/// boundary maps them to MemberSecret ids and back.
abstract final class AgentVisibilityProjector {
  /// Policy-authorized grantable fields, in UI policy ids. As on the web, an
  /// optional field without a value stays grantable and projects as `null`.
  static List<String> grantableFieldIds(Map<String, dynamic> secret) {
    final type = _type(secret);
    final candidates =
        (jsonDecode(_project(secret, 'grantableFieldIds', const [])) as List)
            .cast<String>();
    return [for (final id in candidates) policyFieldId(type, id)];
  }

  /// The GrantPayload v3 of [fieldIds] (UI policy, grant or MemberSecret ids):
  /// v2 plus the Member's label on every granted custom field, so an Agent
  /// can select it by name.
  static Map<String, dynamic> grantPayloadV3(
    Map<String, dynamic> secret,
    Iterable<String> fieldIds,
  ) {
    final type = _type(secret);
    final ids = {for (final id in fieldIds) memberSecretFieldId(type, id)};
    return Map<String, dynamic>.from(
      jsonDecode(_project(secret, 'grantPayloadV3', ids.toList()..sort()))
          as Map,
    );
  }

  /// The sorted MemberSecret ids of [fieldIds] (UI policy, grant or
  /// MemberSecret ids) that a grant envelope is built from.
  static List<String> grantMemberSecretFieldIds(
    Map<String, dynamic> secret,
    Iterable<String> fieldIds,
  ) {
    final type = _type(secret);
    final ids = {for (final id in fieldIds) memberSecretFieldId(type, id)};
    if (ids.isEmpty) {
      throw const FormatException('Grant requires an approved field');
    }
    return ids.toList()..sort();
  }

  static List<String> retainGrantableFields({
    required EntryType type,
    required List<String> selectedFieldIds,
    required List<String> grantableFieldIds,
  }) {
    final selected = selectedFieldIds
        .map((id) => policyFieldId(type, memberSecretFieldId(type, id)))
        .toSet();
    return grantableFieldIds
        .where(
          (id) => selected.contains(
            policyFieldId(type, memberSecretFieldId(type, id)),
          ),
        )
        .toList(growable: false);
  }

  /// Returns the exact field ids submitted with the Grant scope.
  ///
  /// Vault Protocol 2 carries this list structurally but does not bind it into
  /// the Grant payload AAD. Deriving it from the completed plaintext still
  /// prevents producer-side mapping drift and lets consumers reject an
  /// inconsistent structural record.
  static List<String> grantPayloadFieldIds(Map<String, dynamic> payload) {
    final fields = payload['fields'];
    if (!const {
          'palladin.grant-payload.v1',
          'palladin.grant-payload.v2',
          'palladin.grant-payload.v3',
        }.contains(payload['schema']) ||
        fields is! List) {
      throw const FormatException('Malformed production Grant payload');
    }
    final ids = <String>[];
    for (final field in fields) {
      if (field is! Map || field['id'] is! String) {
        throw const FormatException('Malformed production Grant field');
      }
      ids.add(field['id'] as String);
    }
    if (ids.isEmpty || ids.toSet().length != ids.length) {
      throw const FormatException('Malformed production Grant field set');
    }
    final sorted = [...ids]..sort();
    for (var index = 0; index < ids.length; index++) {
      if (ids[index] != sorted[index]) {
        throw const FormatException('Production Grant fields are not sorted');
      }
    }
    return List.unmodifiable(ids);
  }

  /// The MemberSecret field id of a UI policy, grant or MemberSecret id.
  static String memberSecretFieldId(EntryType type, String id) =>
      switch ((type, id)) {
        (_, 'key.notes' || 'credential.notes' || 'script.notes') => 'notes',
        (EntryType.key, 'value' || 'url') => 'key.$id',
        (
          EntryType.credential,
          'username' || 'password' || 'url' || 'urlDomain' || 'totp',
        ) =>
          'credential.$id',
        (EntryType.script, 'script') => 'script.source',
        (EntryType.script, 'interpreter' || 'refs') => 'script.$id',
        (EntryType.creditCard, final value)
            when const {
              'cardholderName',
              'cardNumber',
              'cvv',
              'expiryMonth',
              'expiryYear',
              'billingAddress',
            }.contains(value) =>
          'creditCard.$value',
        (_, final value) when _isUuid(value) => 'custom:$value',
        _ => id,
      };

  /// The UI policy id of a MemberSecret field id.
  static String policyFieldId(EntryType type, String id) => switch (id) {
    'script.source' => 'script',
    final value when value.startsWith('custom:') => value.substring(7),
    final value
        when value.startsWith('key.') ||
            value.startsWith('credential.') ||
            value.startsWith('script.') ||
            value.startsWith('creditCard.') =>
      value.substring(value.indexOf('.') + 1),
    _ => id,
  };

  static EntryType _type(Map<String, dynamic> secret) =>
      switch (secret['entryType']) {
        'key' => EntryType.key,
        'credential' => EntryType.credential,
        'script' => EntryType.script,
        'creditCard' => EntryType.creditCard,
        'passkey' => EntryType.passkey,
        _ => throw const FormatException('Unknown canonical Entry type'),
      };

  static String _project(
    Map<String, dynamic> secret,
    String kind,
    List<String> fieldIds,
  ) {
    try {
      return core.plaintextProject(
        kind: kind,
        secretJson: jsonEncode(secret),
        fieldIds: fieldIds,
        nowMs: 0,
      );
    } on core.PalladinCryptoException catch (error) {
      throw FormatException(error.message);
    }
  }

  static bool _isUuid(String value) => RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
  ).hasMatch(value);
}
