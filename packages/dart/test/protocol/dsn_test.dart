import 'package:sentry/src/protocol/dsn.dart';
import 'package:test/test.dart';

void main() {
  group('$Dsn', () {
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

    for (final suffix in ['', '/', '//']) {
      test('preserves the path prefix in /team//sentry/123$suffix', () {
        final dsn = Dsn.parse('https://key@host/team//sentry/123$suffix');

        expect(dsn.projectId, '123');
        expect(
          dsn.postUri.toString(),
          'https://host/team//sentry/api/123/envelope/',
        );
      });
    }

    test('preserves leading slashes and encoded path separators', () {
      final dsn = Dsn.parse('https://key@host//team%2Fname/123/');

      expect(
        dsn.postUri.toString(),
        'https://host//team%2Fname/api/123/envelope/',
      );
    });

    test('uses the explicit project ID when the URI has no path', () {
      final dsn = Dsn(
        publicKey: 'key',
        projectId: '123',
        uri: Uri.parse('https://host'),
      );

      expect(dsn.postUri.toString(), 'https://host/api/123/envelope/');
    });

    test('keeps a proxy prefix when the project ID is supplied separately', () {
      final dsn = Dsn(
        publicKey: 'key',
        projectId: '123',
        uri: Uri.parse('https://host/proxy/'),
      );

      expect(dsn.postUri.toString(), 'https://host/proxy/api/123/envelope/');
    });

    test('rejects a path containing only slashes', () {
      expect(() => Dsn.parse('https://key@host///'), throwsArgumentError);
    });

    test('parses DSN with IPv6 host', () {
      final dsn = Dsn.parse('https://key@[::1]:9000/123');

      expect(dsn.projectId, '123');
      expect(dsn.postUri.toString(), 'https://[::1]:9000/api/123/envelope/');
    });
  });
}
