@TestOn('vm')
library;

import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:test/test.dart';

void main() {
  group('Native AOT capture', () {
    test('preserves stack frames', () async {
      final directory = await Directory.systemTemp.createTemp('sentry-stack-');
      addTearDown(() => directory.delete(recursive: true));
      final suffix = Platform.isWindows ? '.exe' : '';
      final dart = File(
        Platform.resolvedExecutable,
      ).parent.uri.resolve('dart$suffix');
      final binary = directory.uri.resolve('capture$suffix').toFilePath();
      final library = await Isolate.resolvePackageUri(
        Uri.parse('package:sentry/sentry.dart'),
      );
      final fixture = library!.resolve(
        '../test_resources/capture_native_stack.dart',
      );
      final build = await Process.run(dart.toFilePath(), [
        'compile',
        'exe',
        fixture.toFilePath(),
        '-o',
        binary,
      ]);
      expect(build.exitCode, 0, reason: '${build.stdout}\n${build.stderr}');

      // A timer inside the capture isolate cannot interrupt a synchronous stall.
      final child = await Process.start(
        binary,
        [],
        mode: ProcessStartMode.inheritStdio,
      );
      final exit = await child.exitCode.timeout(
        const Duration(seconds: 10),
        onTimeout: () async {
          child.kill(ProcessSignal.sigkill);
          await child.exitCode;
          throw TimeoutException('Native capture did not finish in 10 seconds');
        },
      );
      expect(exit, 0);
    }, timeout: const Timeout(Duration(minutes: 2)));
  });
}
