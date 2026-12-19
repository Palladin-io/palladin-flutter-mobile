import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:palladin_crypto/palladin_crypto.dart' as core;

import '../../../../core/crypto/member_key_authority.dart';
import '../../../vault/data/datasources/entry_remote_datasource.dart';
import '../../../vault/data/datasources/vault_remote_datasource.dart';
import '../../../vault/data/services/vault_crypto_service.dart';
import '../../../vault/data/services/vault_plaintext_codec.dart';
import '../../../vault/domain/entities/entry_entity.dart';
import '../../domain/entities/mcp_add.dart';
import '../../domain/entities/mcp_server.dart';
import '../../domain/exceptions/mcp_exceptions.dart';
import '../../domain/repositories/mcp_add_repository.dart';
import '../datasources/mcp_remote_datasource.dart';
import '../services/mcp_crypto_service.dart';
import '../services/mcp_entry_reader.dart';
import '../services/mcp_new_server_sealer.dart';
import '../services/mcp_new_server_secret.dart';
import '../upstream/mcp_config_input.dart';
import '../services/mcp_session_revoker.dart';
import '../upstream/mcp_oauth_client.dart';
import '../upstream/mcp_oauth_rules.dart';
import '../upstream/mcp_sign_in_discovery.dart';
import '../upstream/mcp_tools_client.dart';
import '../upstream/mcp_upstream.dart';

const _maxCatalogDocumentBytes = 1000000;
// The rest of the document; a full list of removed tools is the largest part.
const _otherFieldsBytes = 100000;
const _digestAndChangeBytes = 128;

/// One add in memory only: the address, the header values and the key.
/// [clear] drops it at a lock, an account switch or when the screen closes.
class _Flow {
  _Flow(this.session, this.source);

  final McpSession session;
  final McpSourceServer source;
  final headers = <McpHeader>[];

  /// [keyEntry] is the existing Key exactly as it listed the tools.
  ({String headerName, String prefix, String? value, EntryEntity? keyEntry})?
  key;
  McpSignInOffer? offer;
  String? clientMetadataUrl;
  McpSignedIn? signedIn;
  Map<String, dynamic>? catalog;

  /// The sign-in, if any, is handed back to be ended at the provider.
  McpSignedIn? wipe() {
    headers.clear();
    key = null;
    final dropped = signedIn;
    signedIn = null;
    catalog?.clear();
    return dropped;
  }
}

class McpAddRepositoryImpl implements McpAddRepository {
  McpAddRepositoryImpl({
    required this._remote,
    required this._reader,
    required this._vaults,
    required this._entries,
    required this._vaultCrypto,
    required this._sealer,
    required this._oauth,
    required this._revoker,
    McpUpstream? upstream,
    this._crypto = const McpCryptoService(),
    this._now = DateTime.now,
  }) : _upstream = upstream ?? McpUpstream();

  final McpRemoteDatasource _remote;
  final McpEntryReader _reader;
  final VaultRemoteDatasource _vaults;
  final EntryRemoteDatasource _entries;
  final VaultCryptoService _vaultCrypto;
  final McpNewServerSealer _sealer;
  final McpOAuthClient _oauth;
  final McpSessionRevoker _revoker;
  final McpUpstream _upstream;
  final McpCryptoService _crypto;
  final DateTime Function() _now;
  _Flow? _flow;

  @override
  McpAddSource read(String input) {
    clear();
    final source = readMcpSource(input);
    final server = source.servers.firstOrNull;
    if (server == null) {
      throw McpAddException(switch (source.rejected.firstOrNull?.reason) {
        McpSourceRejection.localUrl => McpAddErrorKind.localAddress,
        McpSourceRejection.stdio => McpAddErrorKind.noRemoteServer,
        McpSourceRejection.placeholder => McpAddErrorKind.placeholder,
        McpSourceRejection.notAConfiguration =>
          McpAddErrorKind.notAConfiguration,
        _ => McpAddErrorKind.invalidInput,
      });
    }
    final flow = _flow = _Flow(_session(), server)
      ..headers.addAll(server.extraHeaders);
    if (server.auth case final auth?) {
      flow.key = (
        headerName: auth.headerName,
        prefix: auth.prefix,
        value: auth.secret,
        keyEntry: null,
      );
    }
    return McpAddSource(
      host: server.host,
      name: (server.name?.trim().isNotEmpty ?? false)
          ? server.name!.trim()
          : server.host,
      extraHeaderNames: [for (final header in flow.headers) header.name],
      keyHeaderName: server.auth?.headerName,
      hasPastedKey: server.auth?.secret != null,
      keyHeaderCandidates: server.keyHeaderCandidates,
    );
  }

