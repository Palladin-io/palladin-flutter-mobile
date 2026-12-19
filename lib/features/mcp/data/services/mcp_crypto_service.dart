import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:palladin_crypto/palladin_crypto.dart' as core;

import '../../../../core/crypto/envelope/envelope_contract.dart';
import '../../../../core/crypto/recipient_key_wrapper.dart';
import '../../../vault/data/services/vault_plaintext_codec.dart';
import '../../../vault/data/services/vault_protocol/vault_signing_key.dart';
import '../../domain/entities/mcp_server.dart';
import '../models/mcp_server_model.dart';
import 'mcp_entry_reader.dart';
import 'mcp_server_material.dart';

/// The opened documents a member sees, with the revisions they came from.
final class McpShownDocuments implements McpShownRevision {
  const McpShownDocuments({
    required this.policyRevision,
    required this.policy,
    required this.catalogRevision,
    required this.catalog,
    required this.proposal,
    this.proposalDocument,
  });

  final String policyRevision;
  final Map<String, dynamic> policy;
  final String catalogRevision;

  /// Null when the catalog does not verify; its tools are never shown then.
  final Map<String, dynamic>? catalog;
  final McpProposalModel? proposal;

  /// The opened proposal of a change offered for a decision.
  final Map<String, dynamic>? proposalDocument;

  Map<String, dynamic> policyWithAgentReconnect(bool enabled) => {
    ...policy,
    'agentsCanReconnect': enabled,
  };

  /// Without [approvedToolsDigest] changes apply automatically; with it,
  /// exactly the shown catalog is approved.
  Map<String, dynamic> policyWithApproval({String? approvedToolsDigest}) => {
    ...policy,
    'autoApproveToolChanges': approvedToolsDigest == null,
    'approvedCatalogRef': approvedToolsDigest == null
        ? null
        : catalog!['catalogRef'],
    'approvedToolsDigest': approvedToolsDigest,
  };

  Map<String, dynamic> policyWithClassification(String tool, String? access) =>
      {
        ...policy,
        // Tool names are ASCII, so code unit order is the byte order the
        // contract asks for.
        'classifications': [
          for (final item in (policy['classifications'] as List).cast<Map>())
            if (item['tool'] != tool) item,
          if (access != null) {'tool': tool, 'access': access},
        ]..sort((a, b) => (a['tool'] as String).compareTo(b['tool'] as String)),
      };
}

/// The caller's own Vault key and its version from the opened key envelope.
final class McpVaultKey {
  const McpVaultKey(this.handle, this.version);

  final core.SecretKeyHandle handle;
  final int version;
}

/// Opened policy, and the catalog and proposal as text for a worker isolate.
typedef McpOpenedTexts = ({
  Map<String, dynamic> policy,
  String? catalog,
  String? proposal,
});

/// An opened Entry of an access package. The caller wipes [bytes].
final class McpPackageSecret {
  const McpPackageSecret({
    required this.entryId,
    required this.revision,
    required this.bytes,
  });

  final String entryId;
  final String revision;
  final Uint8List bytes;
}

/// Seals and opens MCP documents through the shared core. Expected revisions
/// and key versions come from the response fields beside an envelope and from
/// the opened MemberSecret, never from the envelope.
class McpCryptoService {
  const McpCryptoService({this.workerInit = core.PalladinCrypto.init});

  /// Starts the core in a worker isolate; host tests load their own build.
  final Future<void> Function() workerInit;

  /// Opens the policy and the catalog with the server's keys. The catalog
  /// stays text: [shownDocuments] decodes it away from the UI isolate.
  Future<McpOpenedTexts> openDocuments(
    McpSession session,
    McpServerMaterial material,
    McpServerModel server,
  ) async {
    final policy = _open('mcpToolPolicy', material.policyKey, {
      ...material.scope,
      'policyRevision': server.policyRevision,
      'stateKeyVersion': material.stateKeyVersion,
    }, server.policy);
    final catalog = await _openCatalog(session, material, server, policy);
    return (
      policy: policy,
      catalog: catalog,
      proposal: catalog == null
          ? null
          : await _openProposal(session, material, server, policy),
    );
  }

