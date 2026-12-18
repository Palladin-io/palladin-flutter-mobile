import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/features/mcp/data/mcp_address.dart';

void main() {
  for (final (url, shown) in [
    ('https://a.example/mcp', 'https://a.example/mcp'),
    ('https://a.example/mcp?', 'https://a.example/mcp?'),
    ('https://a.example/?key=s3cret&x=1=2', 'https://a.example/?key=…&x=…'),
    ('https://a.example/?s3cret', 'https://a.example/?…'),
    ('https://a.example/?a=b?s3cret&', 'https://a.example/?a=…&'),
  ]) {
    test('masks query values of $url', () {
      expect(maskedMcpAddress(url), shown);
    });
  }
}
