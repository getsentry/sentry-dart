import 'package:sentry/sentry.dart';

// The short, unrecognized stack from getsentry/sentry-dart#4188.
const unknownStackFromIssue4188 =
    '(a)(a)(a)(a)(a)(a)(a)(a)(a)(a)(a)(a)(a)'
    '(a)(a)(a)(a)(a)(a)(a)(a)(a)(a)(a)(a)(a)!';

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
    // Several independent captures make a multi-second regression visible
    // under the parent's generous deadline, including on a fast test host.
    for (var i = 0; i < 3; i++) {
      captured = null;
      await Sentry.captureException(
        StateError('unknown stack'),
        stackTrace: StackTrace.fromString(unknownStackFromIssue4188),
      );
      if (captured?.frames.single.function != unknownStackFromIssue4188) {
        throw StateError('Expected the original unparsed frame');
      }
    }

    // Exercise member normalization across many frames while keeping each
    // capture small. Runs of "<" make upstream's async-body regex quadratic.
    // Both members contain "_async_body>" so the async-body rewrite runs, and
    // neither is rewritten. The second makes every "<" reuse one far ">".
    final members = ['_async_body>${'<' * 1000}', '${'<' * 1000}>_async_body>'];
    const framesPerCapture = 10;
    for (final member in members) {
      final trace = StackTrace.fromString(
        [
          for (var i = 0; i < framesPerCapture; i++)
            '#$i $member (package:app/main.dart:${i + 1}:2)',
        ].join('\n'),
      );
      for (var i = 0; i < 200; i++) {
        captured = null;
        await Sentry.captureException(
          StateError('VM stack'),
          stackTrace: trace,
        );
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
    }
  } finally {
    await Sentry.close();
  }
}