  /// Only a change made for the shown catalog of a server in approval mode is
  /// offered for a decision; the Agent runtime handles the rest.
  Future<String?> _openProposal(
    McpSession session,
    McpServerMaterial material,
    McpServerModel server,
    Map<String, dynamic> policy,
  ) async {
    final proposal = server.proposal;
    if (proposal == null ||
        proposal.baseCatalogRevision != server.catalogRevision ||
        policy['autoApproveToolChanges'] == true) {
      return null;
    }
    session.requireCurrent();
    String? opened;
    try {
      opened = await core.mcpOpenObjectAsync(
        kind: 'mcpCatalogProposal',
        key: material.catalogKey,
        contextJson: jsonEncode({
          ...material.scope,
          'baseCatalogRevision': proposal.baseCatalogRevision,
        }),
        envelopeJson: jsonEncode(proposal.proposal),
      );
    } on core.PalladinCryptoException {
      opened = null;
    }
    session.requireCurrent();
    return opened;
  }

  /// Decodes an opened catalog of up to 1000 tools and classifies each tool
  /// in a worker isolate; no key leaves the UI isolate. Tools are null when
  /// the catalog cannot be shown.
  Future<(McpShownDocuments, List<McpTool>?, McpCatalogChange?)> shownDocuments(
    McpServerModel server,
    McpOpenedTexts opened, {
    required DateTime now,
  }) async {
    final init = workerInit;
    final policy = opened.policy;
    final text = opened.catalog;
    final proposalText = opened.proposal;
    final changeId = server.proposal?.changeId;
    final (catalog, tools, proposal, change) = text == null
        ? (null, null, null, null)
        : await Isolate.run(() async {
            await init();
            const crypto = McpCryptoService();
            final catalog = jsonDecode(text) as Map<String, dynamic>;
            final List<McpTool> tools;
            try {
              tools = crypto.tools(catalog, policy, now: now);
            } on core.PalladinCryptoException {
              return (catalog, null, null, null);
            }
            if (proposalText == null || changeId == null) {
              return (catalog, tools, null, null);
            }
            final proposal = jsonDecode(proposalText) as Map<String, dynamic>;
            try {
              return (
                catalog,
                tools,
                proposal,
                crypto._change(changeId, catalog, tools, proposal, policy, now),
              );
            } on core.PalladinCryptoException {
              return (catalog, tools, null, null);
            }
          });
    return (
      McpShownDocuments(
        policyRevision: server.policyRevision,
        policy: policy,
        catalogRevision: server.catalogRevision,
        catalog: catalog,
        proposal: server.proposal,
        proposalDocument: proposal,
      ),
      tools,
      change,
    );
  }

  /// Added, changed and removed tools of [proposal] against the approved
  /// [catalog]; an unchanged digest is no change.
  McpCatalogChange _change(
    String changeId,
    Map<String, dynamic> catalog,
    List<McpTool> approved,
    Map<String, dynamic> proposal,
    Map<String, dynamic> policy,
    DateTime now,
  ) {
    final digests = {
      for (final tool in _tools(catalog))
        tool['name'] as String: tool['toolDigest'],
    };
    final before = {for (final tool in approved) tool.name: tool};
    final after = tools(proposal, policy, now: now);
    final proposed = {
      for (final tool in _tools(proposal))
        tool['name'] as String: tool['toolDigest'],
    };
    return McpCatalogChange(
      changeId: changeId,
      skippedToolCount: proposal['skippedToolCount'] as int? ?? 0,
      tools: [
        for (final tool in after)
          if (!digests.containsKey(tool.name))
            McpToolChange(kind: McpCatalogChangeKind.added, tool: tool)
          else if (digests[tool.name] != proposed[tool.name])
            McpToolChange(
              kind: McpCatalogChangeKind.changed,
              tool: tool,
              before: before[tool.name],
            ),
        for (final tool in approved)
          if (!proposed.containsKey(tool.name))
            McpToolChange(kind: McpCatalogChangeKind.removed, tool: tool),
      ],
    );
  }

