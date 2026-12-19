import '../../../vault/data/services/member_sync_service.dart';
import '../../../vault/domain/entities/entry_entity.dart';
import '../../domain/exceptions/approval_exceptions.dart';

/// Refuses an Entry type no Agent can be granted, before any key is opened.
void requireGrantableEntryType(
  MemberIndexReader? index, {
  required String vaultId,
  required String entryId,
}) {
  final kind = switch (index?.entryType(vaultId, entryId)) {
    // An MCP server is granted only through its own access flow.
    EntryType.unsupported ||
    EntryType.mcp => ApprovalErrorKind.unsupportedEntryType,
    EntryType.passkey => ApprovalErrorKind.passkeyEntry,
    _ => null,
  };
  if (kind != null) throw ApprovalException(kind);
}
