import 'package:flutter_test/flutter_test.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

void main() {
  group('$SentryProfilingOptions', () {
    test('keeps the previous session sample rate after invalid input', () {
      final options = SentryProfilingOptions()..sessionSampleRate = 0.25;
      for (final rate in [-0.1, 1.1, double.nan, double.infinity]) {
        options.sessionSampleRate = rate;
        expect(options.sessionSampleRate, 0.25);
      }
    });
  });
}