  /// The catalog is the one large object, so the core opens it on its own
  /// thread. Nothing starts after a lock, and a result that arrives after one
  /// is dropped.
  Future<String?> _openCatalog(
    McpSession session,
    McpServerMaterial material,
    McpServerModel server,
    Map<String, dynamic> policy,
  ) async {
    final context = {
      ...material.scope,
      'catalogRevision': server.catalogRevision,
    };
    session.requireCurrent();
    String? opened;
    try {
      // The server's column alone cannot switch the approval check off.
      opened =
          server.autoApproveToolChanges &&
              policy['autoApproveToolChanges'] == true
          ? await core.mcpOpenObjectAsync(
              kind: 'mcpCatalog',
              key: material.catalogKey,
              contextJson: jsonEncode(context),
              envelopeJson: jsonEncode(server.catalog),
            )
          : await core.mcpOpenApprovedCatalogAsync(
              key: material.catalogKey,
              contextJson: jsonEncode({
                ...context,
                'approvedCatalogRef': policy['approvedCatalogRef'],
                'approvedToolsDigest': policy['approvedToolsDigest'],
              }),
              envelopeJson: jsonEncode(server.catalog),
            );
    } on core.PalladinCryptoException {
      opened = null;
    }
    session.requireCurrent();
    return opened;
  }

  /// Host of [url] as the core reads it; Dart's `Uri` writes international
  /// names differently.
  String host(String url) =>
      core.mcpServerOrigin(url: url).replaceFirst('https://', '');

  /// The tokens of [tokenState] at [stateRevision], bound to the issuer and
  /// the server origin of [material]. The caller clears them.
  Map<String, dynamic> openTokenState(
    McpServerMaterial material, {
    required String stateRevision,
    required Map<String, dynamic> tokenState,
  }) {
    final issuer = material.issuer;
    if (issuer == null) throw const FormatException('No sign-in');
    return _open('mcpTokenState', material.stateKey, {
      ...material.scope,
      'stateRevision': stateRevision,
      'stateKeyVersion': material.stateKeyVersion,
      'issuer': issuer,
      'serverOrigin': core.mcpServerOrigin(url: material.serverUrl),
    }, tokenState);
  }

  /// [tokenState] of a new sign-in at [stateRevision]. The tokens must belong
  /// to the issuer and the server of [material].
  Map<String, dynamic> sealTokenState(
    McpServerMaterial material, {
    required String stateRevision,
    required Map<String, dynamic> tokenState,
  }) {
    final issuer = material.issuer;
    if (issuer == null) throw const FormatException('No sign-in');
    final context = {
      ...material.scope,
      'stateRevision': stateRevision,
      'stateKeyVersion': material.stateKeyVersion,
    };
    final sealed = _seal(
      'mcpTokenState',
      material.stateKey,
      context,
      tokenState,
    );
    _open('mcpTokenState', material.stateKey, {
      ...context,
      'issuer': issuer,
      'serverOrigin': core.mcpServerOrigin(url: material.serverUrl),
    }, sealed).clear();
    return sealed;
  }

  /// The same tokens under the rotated state key, as the next state revision.
  /// The tokens exist only inside this method.
  Map<String, Object?> rotateTokenState(
    McpServerMaterial previous,
    McpServerMaterial next, {
    required String stateRevision,
    required Map<String, dynamic> tokenState,
  }) {
    final tokens = openTokenState(
      previous,
      stateRevision: stateRevision,
      tokenState: tokenState,
    );
    try {
      return _seal('mcpTokenState', next.stateKey, {
        ...next.scope,
        'stateRevision': nextRevision(stateRevision),
        'stateKeyVersion': next.stateKeyVersion,
      }, tokens);
    } finally {
      tokens.clear();
    }
  }

  /// New state and policy keys, one version higher, in [current]; the catalog
  /// key stays, because every Agent with discovery knows it anyway.
  static Uint8List rotatedMemberSecret(Uint8List current) {
    final secret = VaultPlaintextCodec.parse(
      VaultPlaintextKind.memberSecret,
      current,
    );
    final fresh = jsonDecode(core.mcpGenerateKeys()) as Map<String, dynamic>;
    try {
      final content = secret['content'] as Map<String, dynamic>;
      final version = (content['stateKey'] as Map)['version'] as int;
      content['stateKey'] = {
        'version': version + 1,
        'value': (fresh['stateKey'] as Map)['value'],
      };
      content['policyKey'] = {'value': (fresh['policyKey'] as Map)['value']};
      return VaultPlaintextCodec.encode(
        VaultPlaintextKind.memberSecret,
        secret,
      );
    } finally {
      secret.clear();
      fresh.clear();
    }
  }

