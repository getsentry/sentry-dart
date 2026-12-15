// Copyright 2017 The Chromium Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import 'package:sentry/src/stack_trace/origin.dart';
import 'package:sentry/src/platform/mock_platform.dart';
import 'package:sentry/src/stack_trace/sentry_stack_trace_factory.dart';
import 'package:stack_trace/stack_trace.dart';
import 'package:test/test.dart';

import '../../test_resources/capture_native_stack.dart'
    show unknownStackFromIssue4188;
import '../test_utils.dart';

void main() {
  group('encodeStackTraceFrame', () {
    test('marks dart: frames as not app frames', () {
      final frame = Frame(Uri.parse('dart:core'), 1, 2, 'buzz');

      expect(Fixture().getSut().encodeStackTraceFrame(frame)!.toJson(), {
        'abs_path': '${eventOrigin}dart:core',
        'function': 'buzz',
        'lineno': 1,
        'colno': 2,
        'in_app': false,
        'filename': 'core',
        'platform': 'dart',
      });
    });

    test('cleans absolute paths', () {
      final frame = Frame(Uri.parse('file://foo/bar/baz.dart'), 1, 2, 'buzz');
      expect(
        Fixture().getSut().encodeStackTraceFrame(frame)!.toJson()['abs_path'],
        '${eventOrigin}baz.dart',
      );
    });

    test('send exception package', () {
      final frame = Frame(Uri.parse('package:toolkit/baz.dart'), 1, 2, 'buzz');
      final encodedFrame = Fixture()
          .getSut(inAppExcludes: ['toolkit'])
          .encodeStackTraceFrame(frame)!;
      expect(encodedFrame.package, 'toolkit');
    });

    test('apply inAppExcludes', () {
      final frame = Frame(Uri.parse('package:toolkit/baz.dart'), 1, 2, 'buzz');
      final serializedFrame = Fixture()
          .getSut(inAppExcludes: ['toolkit'])
          .encodeStackTraceFrame(frame)!;

      expect(serializedFrame.inApp, false);
    });

    test('apply inAppIncludes', () {
      final frame = Frame(Uri.parse('package:toolkit/baz.dart'), 1, 2, 'buzz');
      final serializedFrame = Fixture()
          .getSut(inAppIncludes: ['toolkit'])
          .encodeStackTraceFrame(frame)!;

      expect(serializedFrame.inApp, true);
    });

    test('flutter package is not inApp', () {
      final frame = Frame(
        Uri.parse('package:flutter/material.dart'),
        1,
        2,
        'buzz',
      );
      final serializedFrame = Fixture().getSut().encodeStackTraceFrame(frame)!;

      expect(serializedFrame.inApp, false);
    });

    test('apply inAppIncludes with precedence', () {
      final frame = Frame(Uri.parse('package:toolkit/baz.dart'), 1, 2, 'buzz');
      final serializedFrame = Fixture()
          .getSut(inAppExcludes: ['toolkit'], inAppIncludes: ['toolkit'])
          .encodeStackTraceFrame(frame)!;

      expect(serializedFrame.inApp, true);
    });

    test('uses default value from options, default = true', () {
      // The following frame meets the following conditions:
      // - frame.uri.scheme is empty
      // - frame.package is null
      // These conditions triggers the default value being used
      final frame = Frame.parseVM('#0 Foo (async/future.dart:0:0)');

      // default is true
      final serializedFrame = Fixture()
          .getSut(considerInAppFramesByDefault: true)
          .encodeStackTraceFrame(frame)!;

      expect(serializedFrame.inApp, true);
    });

    test('uses default value from options, default = false', () {
      // The following frame meets the following conditions:
      // - frame.uri.scheme is empty
      // - frame.package is null
      // These conditions triggers the default value being used
      final frame = Frame.parseVM('#0 Foo (async/future.dart:0:0)');

      // default is true
      final serializedFrame = Fixture()
          .getSut(considerInAppFramesByDefault: false)
          .encodeStackTraceFrame(frame)!;

      expect(serializedFrame.inApp, false);
    });

    test('adds module for package frames', () {
      final frame = Frame(
        Uri.parse(
          'package:app_name/features/login/ui/view_model/login_view_model.dart',
        ),
        1,
        2,
        'buzz',
      );

      final sentryStackFrame = Fixture()
          .getSut(includeModuleInStackTrace: true)
          .encodeStackTraceFrame(frame)!;

      expect(sentryStackFrame.module, 'app_name/features/login/ui/view_model');
    });

    test(
      'does not add module for package frames when includeModuleInStackTrace is false',
      () {
        final frame = Frame(
          Uri.parse(
            'package:app_name/features/login/ui/view_model/login_view_model.dart',
          ),
          1,
          2,
          'buzz',
        );

        final sentryStackFrame = Fixture()
            .getSut(includeModuleInStackTrace: false)
            .encodeStackTraceFrame(frame)!;

        expect(sentryStackFrame.module, null);
      },
    );
  });

  group('encodeStackTrace', () {
    late Fixture fixture;

    setUp(() {
      fixture = Fixture();
    });

    test('encodes a simple stack trace', () {
      final frames = fixture
          .getSut(considerInAppFramesByDefault: true)
          .parse('''
#0      baz (file:///pathto/test.dart:50:3)
#1      bar (file:///pathto/test.dart:46:9)
      ''')
          .frames
          .map((frame) => frame.toJson());

      expect(frames, [
        {
          'abs_path': '${eventOrigin}test.dart',
          'function': 'bar',
          'lineno': 46,
          'colno': 9,
          'in_app': true,
          'filename': 'test.dart',
          'platform': 'dart',
        },
        {
          'abs_path': '${eventOrigin}test.dart',
          'function': 'baz',
          'lineno': 50,
          'colno': 3,
          'in_app': true,
          'filename': 'test.dart',
          'platform': 'dart',
        },
      ]);
    });

    test('obsoleted getStackFrames works as expected', () {
      final sut = fixture.getSut(considerInAppFramesByDefault: true);
      final trace = '''
#0      baz (file:///pathto/test.dart:50:3)
#1      bar (file:///pathto/test.dart:46:9)
      ''';
      final frames1 = sut.parse(trace).frames.map((frame) => frame.toJson());
      // ignore: deprecated_member_use_from_same_package
      final frames2 = sut.getStackFrames(trace).map((frame) => frame.toJson());

      expect(frames1, equals(frames2));
    });

    test('encodes an asynchronous stack trace', () {
      final frames = fixture
          .getSut(considerInAppFramesByDefault: true)
          .parse('''
#0      baz (file:///pathto/test.dart:50:3)
<asynchronous suspension>
#1      bar (file:///pathto/test.dart:46:9)
      ''')
          .frames
          .map((frame) => frame.toJson());

      expect(frames, [
        {
          'abs_path': '${eventOrigin}test.dart',
          'function': 'bar',
          'lineno': 46,
          'colno': 9,
          'in_app': true,
          'filename': 'test.dart',
          'platform': 'dart',
        },
        {'abs_path': '<asynchronous suspension>'},
        {
          'abs_path': '${eventOrigin}test.dart',
          'function': 'baz',
          'lineno': 50,
          'colno': 3,
          'in_app': true,
          'filename': 'test.dart',
          'platform': 'dart',
        },
      ]);
    });

    test('preserves native VM gap handling at the end of a stack', () {
      final sut = fixture.getSut();
      for (final ending in ['', '\n', '\r\n']) {
        final newline = ending.isEmpty ? '\n' : ending;
        final stack =
            '#0 main (package:app/main.dart:1:2)$newline'
            '<asynchronous suspension>$ending';
        expect(
          sut.parse(stack).toJson(),
          sut.parse(Chain.parse(stack)).toJson(),
          reason: 'Trailing code units: ${ending.codeUnits}',
        );
      }
    });

    test('parses obfuscated stack trace', () {
      final stackTraces = [
        // Older format up to Dart SDK v2.18 (Flutter v3.3)
        '''
warning:  This VM has been configured to produce stack traces that violate the Dart standard.
*** *** *** *** *** *** *** *** *** *** *** *** *** *** *** ***
pid: 30930, tid: 30990, name 1.ui
build_id: '5346e01103ffeed44e97094ff7bfcc19'
isolate_dso_base: 723d447000, vm_dso_base: 723d447000
isolate_instructions: 723d452000, vm_instructions: 723d449000
    #00 abs 000000723d6346d7 virt 00000000001ed6d7 _kDartIsolateSnapshotInstructions+0x1e26d7
    #01 abs 000000723d637527 virt 00000000001f0527 _kDartIsolateSnapshotInstructions+0x1e5527
        ''',
        // Newer format
        '''
*** *** *** *** *** *** *** *** *** *** *** *** *** *** *** ***
pid: 19226, tid: 6103134208, name io.flutter.ui
os: macos arch: arm64 comp: no sim: no
isolate_dso_base: 10fa20000, vm_dso_base: 10fa20000
isolate_instructions: 10fa27070, vm_instructions: 10fa21e20
    #00 abs 000000723d6346d7 _kDartIsolateSnapshotInstructions+0x1e26d7
    #01 abs 000000723d637527 _kDartIsolateSnapshotInstructions+0x1e5527
        ''',
      ];

      for (var traceString in stackTraces) {
        final frames = fixture
            .getSut(considerInAppFramesByDefault: true)
            .parse(traceString)
            .frames
            .map((frame) => frame.toJson());

        expect(frames, [
          {'platform': 'native', 'instruction_addr': '0x000000723d637527'},
          {'platform': 'native', 'instruction_addr': '0x000000723d6346d7'},
        ], reason: "Failed to parse StackTrace:$traceString");
      }
    });

    test('parses normal stack trace', () {
      final frames = fixture
          .getSut(considerInAppFramesByDefault: true)
          .parse('''
#0 asyncThrows (file:/foo/bar/main.dart:404)
#1 MainScaffold.build.<anonymous closure> (package:example/main.dart:131)
#2 PlatformDispatcher._dispatchPointerDataPacket (dart:ui/platform_dispatcher.dart:341)
            ''')
          .frames
          .map((frame) => frame.toJson());
      expect(frames, [
        {
          'filename': 'platform_dispatcher.dart',
          'function': 'PlatformDispatcher._dispatchPointerDataPacket',
          'lineno': 341,
          'abs_path': '${eventOrigin}dart:ui/platform_dispatcher.dart',
          'in_app': false,
          'platform': 'dart',
        },
        {
          'filename': 'main.dart',
          'package': 'example',
          'function': 'MainScaffold.build.<fn>',
          'lineno': 131,
          'abs_path': '${eventOrigin}package:example/main.dart',
          'in_app': true,
          'platform': 'dart',
        },
        {
          'filename': 'main.dart',
          'function': 'asyncThrows',
          'lineno': 404,
          'abs_path': '${eventOrigin}main.dart',
          'in_app': true,
          'platform': 'dart',
        },
      ]);
    });

    test(
      'strips native headers with non-breaking spaces before or after the frame number',
      () {
        final sut = fixture.getSut();
        for (final prefix in ['\u00a0#0 ', '#0\u00a0']) {
          final stack =
              'private-header\n'
              '${prefix}main (file:///private-directory/main.dart:1:2)';
          final trace = sut.parse(StackTrace.fromString(stack));

          expect(trace.toJson().toString(), isNot(contains('private-')));
          expect(trace.frames.single.function, 'main');
          final longer = sut.parse('$stack\n#1 run (package:app/app.dart:3:4)');
          expect(longer.frames.map((f) => f.function), ['run', 'main']);
        }
      },
    );

    test('strips private paths in mixed VM and friendly stacks', () {
      const stack =
          '#0 main (file:///private-directory/main.dart:1:2)\n'
          'file:///private-directory/app.dart 10:2  run';
      final trace = fixture.getSut().parse(StackTrace.fromString(stack));

      expect(trace.toJson().toString(), isNot(contains('private-directory')));
      expect(
        trace.frames.map((f) => (f.function, f.fileName, f.lineNo, f.colNo)),
        [('run', 'app.dart', 10, 2), ('main', 'main.dart', 1, 2)],
      );
    });

    test(
      'strips private paths and queries from JS frames after a CRLF gap',
      () {
        final sut = fixture.getSut();
        const file = 'file:///private-directory/main.js:1:2';
        const url = 'https://example.com/main.js?user=private-value:1:2';
        for (final (frame, member) in [
          ('    at load ($file)', 'load'),
          ('    at load ($url)', 'load'),
          ('\tat load ($file)', 'load'),
          ('load@$file', 'load'),
          (file, '<fn>'),
        ]) {
          for (final ending in ['', '\r\n']) {
            final stack =
                'file:///private-directory/foo.dart 1:2  foo\r\n'
                '===== asynchronous gap ===========================\r\n'
                '$frame$ending';
            final trace = sut.parse(StackTrace.fromString(stack));
            final reason = '$frame with ending ${ending.codeUnits}';

            expect(
              trace.toJson().toString(),
              isNot(contains('private-')),
              reason: reason,
            );
            expect(
              trace.frames.map((f) => (f.function ?? f.absPath, f.fileName)),
              [
                (member, 'main.js'),
                ('<asynchronous suspension>', null),
                ('foo', 'foo.dart'),
              ],
              reason: reason,
            );
          }
        }
      },
    );

    test('drops error headers before a friendly stack and a CRLF gap', () {
      const stack =
          'Error: Cannot open /private-directory/data.txt\r\n'
          'package:app/app.dart 10:2  main\r\n'
          '===== asynchronous gap ===========================\r\n'
          '    at load (https://example.org/app.js:3:4)';
      final trace = fixture.getSut().parse(StackTrace.fromString(stack));

      expect(trace.toJson().toString(), isNot(contains('private-directory')));
      expect(trace.frames.map((f) => (f.function ?? f.absPath, f.lineNo)), [
        ('load', 3),
        ('<asynchronous suspension>', null),
        ('main', 10),
      ]);
    });

    for (final (kind, header) in [
      ('multiline', 'Error:\r\nCannot open /private-directory/data.txt'),
      ('HTTP', 'HTTP 404 for https://example.org/foo?token=private-value'),
      ('URL-only', 'https://example.org?token=private-value:1:2'),
      ('file error', 'app.dart failed to open /private-directory/data.txt'),
    ]) {
      test('drops the $kind header before a Dart frame and a CRLF gap', () {
        final stack =
            '$header\r\n'
            'file:///private-directory/app.dart 10:2  main\r\n'
            '===== asynchronous gap ===========================\r\n'
            '    at load (https://example.org/app.js:3:4)';
        final trace = fixture.getSut().parse(StackTrace.fromString(stack));

        expect(trace.toJson().toString(), isNot(contains('private-')));
        expect(trace.frames.map((f) => (f.function ?? f.absPath, f.fileName)), [
          ('load', 'app.js'),
          ('<asynchronous suspension>', null),
          ('main', 'app.dart'),
        ]);
      });
    }

    for (final (browser, frame, member) in [
      ('Firefox', 'run@https://example.org/run.js:1:2', 'run'),
      ('Safari', 'https://example.org/run.js:1:2', '<fn>'),
      ('JavaScriptCore', '\tat run (https://example.org/run.js:1:2)', 'run'),
    ]) {
      test('drops the header before a $browser frame and a CRLF gap', () {
        final stack =
            'Error: Cannot open /private-directory/data.txt\r\n'
            '$frame\r\n'
            '===== asynchronous gap ===========================\r\n'
            '    at load (https://example.org/app.js:3:4)';
        final trace = fixture.getSut().parse(StackTrace.fromString(stack));

        expect(trace.toJson().toString(), isNot(contains('private-directory')));
        expect(trace.frames.map((f) => (f.function ?? f.absPath, f.lineNo)), [
          ('load', 3),
          ('<asynchronous suspension>', null),
          (member, 1),
        ]);
      });
    }

    test('strips headers from each segment before the first V8 frame', () {
      const stack =
          'package:app/first.dart 1:2  first\r\n'
          '===== asynchronous gap ===========================\r\n'
          'Error: Cannot open /private-directory/data.txt\r\n'
          'file:///private-directory/app.dart 10:2  main\r\n'
          'run@https://example.org/run.js:2:3\r\n'
          '===== asynchronous gap ===========================\r\n'
          '    at load (https://example.org/app.js:3:4)';
      final trace = fixture.getSut().parse(stack);

      expect(trace.toJson().toString(), isNot(contains('private-directory')));
      expect(trace.frames.map((f) => f.function ?? f.absPath), [
        'load',
        '<asynchronous suspension>',
        'run',
        'main',
        '<asynchronous suspension>',
        'first',
      ]);
    });

    test('ignores a header-only segment before a CRLF gap and V8 frame', () {
      const stack =
          'Error: 404 Failed to load data\r\n'
          'Cannot open /private-directory/data.txt\r\n'
          '===== asynchronous gap ===========================\r\n'
          '    at load (https://example.org/app.js:3:4)';
      final trace = fixture.getSut().parse(stack);

      expect(trace.frames.single.function, 'load');
    });

    test('keeps the first of multiple V8 frames after a CRLF gap', () {
      const stack =
          'package:app/foo.dart 1:2  foo\r\n'
          '===== asynchronous gap ===========================\r\n'
          '    at load (file:///private-directory/main.js:3:4)\r\n'
          '    at run (file:///private-directory/main.js:5:6)';
      final frames = fixture.getSut().parse(stack).frames;

      expect(frames.map((f) => (f.function ?? f.absPath, f.lineNo, f.colNo)), [
        ('run', 5, 6),
        ('load', 3, 4),
        ('<asynchronous suspension>', null, null),
        ('foo', 1, 2),
      ]);
    });

    test('preserves friendly source locations and async gaps with CRLF', () {
      final trace = StackTrace.fromString(
        'package:app/main.dart 10:2  first\r\n'
        '===== asynchronous gap ===========================\r\n'
        'package:app/main.dart 20:4  last\r\n',
      );
      final frames = fixture.getSut().parse(trace).frames;

      expect(frames.map((f) => (f.function ?? f.absPath, f.lineNo, f.colNo)), [
        ('last', 20, 4),
        ('<asynchronous suspension>', null, null),
        ('first', 10, 2),
      ]);
    });

    for (final entry in {
      'V8':
          'Error: load failed\n    at load (https://example.com/app.js:10:2)\n'
          '    at https://example.com/main.js:20:4',
      'V8 after a numbered Dart frame':
          '#0 main (package:app/main.dart:1:2)\n'
          '    at load (https://example.com/app.js:10:2)',
      'Safari location after a numbered Dart frame':
          '#0 main (package:app/main.dart:1:2)\nhttps://example.com/app.js:10:2',
      'JavaScriptCore marker inside a numbered frame':
          '#0 main\tat load (https://example.com/app.js:10:2)',
      'Firefox eval marker inside a numbered frame':
          '#0 load@https://example.com/app.js line 6 > eval:3:4 (app.dart:1:2)',
      'Safari location between Unicode line breaks':
          '#0 main\u2028https://example.com/app.js:10:2\u2029(app.dart:1:2)\n'
          '#1 run (package:app/main.dart:3:4)',
      'V8 without a header': '    at load (https://example.com/app.js:10:2)',
      'V8 with CRLF':
          'Error\r\n    at load (https://example.com/app.js:10:2)\r\n'
          '    at https://example.com/main.js:20:4',
      'JavaScriptCore': '\tat load (https://example.com/app.js:10:2)',
      'Firefox': 'load@https://example.com/app.js:10:2',
      'Firefox without a source position': 'load@https://example.com/app.js',
      'Firefox with a source position on only one frame':
          'load@https://example.com/app.js\nmain@https://example.com/app.js:10',
      'Firefox with arguments':
          'load("a b")/inner@https://example.com/app.js:10',
      'Firefox eval':
          'anonymous/<@https://example.com/app.js line 6 > eval:3:4',
      'Firefox Function':
          'anonymous/<@https://example.com/app.js line 6 '
          '> eval line 1 > Function:3:4',
      'Safari': 'https://example.com/app.js:10:2\n[native code]',
      'Safari without a source position': 'https://example.com/app.js',
      'Safari without a column': 'https://example.com/app.js:10:',
    }.entries) {
      for (final isWeb in [false, true]) {
        final platform = isWeb ? 'web' : 'native';
        test('preserves $platform frames for ${entry.key}', () {
          fixture.options.platform = MockPlatform(isWeb: isWeb);
          final sut = fixture.getSut();
          final expected = sut.parse(Chain.parse(entry.value)).toJson();
          expect(
            sut.parse(StackTrace.fromString(entry.value)).toJson(),
            expected,
          );
        });
      }
    }

    test('preserves a stack captured by the browser runtime', () {
      fixture.options.platform = MockPlatform(isWeb: true);
      final sut = fixture.getSut();
      final stack = StackTrace.current;
      final expected = sut.parse(Chain.parse(stack.toString()));

      expect(expected.frames, isNotEmpty);
      expect(sut.parse(stack).toJson(), expected.toJson());
    }, testOn: 'browser');

    test('preserves the issue 4188 stack as an unparsed frame on web', () {
      fixture.options.platform = MockPlatform(isWeb: true);
      final sut = fixture.getSut();
      final frame = sut.parse(unknownStackFromIssue4188).frames.single;

      expect(frame.function, unknownStackFromIssue4188);
    });

    test('preserves web header stripping and async gap precedence', () {
      const vm = '#0 main (package:app/main.dart:1:2)';
      const js = 'load@https://example.com/app.js:10:2';
      const friendlyGap = '===== asynchronous gap ===========================';
      fixture.options.platform = MockPlatform(isWeb: true);
      final sut = fixture.getSut();
      for (final (input, afterHeader) in [
        (
          'before\n \n # header\n\tat load (app.js:1:2)',
          ' \n # header\n\tat load (app.js:1:2)',
        ),
        ('before\r\n\u00a0# header\n$js', '\n\u00a0# header\n$js'),
        (
          '$vm\n<asynchronous suspension>\n$js',
          '$vm\n<asynchronous suspension>\n$js',
        ),
        ('$js\n$friendlyGap\n$vm', vm),
        ('$js\n$friendlyGap\n$js', '$js\n$friendlyGap\n$js'),
        ('$js\r\n$friendlyGap\r\n$js', '$js\r\n$friendlyGap\r\n$js'),
        ('package:app/main.dart 1:2  main', 'package:app/main.dart 1:2  main'),
      ]) {
        expect(
          sut.parse(input).toJson(),
          sut.parse(Chain.parse(afterHeader)).toJson(),
          reason: input,
        );
      }
    });

    for (final friendly in [false, true]) {
      final format = friendly ? 'friendly' : 'VM';
      test('preserves long $format frames and strips private directories', () {
        final member = 'identifier' * 160;
        const uri = 'file:///private-directory/app.dart';
        final line = friendly ? '$uri 10:2  $member' : '#0 $member ($uri:10:2)';
        final json = fixture.getSut().parse(line).frames.single.toJson();

        expect(json['function'], member);
        expect(json['filename'], 'app.dart');
        expect(json['abs_path'], '${eventOrigin}app.dart');
        expect((json['lineno'], json['colno']), (10, 2));
        expect(json.toString(), isNot(contains('private-directory')));
      });
    }

    test('strips private paths after mixed line endings', () {
      final sut = fixture.getSut();
      for (final ending in ['\r\r\n', '\u2028\n', '\u2029\n']) {
        final stack =
            'file:///private-directory/main.dart 10:2  main$ending'
            'file:///private-directory/app.dart 1:3  new Foo';
        final trace = sut.parse(stack);

        expect(trace.toJson().toString(), isNot(contains('private-directory')));
        expect(
          trace.frames.map((f) => (f.function, f.fileName, f.lineNo, f.colNo)),
          [('new Foo', 'app.dart', 1, 3), ('main', 'main.dart', 10, 2)],
        );
      }
    });

    test('preserves friendly locations with embedded line separators', () {
      for (final separator in ['\r', '\u2028', '\u2029']) {
        final line = 'file:///private-directory/app.dart 10:2${separator}run';
        final json = fixture.getSut().parse(line).frames.single.toJson();

        expect(json['function'], 'run');
        expect((json['lineno'], json['colno']), (10, 2));
        expect(json.toString(), isNot(contains('private-directory')));
      }
    });

    test('preserves friendly member text around line separators', () {
      const prefix = 'package:app/main.dart 1:2  first\n';
      const location = 'package:app/main.dart 2:3';
      for (final line in [
        '$location \u2028123',
        '$location  \u2029',
        '$location  one\u2029two',
        'package:app/main.dart\u20282:3  run',
      ]) {
        final expected = Frame.parseFriendly(line);
        final actual = fixture
            .getSut()
            .parse('$prefix$line\n$prefix')
            .frames[1];
        expect(
          (actual.function, actual.lineNo, actual.colNo),
          (expected.member, expected.line, expected.column),
          reason: line,
        );
      }
    });

    test('remove frames if only async gap is left', () {
      final frames = fixture
          .getSut(considerInAppFramesByDefault: true)
          .parse(
            StackTrace.fromString('''
<asynchronous suspension>
            '''),
          )
          .frames
          .map((frame) => frame.toJson());
      expect(frames.isEmpty, true);
    });

    test('sets platform to javascript for web and dart for non-web', () {
      final frame = Frame(Uri.parse('file://foo/bar/baz.dart'), 1, 2, 'buzz');
      // Test for web platform
      fixture.options.platform = MockPlatform(isWeb: true);
      final webSut = fixture.getSut();
      var webFrame = webSut.encodeStackTraceFrame(frame)!;
      expect(webFrame.platform, 'javascript');

      // Test for non-web platform
      fixture.options.platform = MockPlatform(isWeb: false);
      final nativeFrameBeforeSut = fixture.getSut();
      var nativeFrameBefore = nativeFrameBeforeSut.encodeStackTraceFrame(
        frame,
      )!;
      expect(nativeFrameBefore.platform, 'dart');
    });
  });
}

class Fixture {
  final options = defaultTestOptions()..platform = MockPlatform(isWeb: false);

  SentryStackTraceFactory getSut({
    List<String> inAppIncludes = const [],
    List<String> inAppExcludes = const [],
    bool considerInAppFramesByDefault = true,
    bool includeModuleInStackTrace = false,
  }) {
    inAppIncludes.forEach(options.addInAppInclude);
    inAppExcludes.forEach(options.addInAppExclude);
    options.considerInAppFramesByDefault = considerInAppFramesByDefault;
    options.includeModuleInStackTrace = includeModuleInStackTrace;

    return SentryStackTraceFactory(options);
  }
}
