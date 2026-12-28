import 'dart:io';

import 'package:test/test.dart';

void main() {
  group('Flutter symbol collector', () {
    test('uses the GitHub token from the process environment', () async {
      final result = await Process.run(
        Platform.resolvedExecutable,
        ['test/fixtures/check_github_auth.dart'],
        environment: {'GITHUB_TOKEN': 'dummy-token'},
      );

      expect(result.exitCode, 0, reason: result.stderr.toString());
    });
  });
}
