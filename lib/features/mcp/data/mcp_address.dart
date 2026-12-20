/// [url] with every query value replaced, because a value may be a secret. The
/// path and the parameter names stay readable.
String maskedMcpAddress(String url) {
  final start = url.indexOf('?');
  if (start < 0) return url;
  final query = url.substring(start + 1).split('&').map((part) {
    final name = part.indexOf('=');
    if (name >= 0) return '${part.substring(0, name)}=…';
    return part.isEmpty ? part : '…';
  });
  return '${url.substring(0, start)}?${query.join('&')}';
}
