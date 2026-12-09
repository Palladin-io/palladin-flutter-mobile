import 'package:palladin_crypto/palladin_crypto.dart' as core;

/// The WHATWG host of a credential URL or bare host (`https://` assumed):
/// lower case, IDNA and canonical IP, as every Palladin client compares it.
/// Only matching uses it; the stored URL keeps its exact text.
String? credentialHost(String urlOrHost) =>
    core.credentialHost(urlOrHost: urlOrHost);

/// [credentialHost] for AutoFill, federated sign-in, `urlDomain`, the
/// generator's domain key and Grant projections. These security boundaries
/// never match more than before: non-ASCII or control-character input (IDN,
/// look-alike and full-width text, embedded tabs) and every IPv4 spelling
/// other than plain dotted decimal yield no host.
String? boundaryCredentialHost(String urlOrHost) {
  final text = urlOrHost.trim();
  if (text.codeUnits.any((unit) => unit < 0x20 || unit >= 0x7f)) return null;
  final host = credentialHost(text);
  if (host == null || !_ipv4.hasMatch(host)) return host;
  final authority = Uri.tryParse(
    text.contains('://') ? text : 'https://$text',
  )?.host;
  return authority == host ? host : null;
}

final _ipv4 = RegExp(r'^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$');
