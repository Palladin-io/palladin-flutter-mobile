import 'dart:convert';

import 'package:palladin_crypto/palladin_crypto.dart' as core;

import '../../domain/entities/mcp_server.dart';
import '../models/mcp_server_model.dart';
import 'mcp_server_material.dart';

/// The opened documents a member sees, with the revisions they came from.
final class McpShownDocuments implements McpShownRevision {
  const McpShownDocuments({
    required this.policyRevision,
    required this.policy,
    required this.catalogRevision,
    required this.catalog,
    required this.proposal,
  });

  final String policyRevision;
  final Map<String, dynamic> policy;
  final String catalogRevision;

  /// Null when the catalog does not verify; its tools are never shown then.
  final Map<String, dynamic>? catalog;
  final McpProposalModel? proposal;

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

/// Seals and opens MCP documents through the shared core. Expected revisions
/// and key versions come from the response fields beside an envelope and from
/// the opened MemberSecret, never from the envelope.
class McpCryptoService {
  const McpCryptoService();

  McpShownDocuments openDocuments(
    McpServerMaterial material,
    McpServerModel server,
  ) {
    final policy = _open('mcpToolPolicy', material.policyKey, {
      ...material.scope,
      'policyRevision': server.policyRevision,
      'stateKeyVersion': material.stateKeyVersion,
    }, server.policy);
    return McpShownDocuments(
      policyRevision: server.policyRevision,
      policy: policy,
      catalogRevision: server.catalogRevision,
      catalog: _openCatalog(material, server, policy),
      proposal: server.proposal,
    );
  }

  Map<String, dynamic>? _openCatalog(
    McpServerMaterial material,
    McpServerModel server,
    Map<String, dynamic> policy,
  ) {
    final context = {
      ...material.scope,
      'catalogRevision': server.catalogRevision,
    };
    try {
      // The server's column alone cannot switch the approval check off.
      if (server.autoApproveToolChanges &&
          policy['autoApproveToolChanges'] == true) {
        return _open(
          'mcpCatalog',
          material.catalogKey,
          context,
          server.catalog,
        );
      }
      return jsonDecode(
            core.mcpOpenApprovedCatalog(
              key: material.catalogKey,
              contextJson: jsonEncode({
                ...context,
                'approvedCatalogRef': policy['approvedCatalogRef'],
                'approvedToolsDigest': policy['approvedToolsDigest'],
              }),
              envelopeJson: jsonEncode(server.catalog),
            ),
          )
          as Map<String, dynamic>;
    } on core.PalladinCryptoException {
      return null;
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