  /// Whether the stored session can renew itself; no token leaves this method.
  bool? hasRefreshToken(McpServerMaterial material, McpServerModel server) {
    final issuer = material.issuer;
    final tokenState = server.tokenState;
    if (issuer == null || tokenState == null) return null;
    try {
      final state = _open('mcpTokenState', material.stateKey, {
        ...material.scope,
        'stateRevision': server.stateRevision,
        'stateKeyVersion': material.stateKeyVersion,
        'issuer': issuer,
        'serverOrigin': core.mcpServerOrigin(url: material.serverUrl),
      }, tokenState);
      final result = state['refreshToken'] != null;
      state.clear();
      return result;
    } on core.PalladinCryptoException {
      return null;
    }
  }

  /// The policy that follows [policyRevision].
  Map<String, dynamic> sealNextPolicy(
    McpServerMaterial material,
    String policyRevision,
    Map<String, dynamic> policy,
  ) => _seal('mcpToolPolicy', material.policyKey, {
    ...material.scope,
    'policyRevision': nextRevision(policyRevision),
    'stateKeyVersion': material.stateKeyVersion,
  }, policy);

  /// The first catalog, the default policy and the submitted tokens of a new
  /// server, all at revision 1. Digests and the catalog reference come from
  /// the new catalog key; the Agent that submitted the server has none.
  Map<String, Object?> sealNewObjects(
    McpServerMaterial material, {
    required Map<String, dynamic> catalog,
    required Map<String, dynamic>? tokenState,
  }) {
    final scope = jsonEncode(material.scope);
    final tools = [
      for (final tool in (catalog['tools'] as List).cast<Map>())
        {
          ...tool.cast<String, Object?>(),
          'toolDigest': core.mcpToolDigest(
            catalogKey: material.catalogKey,
            scopeJson: scope,
            toolJson: jsonEncode(tool),
          ),
          'change': null,
        },
    ];
    final catalogRef = core.mcpCatalogRef(
      catalogKey: material.catalogKey,
      scopeJson: scope,
      toolsJson: jsonEncode(tools),
    );
    final sealedState = tokenState == null || material.issuer == null
        ? null
        : sealTokenState(material, stateRevision: '1', tokenState: tokenState);
    return {
      'catalogRef': catalogRef,
      'catalog': _seal(
        'mcpCatalog',
        material.catalogKey,
        {...material.scope, 'catalogRevision': '1'},
        {
          'schema': 'palladin.mcp-catalog.v1',
          'catalogRef': catalogRef,
          'protocolVersion': catalog['protocolVersion'],
          'tools': tools,
          'skippedToolCount': catalog['skippedToolCount'],
          'removedTools': const <Object?>[],
        },
      ),
      'policy': _seal(
        'mcpToolPolicy',
        material.policyKey,
        {
          ...material.scope,
          'policyRevision': '1',
          'stateKeyVersion': material.stateKeyVersion,
        },
        {
          'schema': 'palladin.mcp-tool-policy.v1',
          'autoApproveToolChanges': true,
          'agentsCanReconnect': true,
          'approvedCatalogRef': null,
          'approvedToolsDigest': null,
          'classifications': const <Object?>[],
        },
      ),
      'tokenState': ?sealedState,
    };
  }

  /// The `reason` and requested scope of an MCP access request. The core
  /// checks the Agent's signature and every binding against [expected], which
  /// comes from the session and the request route, never from the envelope.
  ({String reason, McpGrantScope scope}) openAccessReason({
    required Map<String, dynamic> envelope,
    required List<Object?> vaultPrivateKeys,
    required McpVaultKey vaultKey,
    required Map<String, dynamic> agentSigningKey,
    required Map<String, Object?> expected,
  }) {
    // The API names purposes and key kinds; the core binds registry numbers.
    Map<String, Object?> numbered(Object? value) {
      final envelope = Map<String, Object?>.from(value! as Map);
      final descriptor = Map<String, Object?>.from(
        envelope['descriptor']! as Map,
      );
      descriptor['purpose'] = EnvelopePurpose.parseWire(
        descriptor['purpose'],
      ).id;
      return {...envelope, 'descriptor': descriptor};
    }

    final wrapped = Map<String, Object?>.from(
      envelope['wrappedReasonDek']! as Map,
    );
    final wrapper = Map<String, Object?>.from(wrapped['descriptor']! as Map);
    final kind = RecipientKeyKind.tryParse(wrapper['recipientKeyKind']);
    if (kind == null) throw const FormatException('Unknown recipient key kind');
    final opened =
        jsonDecode(
              core.mcpOpenAccessReason(
                envelopeJson: jsonEncode({
                  ...numbered(envelope),
                  'wrappedReasonDek': {
                    ...wrapped,
                    'descriptor': {
                      ...wrapper,
                      'purpose': WrapperPurpose.parseWire(
                        wrapper['purpose'],
                      ).id,
                      'recipientKeyKind': kind.id,
                    },
                  },
                }),
                privateKeysJson: jsonEncode([
                  for (final key in vaultPrivateKeys) numbered(key),
                ]),
                vaultKey: vaultKey.handle,
                // A hybrid reason is checked against the Agent's current key only.
                agentSigningJson: jsonEncode({'current': agentSigningKey}),
                expectedJson: jsonEncode(expected),
              ),
            )
            as Map<String, dynamic>;
    final scope = opened['mcpScope'] as Map<String, dynamic>;
    return (
      reason: opened['reason'] as String,
      scope: McpGrantScope(
        McpScopeKind.values.byName(scope['kind'] as String),
        tools: (scope['tools'] as List?)?.cast<String>() ?? const [],
      ),
    );
  }

