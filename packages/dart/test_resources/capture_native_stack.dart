import 'package:sentry/sentry.dart';

Future<void> main() async {
  SentryStackTrace? captured;
  await Sentry.init((options) {
    options.dsn = 'https://public@example.invalid/1';
    options.beforeSend = (event, _) {
      captured = event.exceptions?.first.stackTrace;
      return null;
    };
  });
  try {
    // The short, unrecognized stack from getsentry/sentry-dart#4188.
    const unknown =
        '(a)(a)(a)(a)(a)(a)(a)(a)(a)(a)(a)(a)(a)'
        '(a)(a)(a)(a)(a)(a)(a)(a)(a)(a)(a)(a)(a)!';
    // Several independent captures make a multi-second regression visible
    // under the parent's generous deadline, including on a fast test host.
    for (var i = 0; i < 3; i++) {
      captured = null;
      await Sentry.captureException(
        StateError('unknown stack'),
        stackTrace: StackTrace.fromString(unknown),
      );
      if (captured?.frames.single.function != unknown) {
        throw StateError('Expected the original unparsed frame');
      }
    }

    // Exercise member normalization across many frames while keeping each
    // capture small. The missing closing bracket is significant.
    final member = '<' * 1000;
    const framesPerCapture = 10;
    final trace = StackTrace.fromString(
      [
        for (var i = 0; i < framesPerCapture; i++)
          '#$i $member (package:app/main.dart:${i + 1}:2)',
      ].join('\n'),
    );
    for (var i = 0; i < 200; i++) {
      captured = null;
      await Sentry.captureException(StateError('VM stack'), stackTrace: trace);
      final frames = captured?.frames;
      if (frames == null || frames.length != framesPerCapture) {
        throw StateError('Expected $framesPerCapture captured VM frames');
      }
      for (var j = 0; j < frames.length; j++) {
        final frame = frames[j];
        if (frame.function != member ||
            frame.fileName != 'main.dart' ||
            frame.lineNo != framesPerCapture - j ||
            frame.colNo != 2) {
          throw StateError('Unexpected VM frame at index $j');
        }
      }
    }
  } finally {
    await Sentry.close();
  }
}
