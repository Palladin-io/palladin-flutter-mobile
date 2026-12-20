/// `GET /api/vaults/{vaultId}/mcp-servers/{entryId}`. The backend cannot read
/// the name, host, tools or classifications in the envelopes.
class McpServerModel {
  const McpServerModel({
    required this.connectionState,
    required this.lastRefreshedAt,
    required this.autoApproveToolChanges,
    required this.agentsCanReconnect,
    required this.policyRevision,
    required this.policy,
    required this.catalogRevision,
    required this.catalog,
    required this.proposal,
    required this.stateRevision,
    required this.tokenState,
    this.stateKeyRotationRequired = false,
  });

  factory McpServerModel.fromJson(Map<String, dynamic> json) {
    final proposal = json['proposal'] as Map<String, dynamic>?;
    return McpServerModel(
      connectionState: json['connectionState'] as String,
      lastRefreshedAt: json['lastRefreshedAt'] as String?,
      autoApproveToolChanges: json['autoApproveToolChanges'] as bool,
      agentsCanReconnect: json['agentsCanReconnect'] as bool,
      policyRevision: json['policyRevision'] as String,
      policy: json['policy'] as Map<String, dynamic>,
      catalogRevision: json['catalogRevision'] as String,
      catalog: json['catalog'] as Map<String, dynamic>,
      proposal: proposal == null ? null : McpProposalModel.fromJson(proposal),
      stateRevision: json['stateRevision'] as String?,
      tokenState: json['tokenState'] as Map<String, dynamic>?,
      stateKeyRotationRequired:
          json['stateKeyRotationRequired'] as bool? ?? false,
    );
  }

  final String connectionState;
  final String? lastRefreshedAt;
  final bool autoApproveToolChanges;
  final bool agentsCanReconnect;
  final String policyRevision;
  final Map<String, dynamic> policy;
  final String catalogRevision;
  final Map<String, dynamic> catalog;
  final McpProposalModel? proposal;
  final String? stateRevision;
  final Map<String, dynamic>? tokenState;

  /// An access ended and the state key must be rotated before new access.
  final bool stateKeyRotationRequired;
}

/// A tool change an Agent detected and a member has not decided about.
class McpProposalModel {
  const McpProposalModel({
    required this.changeId,
    required this.baseCatalogRevision,
    required this.proposal,
  });

  factory McpProposalModel.fromJson(Map<String, dynamic> json) =>
      McpProposalModel(
        changeId: json['changeId'] as String,
        baseCatalogRevision: json['baseCatalogRevision'] as String,
        proposal: json['proposal'] as Map<String, dynamic>,
      );

  final String changeId;
  final String baseCatalogRevision;
  final Map<String, dynamic> proposal;
}

/// One active grant in `GET …/entries/{entryId}/mcp-dependents`.
class McpDependentGrantModel {
  const McpDependentGrantModel({
    required this.grantId,
    required this.mcpEntryId,
    required this.packageRevision,
    required this.needsRefresh,
    required this.memberScope,
    required this.recipient,
  });

  factory McpDependentGrantModel.fromJson(Map<String, dynamic> json) =>
      McpDependentGrantModel(
        grantId: json['grantId'] as String,
        mcpEntryId: json['mcpEntryId'] as String,
        packageRevision: json['packageRevision'] as String,
        needsRefresh: json['needsRefresh'] as bool,
        memberScope: json['memberScope'] as Map<String, dynamic>,
        recipient: McpPackageRecipient(
          agentId: json['agentId'] as String,
          accessEpoch: json['agentAccessEpoch'] as int,
          publicKey: json['recipientPublicKey'] as String,
          keySuiteId: json['recipientKeySuiteId'] as String,
          keyVersion: json['recipientKeyVersion'] as int,
        ),
      );

  final String grantId;
  final String mcpEntryId;
  final String packageRevision;

  /// The Agent cannot use this package any more.
  final bool needsRefresh;
  final Map<String, dynamic> memberScope;
  final McpPackageRecipient recipient;
}

/// The Agent's current encryption key with the access epoch of its grant.
class McpPackageRecipient {
  const McpPackageRecipient({
    required this.agentId,
    required this.accessEpoch,
    required this.publicKey,
    required this.keySuiteId,
    required this.keyVersion,
  });

  final String agentId;
  final int accessEpoch;

  /// Standard base64.
  final String publicKey;
  final String keySuiteId;
  final int keyVersion;
}