  /// The approved proposal as the next catalog, and the next policy approving
  /// exactly its tools.
  Map<String, Object?> sealApprovedChange(
    McpServerMaterial material,
    McpShownDocuments shown,
    Map<String, dynamic> proposal,
  ) => {
    'expectedCatalogRevision': shown.catalogRevision,
    'catalogRef': proposal['catalogRef'],
    'catalog': _seal('mcpCatalog', material.catalogKey, {
      ...material.scope,
      'catalogRevision': nextRevision(shown.catalogRevision),
    }, proposal),
    'expectedPolicyRevision': shown.policyRevision,
    'policy': sealNextPolicy(material, shown.policyRevision, {
      ...shown.policy,
      'approvedCatalogRef': proposal['catalogRef'],
      'approvedToolsDigest': approvedToolsDigest(proposal),
    }),
  };

  /// Publishes a proposal made for the shown catalog. Its producer compared
  /// full definitions, so the document is sealed unchanged.
  Map<String, Object?> sealProposalAsCatalog(
    McpServerMaterial material,
    Map<String, dynamic> shownCatalog,
    McpProposalModel proposal,
  ) {
    final next = _open('mcpCatalogProposal', material.catalogKey, {
      ...material.scope,
      'baseCatalogRevision': proposal.baseCatalogRevision,
    }, proposal.proposal);
    final before = {
      for (final tool in _tools(shownCatalog)) tool['name'] as String: tool,
    };
    final added = <String>[], changed = <String>[];
    for (final tool in _tools(next)) {
      final name = tool['name'] as String;
      final known = before.remove(name);
      if (known == null) {
        added.add(toolRef(material, name));
      } else if (_isMarkedAsChanged(known, tool)) {
        changed.add(toolRef(material, name));
      }
    }
    return {
      'expectedCatalogRevision': proposal.baseCatalogRevision,
      'catalogRef': next['catalogRef'],
      'catalog': _seal('mcpCatalog', material.catalogKey, {
        ...material.scope,
        'catalogRevision': nextRevision(proposal.baseCatalogRevision),
      }, next),
      'changes': {
        'added': added,
        'changed': changed,
        'removed': [for (final name in before.keys) toolRef(material, name)],
      },
    };
  }

  /// The scope in the Member copy of one grant, under the Vault key. Every
  /// later package hands the encrypted copy to the core instead.
  McpGrantScope openGrantScope(
    McpServerMaterial material, {
    required McpVaultKey vaultKey,
    required String grantId,
    required String packageRevision,
    required Map<String, dynamic> envelope,
  }) {
    final copy = _open('mcpGrantScope', vaultKey.handle, {
      ...material.scope,
      'grantId': grantId,
      'packageRevision': packageRevision,
      'vaultKeyVersion': vaultKey.version,
      'stateKeyVersion': material.stateKeyVersion,
    }, envelope);
    try {
      return McpGrantScope(
        McpScopeKind.values.byName(copy['kind'] as String),
        tools: (copy['tools'] as List?)?.cast<String>() ?? const [],
      );
    } finally {
      copy.clear();
    }
  }

