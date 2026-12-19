/// Delivery channel through which an agent may use a credential. The UI names
/// each channel by where the secret goes; the protocol ids stay unchanged
/// because the flags mask is bound into the authenticated grant AAD.
///
/// Declaration order is the canonical protocol (flag bit) order that
/// serialization depends on; [kGrantMethodsDisplayOrder] is the UI order.
/// Bit 8 is the MCP `Call` method of FULL grants, not a delivery channel; it
/// is skipped like any other unknown token.
///
/// The backend `Grant.Methods` is a `[Flags]` enum serialized as a combined
/// comma-separated string ("get, exec"). [parseGrantMethods] /
/// [serializeGrantMethods] convert between that wire form and this list form.
enum GrantMethod {
  get(1, 'Get'),
  exec(2, 'Exec'),
  inject(4, 'Inject'),
  hermes(16, 'Hermes'),
  playwright(32, 'Playwright');

  const GrantMethod(this.bit, this.wireName);

  /// Flag value in the authenticated grant mask.
  final int bit;

  /// PascalCase name the backend's flags converter accepts.
  final String wireName;
}

/// UI order, from the channel that keeps the secret away from the agent to
/// the one that hands it over directly.
const List<GrantMethod> kGrantMethodsDisplayOrder = [
  GrantMethod.inject,
  GrantMethod.exec,
  GrantMethod.hermes,
  GrantMethod.playwright,
  GrantMethod.get,
];

/// Default for a proactive grant: channels that keep the secret away from the agent.
const List<GrantMethod> kDefaultGrantMethods = [
  GrantMethod.exec,
  GrantMethod.inject,
];

/// Combined flag mask of [methods].
int grantMethodsMask(Iterable<GrantMethod> methods) =>
    methods.fold(0, (mask, method) => mask | method.bit);

/// Hermes and Playwright, registered only by GrantPayload v5.
final int kGrantPayloadV5MethodsMask =
    GrantMethod.hermes.bit | GrantMethod.playwright.bit;

/// Parse the backend's combined-flags string ("get, exec") into a canonically
/// ordered, de-duplicated list. Tolerates casing/spacing; skips unknown tokens.
/// Returns `[]` for null/empty so callers can fall back to a default.
List<GrantMethod> parseGrantMethods(String? raw) {
  if (raw == null || raw.trim().isEmpty) return const [];
  final tokens = raw
      .split(',')
      .map((s) => s.trim().toLowerCase())
      .where((s) => s.isNotEmpty)
      .toSet();
  return GrantMethod.values.where((m) => tokens.contains(m.name)).toList();
}

/// Serialize to the backend wire form: PascalCase joined by ", " in canonical
/// order (e.g. "Get, Exec").
String serializeGrantMethods(List<GrantMethod> methods) {
  return GrantMethod.values
      .where(methods.contains)
      .map((m) => m.wireName)
      .join(', ');
}