  @override
  Future<McpAddDetection> detect() async {
    final flow = _current();
    // A recognised key header wins over a sign-in.
    if (flow.key != null || flow.source.keyHeaderCandidates.isNotEmpty) {
      return const McpAddDetection(authKind: McpAuthKind.apiKey);
    }
    return _guard(() async {
      final url = Uri.parse(flow.source.url);
      final probe = await McpToolsClient(_upstream).probe(url);
      flow.session.requireCurrent();
      if (probe.status >= 200 && probe.status < 300) {
        throw const McpAddException(McpAddErrorKind.authNotRequired);
      }
      if (probe.status != 401 && probe.status != 403) {
        throw const McpAddException(McpAddErrorKind.unreachable);
      }
      try {
        final clientMetadataUrl = await _remote.oauthClientMetadataUrl();
        final offer = await McpSignInDiscovery(_upstream).offer(
          flow.source.url,
          probe.challenge,
          clientMetadataUrl: clientMetadataUrl,
        );
        flow.session.requireCurrent();
        // Without a callback address this app cannot sign in.
        final usable = offer.client != null && _oauth.redirectUri != null;
        flow
          ..offer = usable ? offer : null
          ..clientMetadataUrl = clientMetadataUrl;
        return McpAddDetection(
          authKind: usable ? McpAuthKind.oauth : McpAuthKind.apiKey,
          signInHost: Uri.parse(offer.server.issuer).host,
        );
      } on McpOAuthException catch (error) {
        // No sign-in this app may use: the member names the key header.
        if (error.code == McpOAuthCode.unavailable) {
          return const McpAddDetection(authKind: McpAuthKind.apiKey);
        }
        throw const McpAddException(McpAddErrorKind.oauthRefused);
      }
    });
  }

  @override
  Future<McpAddTools> connectWithKey({
    required String headerName,
    String? value,
    EntryEntity? keyEntry,
  }) {
    final flow = _current();
    return _guard(() async {
      final header = headerName.trim();
      if (!isMcpHeaderName(header) && header.toLowerCase() != 'authorization') {
        throw const McpAddException(McpAddErrorKind.invalidInput);
      }
      // A chosen pasted header becomes the key and leaves the extra headers.
      final pasted = flow.headers
          .where((h) => h.name.toLowerCase() == header.toLowerCase())
          .firstOrNull;
      if (pasted != null) flow.headers.remove(pasted);
      final previous = flow.key;
      final auth = switch ((value, keyEntry, pasted, previous)) {
        (final String typed, _, _, _) when typed.trim().isNotEmpty =>
          mcpKeyAuth((name: header, value: typed.trim())),
        (_, null, final McpHeader header, _) => mcpKeyAuth(header),
        (_, null, _, final previous?) when previous.value != null => (
          headerName: header,
          prefix: previous.prefix,
          secret: previous.value,
        ),
        _ => null,
      };
      if (keyEntry == null && auth?.secret == null) {
        throw const McpAddException(McpAddErrorKind.invalidInput);
      }
      final prefix = auth?.prefix ?? '';
      final secret =
          auth?.secret ??
          await _reader.withSecret(
            flow.session,
            keyEntry!,
            readOnly: true,
            (bytes) => _keyValue(bytes),
          );
      final pages = await McpToolsClient(_upstream).list(
        Uri.parse(flow.source.url),
        {
          for (final h in flow.headers) h.name: h.value,
          header: '$prefix$secret',
        },
      );
      flow.session.requireCurrent();
      final catalog = _catalog(pages);
      // A key replaces a sign-in made earlier in this add.
      if (flow.signedIn case final earlier?) {
        flow.signedIn = null;
        unawaited(discardMcpSignIn(_revoker, earlier));
      }
      flow
        ..key = (
          headerName: header,
          prefix: prefix,
          value: keyEntry == null ? secret : null,
          keyEntry: keyEntry,
        )
        ..catalog = catalog;
      return McpAddTools(
        tools: _crypto.tools(catalog, const {
          'classifications': <Object?>[],
        }, now: _now()),
        skippedToolCount: catalog['skippedToolCount'] as int,
      );
    });
  }

