import 'package:palladin_crypto/palladin_crypto.dart' as core;

/// The WHATWG host of a credential URL or bare host (`https://` assumed):
/// lower case, IDNA and canonical IP, as every Palladin client compares it.
/// Only matching uses it; the stored URL keeps its exact text.
String? credentialHost(String urlOrHost) =>
    core.credentialHost(urlOrHost: urlOrHost);
