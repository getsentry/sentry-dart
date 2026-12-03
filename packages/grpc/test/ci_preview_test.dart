@TestOn('vm')
library;

import 'dart:io';

import 'package:test/test.dart';

void main() {
  test('CI preview rejects a stable test failure', () {
    final sdk = Platform.version.split(' ').first;
    if (!sdk.contains('-')) {
      fail('Intentional stable failure for the CI preview fixture');
    }
  });
}
