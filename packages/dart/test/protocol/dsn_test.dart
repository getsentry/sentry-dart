import 'package:sentry/src/protocol/dsn.dart';
import 'package:test/test.dart';

void main() {
  group(Dsn, () {
    test('parses DSN with trailing slash', () {
      final dsn = Dsn.parse('https://key@host/123/');

      expect(dsn.projectId, '123');
      expect(dsn.postUri.toString(), 'https://host/api/123/envelope/');
    });

    test('parses DSN with path prefix and trailing slash', () {
      final dsn = Dsn.parse('https://key@host/prefix/123/');

      expect(dsn.projectId, '123');
      expect(dsn.postUri.toString(), 'https://host/prefix/api/123/envelope/');
    });

    test('parses DSN with IPv6 host', () {
      final dsn = Dsn.parse('https://key@[::1]:9000/123');

      expect(dsn.projectId, '123');
      expect(dsn.postUri.toString(), 'https://[::1]:9000/api/123/envelope/');
    });
  });
}
