@TestOn('vm')
@Timeout(Duration(minutes: 3))
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../jni_member.dart';
import '../reached_jni_members.dart';

void main() {
  group('findReachedJniMembers', () {
    group('with fixture bindings', () {
      late ReachedJni reached;

      setUpAll(() async {
        reached = await findReachedJniMembers(
          sourceDir: Fixture.reachedDir,
          bindingFile: Fixture.bindingFile,
          sdkPath: Fixture.sdkPath,
        );
      });

      test('collects a called constructor', () {
        expect(
          reached.members,
          contains(Fixture.method('io/sentry/Options', '<init>', '()V')),
        );
      });

      test('collects members reached through a getter chain', () {
        expect(
          reached.members,
          containsAll([
            Fixture.method(
              'io/sentry/Options',
              'getLogs',
              r'()Lio/sentry/Options$Logs;',
            ),
            Fixture.method(r'io/sentry/Options$Logs', 'setEnabled', '(Z)V'),
          ]),
        );
      });

      test('collects a getter read through an object pattern', () {
        expect(
          reached.members,
          contains(
            Fixture.method(
              'io/sentry/Options',
              'getDsn',
              '()Ljava/lang/String;',
            ),
          ),
        );
      });

      test('collects a static field', () {
        expect(
          reached.members,
          contains(
            const JniMember(
              className: 'io/sentry/Options',
              name: 'LEVEL',
              descriptor: 'Lio/sentry/Level;',
              isField: true,
              isStatic: true,
            ),
          ),
        );
      });

      test('collects the methods of an implemented interface', () {
        expect(
          reached.members,
          contains(
            Fixture.method(
              'io/sentry/Callback',
              'execute',
              '(Lio/sentry/Options;)V',
            ),
          ),
        );
      });

      test('collects the classes it reaches', () {
        expect(
          reached.classes,
          containsAll([
            'io/sentry/Options',
            r'io/sentry/Options$Logs',
            'io/sentry/Callback',
          ]),
        );
      });

      test('ignores members the code does not reach', () {
        final names = reached.members.map((m) => '${m.className}.${m.name}');
        expect(
          names,
          isNot(
            anyOf(
              contains('io/sentry/Options.unused'),
              contains('io/sentry/Options.getUnused'),
              contains('io/sentry/Unreached.call'),
            ),
          ),
        );
        expect(reached.classes, isNot(contains('io/sentry/Unreached')));
      });
    });

    test(
      'with a dynamic call on a binding throws $UntraceableJniUsage',
      () async {
        await expectLater(
          findReachedJniMembers(
            sourceDir: Fixture.dynamicDir,
            bindingFile: Fixture.bindingFile,
            sdkPath: Fixture.sdkPath,
          ),
          throwsA(
            isA<UntraceableJniUsage>().having(
              (e) => e.message,
              'message',
              contains('options.logs'),
            ),
          ),
        );
      },
    );

    group('with the SDK bindings', () {
      late ReachedJni reached;

      setUpAll(() async {
        reached = await findReachedJniMembers(
          sourceDir: 'lib',
          bindingFile: 'lib/src/native/java/binding.dart',
          sdkPath: Fixture.sdkPath,
        );
      });

      // Members that are easy to miss: reached through objects whose class
      // the code never names, enum constants, and interfaces Dart implements.
      test('collects the members the Android init path calls', () {
        expect(
          reached.members,
          containsAll([
            Fixture.method(
              'io/sentry/Hint',
              'getReplayRecording',
              '()Lio/sentry/ReplayRecording;',
            ),
            Fixture.method(
              'io/sentry/ReplayRecording',
              'getPayload',
              '()Ljava/util/List;',
            ),
            Fixture.method(
              r'io/sentry/SentryOptions$Logs',
              'setEnabled',
              '(Z)V',
            ),
            Fixture.method(
              r'io/sentry/SentryOptions$Metrics',
              'setEnabled',
              '(Z)V',
            ),
            Fixture.method(
              'io/sentry/SentryReplayOptions',
              'setQuality',
              r'(Lio/sentry/SentryReplayOptions$SentryReplayQuality;)V',
            ),
            Fixture.method(
              'io/sentry/SentryLevel',
              'valueOf',
              '(Ljava/lang/String;)Lio/sentry/SentryLevel;',
              isStatic: true,
            ),
            Fixture.method(
              'io/sentry/flutter/SentryFlutterPlugin',
              'setUserFromJsonBytes',
              '([B)V',
              isStatic: true,
            ),
            const JniMember(
              className: r'io/sentry/SentryReplayOptions$SentryReplayQuality',
              name: 'LOW',
              descriptor:
                  r'Lio/sentry/SentryReplayOptions$SentryReplayQuality;',
              isField: true,
              isStatic: true,
            ),
          ]),
        );
      });

      test('collects the methods of the interfaces Dart implements', () {
        expect(
          reached.members,
          containsAll([
            Fixture.method(
              r'io/sentry/Sentry$OptionsConfiguration',
              'configure',
              '(Lio/sentry/SentryOptions;)V',
            ),
            Fixture.method(
              r'io/sentry/SentryOptions$BeforeSendReplayCallback',
              'execute',
              '(Lio/sentry/SentryReplayEvent;Lio/sentry/Hint;)'
                  'Lio/sentry/SentryReplayEvent;',
            ),
            Fixture.method(
              'io/sentry/flutter/ReplayRecorderCallbacks',
              'replayStarted',
              '(Ljava/lang/String;Z)V',
            ),
            Fixture.method(
              'io/sentry/flutter/ReplayFlushListener',
              'onFlushed',
              '()V',
            ),
          ]),
        );
      });
    });
  });
}

class Fixture {
  static const _dir = 'tool/r8_check/test/fixtures';
  static const reachedDir = '$_dir/reached';
  static const dynamicDir = '$_dir/dynamic';
  static const bindingFile = '$reachedDir/binding.dart';

  /// The Dart SDK bundled with the Flutter SDK running the tests, which
  /// `flutter test` exposes as FLUTTER_ROOT; null lets the analyzer guess.
  static String? get sdkPath {
    final flutterRoot = Platform.environment['FLUTTER_ROOT'];
    return flutterRoot == null
        ? null
        : p.join(flutterRoot, 'bin', 'cache', 'dart-sdk');
  }

  static JniMember method(
    String className,
    String name,
    String descriptor, {
    bool isStatic = false,
  }) => JniMember(
    className: className,
    name: name,
    descriptor: descriptor,
    isField: false,
    isStatic: isStatic,
  );
}
