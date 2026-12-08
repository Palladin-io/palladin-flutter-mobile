import 'dart:convert';
import 'dart:typed_data';

import 'package:palladin_crypto/palladin_crypto.dart' as core;

import '../../../domain/entities/entry_share.dart';

/// The core's JSON model of a share scope.
String entryShareScopeJson(EntryShareScope scope) => jsonEncode({
  'shareId': scope.shareId,
  'organizationId': scope.organizationId,
  'vaultId': scope.vaultId,
  'entryId': scope.entryId,
  'sourceRevision': scope.sourceRevision,
  'expiresAt': scope.expiresAt,
});

/// `PLDN-ENTRY-SHARE-v1` AAD from the Rust core; any contract violation is
/// the generic snapshot error.
Uint8List entryShareAad(EntryShareScope scope) {
  try {
    return core.entryShareAad(scopeJson: entryShareScopeJson(scope));
  } on core.PalladinCryptoException {
    throw const EntryShareException(EntryShareErrorKind.invalidSnapshot);
  }
}
