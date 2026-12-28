import 'package:flutter_test/flutter_test.dart';
import 'package:sentry_flutter/sentry_flutter.dart';
import 'package:sentry_flutter/src/profiling/trace_profiler.dart';

import '../fixtures/fake_native_profiler.dart';

void main() {
  group('$TraceProfiler', () {
    late Fixture fixture;
    setUp(() => fixture = Fixture());

    test('shares a recording until the last overlapping root ends', () {
      final profiler = fixture.getSut();
      final first = SpanId.newId();
      final second = SpanId.newId();
      expect(profiler.onRootSpanStart(first), 'recording');
      expect(profiler.onRootSpanStart(second), 'recording');
      profiler.onRootSpanEnd(first);
      expect(fixture.native.calls, ['start']);
      profiler.onRootSpanEnd(second);
      expect(fixture.native.calls, ['start', 'stop']);
    });

    test('ignores duplicate finishes and roots started before setup', () {
      final profiler = fixture.getSut();
      final first = SpanId.newId();
      final second = SpanId.newId();
      profiler.onRootSpanStart(first);
      profiler.onRootSpanStart(second);
      profiler.onRootSpanEnd(first);
      profiler.onRootSpanEnd(first);
      profiler.onRootSpanEnd(SpanId.newId());
      expect(fixture.native.calls, ['start']);
      profiler.onRootSpanEnd(second);
      expect(fixture.native.calls, ['start', 'stop']);
    });

    test('restarts after a native interruption with a fresh set of roots', () {
      final profiler = fixture.getSut();
      final interrupted = SpanId.newId();
      profiler.onRootSpanStart(interrupted);
      fixture.native.currentProfilerId = null;
      final resumed = SpanId.newId();
      expect(profiler.onRootSpanStart(resumed), 'recording');
      profiler.onRootSpanEnd(resumed);
      expect(fixture.native.calls, ['start', 'start', 'stop']);
      profiler.onRootSpanEnd(interrupted);
      expect(fixture.native.calls, hasLength(3));
    });

    test('does not retain roots from a sampled-out session', () {
      final profiler = fixture.getSut();
      fixture.native.sampled = false;
      final skipped = SpanId.newId();
      expect(profiler.onRootSpanStart(skipped), isNull);
      fixture.native.sampled = true;
      final next = SpanId.newId();
      expect(profiler.onRootSpanStart(next), 'recording');
      profiler.onRootSpanEnd(next);
      profiler.onRootSpanEnd(skipped);
      expect(fixture.native.calls, ['start', 'start', 'stop']);
    });

    test('stops on close and ignores late finishes', () {
      final profiler = fixture.getSut();
      final root = SpanId.newId();
      profiler.onRootSpanStart(root);
      profiler.close();
      profiler.onRootSpanEnd(root);
      expect(fixture.native.calls, ['start', 'stop']);
    });
  });
}

class Fixture {
  final native = FakeNativeProfiler();

  TraceProfiler getSut() => TraceProfiler(native);
}
