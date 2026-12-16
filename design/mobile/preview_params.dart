/// Preview switches: browser query parameters on the web build, or the same
/// `key=value&…` string passed as `--dart-define=PREVIEW_QUERY=…` on a
/// simulator, where the app has no URL.
final Map<String, String> previewParams = {
  ...Uri.splitQueryString(const String.fromEnvironment('PREVIEW_QUERY')),
  ...Uri.base.queryParameters,
};

/// Same-origin fixture host on the web; native builds have no origin and
/// every request is rejected offline anyway.
final String previewOrigin =
    Uri.base.isScheme('http') || Uri.base.isScheme('https')
    ? Uri.base.origin
    : 'http://127.0.0.1';
