import 'package:flutter_test/flutter_test.dart';
import 'package:sentry_flutter/src/profiling/trace_profiler.dart';

void main() {
  group('$TraceProfiler', () {
    late Fixture fixture;
    setUp(() => fixture = Fixture());

    test('shares a recording until the last overlapping root ends', () {
      final profiler = fixture.getSut();
      final first = profiler.startRoot();
      final second = profiler.startRoot();
      first();
      expect(fixture.calls, ['start']);
      second();
      profiler.startRoot()();
      expect(fixture.calls, ['start', 'stop', 'start', 'stop']);
    });

    test('a repeated finish cannot release another root', () {
      final profiler = fixture.getSut();
      final first = profiler.startRoot();
      final second = profiler.startRoot();
      first();
      first();
      expect(fixture.calls, ['start']);
      second();
      expect(fixture.calls, ['start', 'stop']);
    });

    test('stops on close and ignores late finishes', () {
      final profiler = fixture.getSut();
      final end = profiler.startRoot();
      profiler.close();
      end();
      expect(fixture.calls, ['start', 'stop']);
    });
  });
}

class Fixture {
  final calls = <String>[];
  TraceProfiler getSut() => TraceProfiler(
    start: () => calls.add('start'),
    stop: () => calls.add('stop'),
  );
}
