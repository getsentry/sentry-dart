// Copyright 2017 The Chromium Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import 'package:sentry/src/stack_trace/origin.dart';
import 'package:sentry/src/platform/mock_platform.dart';
import 'package:sentry/src/stack_trace/sentry_stack_trace_factory.dart';
import 'package:stack_trace/stack_trace.dart';
import 'package:test/test.dart';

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
    test('encodes a simple stack trace', () {
      final frames = Fixture()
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
      final sut = Fixture().getSut(considerInAppFramesByDefault: true);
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
      final frames = Fixture()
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
        final frames = Fixture()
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
      final frames = Fixture()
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

    test('preserves friendly source locations and async gaps with CRLF', () {
      final trace = StackTrace.fromString(
        'package:app/main.dart 10:2  first\r\n'
        '===== asynchronous gap ===========================\r\n'
        'package:app/main.dart 20:4  last\r\n',
      );
      final frames = Fixture().getSut().parse(trace).frames;

      expect(frames.map((f) => (f.function ?? f.absPath, f.lineNo, f.colNo)), [
        ('last', 20, 4),
        ('<asynchronous suspension>', null, null),
        ('first', 10, 2),
      ]);
    });

    test('uses the browser stack format only on web', () {
      const line = 'load@https://example.com/app.js:10:2';
      final fixture = Fixture();
      expect(fixture.getSut().parse(line).frames.single.function, line);

      fixture.options.platform = MockPlatform(isWeb: true);
      final webFrame = fixture.getSut().parse(line).frames.single;
      expect(
        (webFrame.function, webFrame.lineNo, webFrame.colNo),
        ('load', 10, 2),
      );
    });

    for (final friendly in [false, true]) {
      final format = friendly ? 'friendly' : 'VM';
      test('preserves long $format frames and strips private directories', () {
        final member = 'identifier' * 160;
        const uri = 'file:///private-directory/app.dart';
        final line = friendly ? '$uri 10:2  $member' : '#0 $member ($uri:10:2)';
        final json = Fixture().getSut().parse(line).frames.single.toJson();

        expect(json['function'], member);
        expect(json['filename'], 'app.dart');
        expect(json['abs_path'], '${eventOrigin}app.dart');
        expect((json['lineno'], json['colno']), (10, 2));
        expect(json.toString(), isNot(contains('private-directory')));
      });
    }

    test('preserves friendly locations with embedded line separators', () {
      for (final separator in ['\r', '\u2028', '\u2029']) {
        final line = 'file:///private-directory/app.dart 10:2${separator}run';
        final json = Fixture().getSut().parse(line).frames.single.toJson();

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
        final actual = Fixture()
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
      final frames = Fixture()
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
      final fixture = Fixture();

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