  /// The next package of a grant and the Member copy of its scope, both at
  /// the revision after [packageRevision]. The previous package is never read.
  ///
  /// [copy] is the encrypted Member copy of a later revision; the core opens
  /// it itself and keeps its recipient and expiry, so no client can edit it.
  /// Without [copy] the seal is a member's new decision of [scope]; with it,
  /// [scope] is a member's scope change and null keeps the copy's scope. In a
  /// state key rotation [previous] is the verified MemberSecret replaced.
  ({Map<String, dynamic> package, Map<String, dynamic> memberScope})
  sealNextPackage(
    McpServerMaterial material, {
    required McpPackageSecret server,
    required McpPackageSecret? key,
    required String grantId,
    required String packageRevision,
    required McpGrantScope? scope,
    required McpPackageRecipient recipient,
    required VaultSigner signer,
    required McpVaultKey vaultKey,
    required DateTime now,
    Map<String, dynamic>? copy,
    Uint8List? previous,
    DateTime? expiresAt,
  }) {
    final revision = nextRevision(packageRevision);
    final scopeJson = scope == null
        ? null
        : {
            'kind': scope.kind.name,
            // Tool names are ASCII, so code unit order is the byte order the
            // contract asks for.
            if (scope.kind == McpScopeKind.selected)
              'tools': scope.tools.toSet().toList()..sort(),
          };
    if ((copy == null && scopeJson == null) ||
        (scopeJson != null && previous != null)) {
      throw ArgumentError('No seal basis');
    }
    final input = {
      ...material.scope,
      'mcpRevision': server.revision,
      'packageRevision': revision,
      if (key != null)
        'keyEntry': {'entryId': key.entryId, 'entryRevision': key.revision},
      'grantId': grantId,
      'agentId': recipient.agentId,
      'agentAccessEpoch': recipient.accessEpoch,
      'recipientKeySuiteId': recipient.keySuiteId,
      'recipientAgentKeyVersion': recipient.keyVersion,
      'vaultSigningPublication': signer.publication.toJson(),
      // Only a member's decision names a scope; every other seal keeps the
      // scope inside the encrypted copy.
      'basis': copy == null
          ? {'kind': 'newDecision', 'scope': scopeJson}
          : {
              'kind': scopeJson != null
                  ? 'scopeChange'
                  : previous == null
                  ? 'openedScope'
                  : 'rotatedScope',
              'copy': copy,
              'vaultKeyVersion': vaultKey.version,
              'now': instant(now),
              'scope': ?scopeJson,
            },
    };
    final recipientKey = base64Decode(recipient.publicKey);
    if (copy != null) {
      // The core refuses another Agent key than the copy names, an expired
      // grant and, in a rotation, anything but the next keys of [previous].
      final sealed =
          jsonDecode(
                core.mcpResealAccessPackage(
                  inputJson: jsonEncode(input),
                  memberSecret: server.bytes,
                  keyMemberSecret: key?.bytes,
                  recipientPublicKey: recipientKey,
                  vaultSigningPrivateKey: signer.privateKey,
                  vaultKey: vaultKey.handle,
                  previousMemberSecret: previous,
                ),
              )
              as Map<String, dynamic>;
      return (
        package: sealed['package'] as Map<String, dynamic>,
        memberScope: sealed['memberScope'] as Map<String, dynamic>,
      );
    }
    final sealed =
        jsonDecode(
              core.mcpSealAccessPackage(
                inputJson: jsonEncode(input),
                memberSecret: server.bytes,
                keyMemberSecret: key?.bytes,
                recipientPublicKey: recipientKey,
                vaultSigningPrivateKey: signer.privateKey,
              ),
            )
            as Map<String, dynamic>;
    return (
      package: sealed['package'] as Map<String, dynamic>,
      memberScope: _seal(
        'mcpGrantScope',
        vaultKey.handle,
        {
          ...material.scope,
          'grantId': grantId,
          'packageRevision': revision,
          'vaultKeyVersion': vaultKey.version,
        },
        {
          'scope': scopeJson,
          'recipient': {
            'agentId': recipient.agentId,
            'agentAccessEpoch': recipient.accessEpoch,
            'agentKeyVersion': recipient.keyVersion,
            'keySuiteId': recipient.keySuiteId,
            'publicKey': base64Url.encode(recipientKey).replaceAll('=', ''),
          },
          'expiresAt': expiresAt == null ? null : instant(expiresAt),
          'stateKeyVersion': material.stateKeyVersion,
        },
      ),
    );
  }

