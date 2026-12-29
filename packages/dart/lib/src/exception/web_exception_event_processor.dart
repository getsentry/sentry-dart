import 'dart:js_interop';

import '../constants.dart';
import '../hint.dart';
import '../protocol.dart';
import '../sentry_options.dart';
import 'exception_event_processor.dart';

ExceptionEventProcessor exceptionEventProcessor(SentryOptions options) =>
    WebExceptionEventProcessor(options);

// The Dart plugin registers the build ID in main.dart.mjs before main runs.
@JS('_sentryDartWasmDebugId')
external JSAny? get _wasmDebugId;

class WebExceptionEventProcessor implements ExceptionEventProcessor {
  WebExceptionEventProcessor(SentryOptions options) {
    if (_debugId != null) {
      options.sdk.addFeature(SentryFeatures.wasmSourceMaps);
    }
  }

  static final _uuid = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
  );

  // Snapshot the ID for this SDK instance in case another app loads later.
  final String? _debugId = _readDebugId();

  static String? _readDebugId() {
    final id = _wasmDebugId;
    if (id == null || !id.isA<JSString>()) return null;
    final debugId = (id as JSString).toDart;
    return _uuid.hasMatch(debugId) ? debugId : null;
  }

  @override
  SentryEvent apply(SentryEvent event, Hint hint) {
    final debugId = _debugId;
    if (debugId == null) return event;

    int? imageIndex;
    for (final frame in _frames(event)) {
      final column = frame.colNo;
      if (frame.platform != 'javascript' ||
          frame.fileName != 'main.dart.wasm' ||
          frame.lineNo != 1 ||
          column == null ||
          column < 1) {
        continue;
      }

      imageIndex ??= _addImage(event, debugId, frame.absPath);
      // package:stack_trace encodes a Wasm byte offset as a one-based column.
      // A stripped module's "function" is just the function index.
      frame
        ..platform = 'native'
        ..instructionAddr = '0x${(column - 1).toRadixString(16)}'
        ..addrMode = 'rel:$imageIndex'
        ..lineNo = null
        ..colNo = null
        ..function = null
        ..inApp = null;
    }
    return event;
  }

  Iterable<SentryStackFrame> _frames(SentryEvent event) sync* {
    Iterable<SentryStackFrame> exceptionFrames(
      SentryException exception,
    ) sync* {
      yield* exception.stackTrace?.frames ?? const [];
      for (final child in exception.exceptions ?? const <SentryException>[]) {
        yield* exceptionFrames(child);
      }
    }

    for (final exception in event.exceptions ?? const <SentryException>[]) {
      yield* exceptionFrames(exception);
    }
    for (final thread in event.threads ?? const <SentryThread>[]) {
      yield* thread.stacktrace?.frames ?? const [];
    }
  }

  int _addImage(SentryEvent event, String debugId, String? codeFile) {
    final meta = event.debugMeta ??= DebugMeta();
    final images = meta.images;
    final index = images.indexWhere(
      (image) => image.type == 'wasm' && image.debugId == debugId,
    );
    if (index >= 0) return index;
    meta.addDebugImage(
      DebugImage(
        type: 'wasm',
        debugId: debugId,
        codeId: debugId.replaceAll('-', ''),
        codeFile: codeFile,
      ),
    );
    return images.length;
  }
}