  @override
  Future<McpAddTools> signIn() {
    final flow = _current();
    final offer = flow.offer;
    if (offer == null) {
      throw const McpAddException(McpAddErrorKind.oauthRefused);
    }
    return _guard(() async {
      final signedIn = await _oauth.signIn(
        offer,
        serverUrl: flow.source.url,
        clientMetadataUrl: flow.clientMetadataUrl,
      );
      try {
        // A cleared add keeps nothing that finishes after it.
        if (!identical(_flow, flow)) {
          throw const McpAddException(McpAddErrorKind.signInNotCompleted);
        }
        flow.session.requireCurrent();
        // The token goes to the server alone.
        final pages = await McpToolsClient(_upstream)
            .list(Uri.parse(flow.source.url), {
              for (final h in flow.headers) h.name: h.value,
              'Authorization': 'Bearer ${signedIn.tokenState['accessToken']}',
            });
        flow.session.requireCurrent();
        if (!identical(_flow, flow)) {
          throw const McpAddException(McpAddErrorKind.signInNotCompleted);
        }
        final catalog = _catalog(pages);
        // Only the newest sign-in is kept; an earlier one ends.
        if (flow.signedIn case final earlier?) {
          unawaited(discardMcpSignIn(_revoker, earlier));
        }
        flow
          ..signedIn = signedIn
          ..key = null
          ..catalog = catalog;
        return McpAddTools(
          tools: _crypto.tools(catalog, const {
            'classifications': <Object?>[],
          }, now: _now()),
          skippedToolCount: catalog['skippedToolCount'] as int,
          account: signedIn.accountLabel ?? signedIn.subject,
          automaticRefresh: signedIn.refreshes,
        );
      } catch (_) {
        if (!identical(flow.signedIn, signedIn)) {
          unawaited(discardMcpSignIn(_revoker, signedIn));
        }
        rethrow;
      }
    });
  }

  @override
  Future<String> save({
    required String vaultId,
    required String name,
    required String keyLabel,
    String? iconReference,
  }) {
    final flow = _current();
    final key = flow.key;
    final signedIn = flow.signedIn;
    final catalog = flow.catalog;
    if ((key == null && signedIn == null) || catalog == null) {
      throw const McpAddException(McpAddErrorKind.invalidInput);
    }
    return _guard(() async {
      final session = flow.session;
      final vault = await _vaults.getEncryptedVault(vaultId);
      session.requireCurrent();
      final authority = MemberKeyAuthority.of(session.memberPrivateKey);
      final projection = await _vaultCrypto.openVaultProjection(
        json: vault,
        memberPrivateKey: session.memberPrivateKey,
        memberKeyVersion: authority.keyVersion,
        organizationId: session.organizationId,
        vaultId: vaultId,
      );
      Map<String, Object?>? secret;
      try {
        final newKey = key != null && key.keyEntry == null;
        final ids = await _entries.issueCreationChallenges(
          vaultId,
          count: newKey ? 2 : 1,
        );
        session.requireCurrent();
        final entryId = ids.first;
        final keyEntryId = key == null ? null : key.keyEntry?.id ?? ids.last;
        secret = newMcpServerSecret(
          label: name,
          description: null,
          content: {
            'server': {'url': flow.source.url, 'host': flow.source.host},
            'auth': key != null
                ? {
                    'kind': 'header',
                    'headerName': key.headerName,
                    'prefix': key.prefix,
                  }
                : {
                    'kind': 'oauth',
                    'issuer': signedIn!.issuer,
                    'resource': signedIn.resource,
                    'scopes': signedIn.scopes,
                    'preRegisteredClient': null,
                    'subject': signedIn.subject,
                    'accountLabel': signedIn.accountLabel,
                  },
            'extraHeaders': [
              for (final h in flow.headers) {'name': h.name, 'value': h.value},
            ],
          },
          iconReference: iconReference,
          keyEntryId: keyEntryId,
        );
        Future<Map<String, Object?>> seal(McpPackageSecret? existing) async =>
            (await _sealer.seal(
              vault: projection,
              entryId: entryId,
              secret: secret!,
              catalog: catalog,
              tokenState: signedIn?.tokenState,
              newKey: newKey
                  ? (
                      entryId: keyEntryId!,
                      secret: newMcpKeySecret(keyLabel, key.value!),
                    )
                  : null,
              existingKey: existing,
            )).server;
        // The Key that listed the tools; withSecret refuses a newer revision.
        final keyEntity = newKey ? null : key?.keyEntry;
        if (keyEntity != null &&
            (keyEntity.type != EntryType.key || keyEntity.vaultId != vaultId)) {
          throw const McpAddException(McpAddErrorKind.invalidInput);
        }
        final server = keyEntity == null
            ? await seal(null)
            : await _reader.withSecret(
                session,
                keyEntity,
                (bytes) => seal(
                  McpPackageSecret(
                    entryId: keyEntity.id,
                    revision: keyEntity.currentRevision,
                    bytes: bytes,
                  ),
                ),
              );
        session.requireCurrent();
        await _remote.createServer(vaultId, {'vaultId': vaultId, ...server});
        // The tokens now belong to the saved server.
        flow.signedIn = null;
        clear();
        return entryId;
      } finally {
        secret?.clear();
        projection.dispose();
      }
    });
  }

