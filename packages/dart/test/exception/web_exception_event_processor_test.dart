@TestOn('browser')
library;

import 'dart:js_interop';

import 'package:sentry/sentry.dart';
import 'package:sentry/src/exception/web_exception_event_processor.dart';
import 'package:sentry/src/stack_trace/origin.dart';
import 'package:sentry/src/stack_trace/sentry_stack_trace_factory.dart';
import 'package:test/test.dart';

import '../test_utils.dart';

@JS('_sentryDartWasmDebugId')
external set _debugId(JSAny? value);

const _id = '846271d5-c3b9-4435-b3b7-c268c8f59e6b';
const _stack = '''
    at https://example.com/app/main.dart.wasm?v=1:wasm-function[119]:0xbb13
    at run (https://example.com/app/main.dart.wasm:wasm-function[23]:0x0)
    at call (https://example.com/main.dart.js:15:33)
''';

void main() {
  group('$WebExceptionEventProcessor', () {
    late Fixture fixture;

    setUp(() {
      fixture = Fixture();
      _debugId = _id.toJS;
    });

    tearDown(() async {
      _debugId = null;
      await Sentry.close();
    });

    test('links mixed frames to the module after existing images', () async {
      final js = DebugImage(type: 'sourcemap', codeFile: 'main.dart.js');
      final event = await fixture.getSut(
        _stack,
        images: List.unmodifiable([js]),
      );
      expect(fixture.options.sdk.features, contains('wasmSourceMaps'));
      final frames = event.stacktrace!.frames;
      expect(frames.first.platform, 'javascript');
      expect(frames.first.colNo, 33);
      expect(frames[1].instructionAddr, '0x0');
      expect(frames.last.toJson(), {
        'filename': 'main.dart.wasm',
        'abs_path': '${eventOrigin}main.dart.wasm',
        'instruction_addr': '0xbb13',
        'platform': 'native',
        'addr_mode': 'rel:1',
        'in_app': true,
      });
      expect(event.debugMeta!.images.first, same(js));
      expect(event.debugMeta!.images.last.toJson(), {
        'type': 'wasm',
        'code_file': '${eventOrigin}main.dart.wasm',
        'debug_id': _id,
        'code_id': '846271d5c3b94435b3b7c268c8f59e6b',
      });
      expect(event.debugMeta!.images, hasLength(2));
    });

    test('keeps a single V8 Wasm frame without an error header', () async {
      final event = await fixture.getSut(
        '    at https://example.com/main.dart.wasm:wasm-function[5]:0x1af',
      );
      final frame = event.stacktrace!.frames.single;
      expect(frame.platform, 'native');
      expect(frame.instructionAddr, '0x1af');
    });

    test('preserves an opt-out from in-app frames by default', () async {
      fixture.options.considerInAppFramesByDefault = false;
      final event = await fixture.getSut(_stack);
      final frame = event.stacktrace!.frames.last;
      expect(frame.platform, 'native');
      expect(frame.toJson()['in_app'], isFalse);
    });

    test('handles Firefox thread frames and reuses a matching image', () async {
      final event = await fixture.getSut(
        'run@https://example.com/main.dart.wasm:wasm-function[5]:0x1af',
        thread: true,
        images: [DebugImage(type: 'wasm', debugId: _id)],
      );
      expect(event.debugMeta!.images, hasLength(1));
      final frame = event.stacktrace!.frames.single;
      expect(frame.toJson()['addr_mode'], 'rel:0');
      expect(frame.instructionAddr, '0x1af');
    });

    test('skips missing offsets and converts nested exceptions', () async {
      final missing = SentryStackFrame(
        fileName: 'main.dart.wasm',
        platform: 'javascript',
        lineNo: 1,
      );
      final event = await fixture.getSut(_stack, parent: missing);
      expect(missing.platform, 'javascript');
      expect(event.exceptions, hasLength(2));
      expect(event.debugMeta!.images.single.debugId, _id);
    });

    for (final id in [null, 'bad-id']) {
      test('keeps the original stack with debug ID $id', () async {
        _debugId = id?.toJS;
        final event = await fixture.getSut(_stack);
        expect(fixture.options.sdk.features, isNot(contains('wasmSourceMaps')));
        expect(event.stacktrace!.frames.last.platform, 'javascript');
        expect(event.debugMeta, isNull);
      });
    }

    test('ignores renderer modules', () async {
      final event = await fixture.getSut(
        '    at https://example.com/skwasm.wasm:wasm-function[1]:0x1',
      );
      expect(event.debugMeta, isNull);
    });
  });
}

class Fixture {
  final options = defaultTestOptions();

  Future<SentryEvent> getSut(
    String raw, {
    bool thread = false,
    SentryStackFrame? parent,
    List<DebugImage>? images,
  }) async {
    late SentryEvent result;
    await Sentry.init(options: options, (options) {
      options.beforeSend = (event, hint) {
        result = event;
        return null;
      };
    });
    final stack = SentryStackTraceFactory(options).parse(raw.trimRight());
    var exception = SentryException(
      type: 'Error',
      value: 'test',
      stackTrace: stack,
    );
    if (parent != null) {
      exception = SentryException(
        type: 'Parent',
        value: 'outer',
        stackTrace: SentryStackTrace(frames: [parent]),
      )..addException(exception);
    }
    await Sentry.captureEvent(
      SentryEvent(
        exceptions: thread ? null : [exception],
        threads: thread ? [SentryThread(stacktrace: stack)] : null,
        debugMeta: images == null ? null : DebugMeta(images: images),
      ),
    );
    return result;
  }
}