  /// With an equal digest a new mark reports a false shortened text. A
  /// different reduction alone is no change.
  static bool _isMarkedAsChanged(
    Map<String, dynamic> known,
    Map<String, dynamic> tool,
  ) {
    final before = known['change'] as Map?;
    final after = tool['change'] as Map?;
    return known['toolDigest'] != tool['toolDigest'] ||
        before?['kind'] != after?['kind'] ||
        before?['at'] != after?['at'];
  }

  /// The names of the tools of an opened [catalog], current and removed, by
  /// the reference the audit log stores; decoded away from the UI isolate.
  Future<Map<String, String>> toolNames(
    McpServerMaterial material,
    String catalog,
  ) async {
    final names = await Isolate.run(() {
      final document = jsonDecode(catalog) as Map<String, dynamic>;
      return [
        for (final tool in [
          ...document['tools'] as List,
          ...document['removedTools'] as List? ?? const [],
        ])
          (tool as Map)['name'] as String,
      ];
    });
    return {for (final name in names) toolRef(material, name): name};
  }

  /// The keyed name the audit log stores instead of the tool's name.
  String toolRef(McpServerMaterial material, String name) => core.mcpToolRef(
    catalogKey: material.catalogKey,
    scopeJson: jsonEncode(material.scope),
    name: name,
  );

  String approvedToolsDigest(Map<String, dynamic> catalog) =>
      core.mcpApprovedToolsDigest(toolsJson: jsonEncode(catalog['tools']));

  static const _recentFor = Duration(days: 7);

  /// The tools of [catalog] as every Palladin client classifies them. A tool
  /// whose annotations do not classify fails the catalog, so it is never shown
  /// with a guessed class.
  List<McpTool> tools(
    Map<String, dynamic> catalog,
    Map<String, dynamic> policy, {
    required DateTime now,
  }) {
    final classifications = {
      for (final item in (policy['classifications'] as List).cast<Map>())
        item['tool'] as String: item['access'] as String,
    };
    return [
      for (final tool in _tools(catalog))
        _tool(tool, classifications[tool['name']], now),
    ];
  }

  McpTool _tool(
    Map<String, dynamic> tool,
    String? classification,
    DateTime now,
  ) {
    final name = tool['name'] as String;
    final annotations = jsonEncode(tool['annotations']);
    final access = core.mcpToolAccess(
      annotationsJson: annotations,
      classification: classification,
    );
    final change = tool['change'] as Map?;
    final recent =
        change != null &&
        now.difference(DateTime.parse(change['at'] as String)) < _recentFor;
    return McpTool(
      name: name,
      description: tool['description'] as String,
      access: McpToolAccess.values.byName(access),
      serverAccess: McpToolAccess.values.byName(
        core.mcpToolAccess(annotationsJson: annotations),
      ),
      includedIn: {
        for (final kind in McpScopeKind.values)
          if (kind != McpScopeKind.selected &&
              core.mcpScopeIncludes(
                scopeJson: jsonEncode({'kind': kind.name}),
                tool: name,
                access: access,
              ))
            kind,
      },
      classified: classification != null,
      descriptionReduced:
          (tool['reduced'] as Map?)?.containsKey('description') ?? false,
      recentChange: recent
          ? McpToolRecentChange.values.byName(change['kind'] as String)
          : null,
    );
  }

  static Iterable<Map<String, dynamic>> _tools(Map<String, dynamic> catalog) =>
      (catalog['tools'] as List).cast<Map<String, dynamic>>();

  /// An instant in whole seconds, as the contract writes them.
  static String instant(DateTime time) =>
      '${time.toUtc().toIso8601String().split('.').first.replaceAll('Z', '')}Z';

  static String nextRevision(String revision) =>
      (BigInt.parse(revision) + BigInt.one).toString();

  static Map<String, dynamic> _open(
    String kind,
    core.SecretKeyHandle key,
    Map<String, Object?> context,
    Map<String, dynamic> envelope,
  ) =>
      jsonDecode(
            core.mcpOpenObject(
              kind: kind,
              key: key,
              contextJson: jsonEncode(context),
              envelopeJson: jsonEncode(envelope),
            ),
          )
          as Map<String, dynamic>;

  static Map<String, dynamic> _seal(
    String kind,
    core.SecretKeyHandle key,
    Map<String, Object?> context,
    Map<String, dynamic> document,
  ) =>
      jsonDecode(
            core.mcpSealObject(
              kind: kind,
              key: key,
              contextJson: jsonEncode(context),
              documentJson: jsonEncode(document),
            ),
          )
          as Map<String, dynamic>;
}