  @override
  void clear() {
    // A sign-in waiting in the browser ends with the add.
    _oauth.cancel();
    final dropped = _flow?.wipe();
    _flow = null;
    if (dropped != null) unawaited(discardMcpSignIn(_revoker, dropped));
  }

  McpSession _session() {
    try {
      return _reader.session();
    } on McpException {
      throw const McpAddException(McpAddErrorKind.locked);
    }
  }

  _Flow _current() {
    final flow = _flow;
    if (flow == null) throw const McpAddException(McpAddErrorKind.locked);
    try {
      flow.session.requireCurrent();
    } on McpException {
      clear();
      throw const McpAddException(McpAddErrorKind.locked);
    }
    return flow;
  }

  /// The tools every client may offer, reduced to fit the catalog document.
  Map<String, dynamic> _catalog(McpToolPages pages) {
    try {
      final listed = core.mcpListTools(messages: pages.messages);
      final count = (jsonDecode(listed)['tools'] as List).length;
      final tools = core.mcpReduceCatalog(
        listedJson: listed,
        maxBytes:
            _maxCatalogDocumentBytes -
            _otherFieldsBytes -
            _digestAndChangeBytes * count,
      );
      return {
        'protocolVersion': pages.protocolVersion,
        'tools': jsonDecode(tools),
        'skippedToolCount': jsonDecode(listed)['skippedToolCount'],
      };
    } on core.PalladinCryptoException catch (error) {
      throw McpAddException(
        error.message.contains('mcp-catalog-too-large')
            ? McpAddErrorKind.tooLarge
            : McpAddErrorKind.invalidResponse,
      );
    }
  }

  static String _keyValue(Uint8List bytes) {
    final secret = VaultPlaintextCodec.parse(
      VaultPlaintextKind.memberSecret,
      bytes,
    );
    try {
      return (secret['content'] as Map)['value'] as String;
    } finally {
      secret.clear();
    }
  }

  Future<T> _guard<T>(Future<T> Function() run) async {
    try {
      return await run();
    } on McpAddException {
      rethrow;
    } on McpUpstreamException catch (error) {
      throw McpAddException(switch (error.code) {
        McpUpstreamCode.unauthorized ||
        McpUpstreamCode.rejected => McpAddErrorKind.rejected,
        McpUpstreamCode.timeout => McpAddErrorKind.timeout,
        McpUpstreamCode.tooLarge => McpAddErrorKind.tooLarge,
        McpUpstreamCode.invalidResponse => McpAddErrorKind.invalidResponse,
        _ => McpAddErrorKind.unreachable,
      });
    } on McpOAuthException catch (error) {
      throw McpAddException(switch (error.code) {
        McpOAuthCode.cancelled ||
        McpOAuthCode.accessDenied => McpAddErrorKind.signInNotCompleted,
        McpOAuthCode.unavailable => McpAddErrorKind.oauthRefused,
        McpOAuthCode.invalidGrant ||
        McpOAuthCode.providerError => McpAddErrorKind.signInNotCompleted,
        _ => McpAddErrorKind.oauthRefused,
      });
    } on McpException catch (error) {
      throw McpAddException(
        error.kind == McpErrorKind.locked
            ? McpAddErrorKind.locked
            : McpAddErrorKind.unknown,
      );
    } on DioException catch (error) {
      throw McpAddException(
        error.response?.statusCode == 403
            ? McpAddErrorKind.forbidden
            : error.response == null
            ? McpAddErrorKind.unreachable
            : McpAddErrorKind.unknown,
      );
    }
  }
}
