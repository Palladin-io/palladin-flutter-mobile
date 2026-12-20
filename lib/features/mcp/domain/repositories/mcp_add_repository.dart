import '../../../vault/domain/entities/entry_entity.dart';
import '../entities/mcp_add.dart';

/// Adding an MCP server, one add at a time and in memory only: the address,
/// header values and key never leave this repository until the save, and
/// [clear] drops them at a lock or when the screen closes.
abstract interface class McpAddRepository {
  /// Reads a typed address or a pasted configuration; nothing is sent.
  McpAddSource read(String input);

  /// Asks the server, without any credential, how it signs in.
  Future<McpAddDetection> detect();

  /// Lists the tools with an API key: a [value] typed or pasted for a new
  /// Key Entry, or an existing [keyEntry]. A refused key saves nothing.
  Future<McpAddTools> connectWithKey({
    required String headerName,
    String? value,
    EntryEntity? keyEntry,
  });

  /// Signs in in the system browser and lists the tools with the new token.
  /// A sign-in the member closes or refuses saves nothing.
  Future<McpAddTools> signIn();

  /// Creates the server, a Key Entry named [keyLabel] for a new key, and the
  /// first catalog and policy, in one request. Returns the Entry id.
  Future<String> save({
    required String vaultId,
    required String name,
    required String keyLabel,
    String? iconReference,
  });

  void clear();
}
