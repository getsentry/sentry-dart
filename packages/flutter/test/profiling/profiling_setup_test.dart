// ignore_for_file: invalid_use_of_internal_member

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sentry/src/platform/mock_platform.dart';
import 'package:sentry_flutter/sentry_flutter.dart';
import 'package:sentry_flutter/src/profiling/profiling_setup.dart';

import '../fixtures/fake_native_profiler.dart';
import '../mocks.dart';

void main() {
  group('$ProfilingSetup', () {
    late Fixture fixture;
    setUp(() => fixture = Fixture());

    test('reports only the manual lifecycle by default when enabled', () {
      fixture.options.profiling.sessionSampleRate = 0.1;
      fixture.getSut();
      expect(fixture.lifecycleFeatures, ['continuousProfilingManualLifecycle']);
    });

    test('reports only the trace lifecycle when enabled', () {
      fixture.options.profiling
        ..sessionSampleRate = 0.1
        ..lifecycle = SentryProfileLifecycle.trace;
      fixture.getSut();
      expect(fixture.lifecycleFeatures, ['continuousProfilingTraceLifecycle']);
    });

    testWidgets('joins a live iOS recording while Flutter is paused', (
      tester,
    ) async {
      fixture.options.platform = MockPlatform.iOS();
      fixture.options.profiling
        ..lifecycle = SentryProfileLifecycle.trace
        ..sessionSampleRate = 1;
      final setup = fixture.getSut();
      addTearDown(setup.close);
      fixture.native.calls.clear();
      final profiler = fixture.options.profiler!;
      final changeState = tester.binding.handleAppLifecycleStateChanged;
      changeState(AppLifecycleState.resumed);
      final first = SpanId.newId();
      expect(profiler.onRootSpanStart(first), 'recording');

      // A full-screen native modal hides Flutter while iOS stays active.
      changeState(AppLifecycleState.paused);
      addTearDown(() => changeState(AppLifecycleState.resumed));
      final second = SpanId.newId();
      expect(profiler.onRootSpanStart(second), 'recording');
      profiler.onRootSpanEnd(first);
      expect(fixture.native.calls, ['start']);
      profiler.onRootSpanEnd(second);
      expect(fixture.native.calls, ['start', 'stop']);
    });

    testWidgets('waits for iOS to resume after Cocoa stops recording', (
      tester,
    ) async {
      fixture.options.platform = MockPlatform.iOS();
      fixture.options.profiling
        ..lifecycle = SentryProfileLifecycle.trace
        ..sessionSampleRate = 1;
      final setup = fixture.getSut();
      addTearDown(setup.close);
      final profiler = fixture.options.profiler!;
      final changeState = tester.binding.handleAppLifecycleStateChanged;
      changeState(AppLifecycleState.resumed);
      final interrupted = SpanId.newId();
      expect(profiler.onRootSpanStart(interrupted), 'recording');

      // Cocoa stops the recording when iOS resigns active.
      fixture.native.currentProfilerId = null;
      fixture.native.calls.clear();
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
      ]) {
        changeState(state);
        final skipped = SpanId.newId();
        expect(profiler.onRootSpanStart(skipped), isNull, reason: state.name);
        profiler.onRootSpanEnd(skipped);
      }
      changeState(AppLifecycleState.resumed);
      expect(fixture.native.calls, isEmpty);

      final resumed = SpanId.newId();
      expect(profiler.onRootSpanStart(resumed), 'recording');
      profiler.onRootSpanEnd(interrupted);
      expect(fixture.native.calls, ['start']);
      profiler.onRootSpanEnd(resumed);
      expect(fixture.native.calls, ['start', 'stop']);
    });

    testWidgets('allows macOS roots while the window is inactive', (
      tester,
    ) async {
      fixture.options.platform = MockPlatform.macOS();
      fixture.options.profiling
        ..lifecycle = SentryProfileLifecycle.trace
        ..sessionSampleRate = 1;
      final setup = fixture.getSut();
      addTearDown(setup.close);
      final profiler = fixture.options.profiler!;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      final root = SpanId.newId();
      expect(profiler.onRootSpanStart(root), 'recording');
      profiler.onRootSpanEnd(root);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    });

    test('stops launch profiling when Flutter opts out', () {
      fixture.getSut();
      expect(fixture.native.calls, ['stop']);
      expect(fixture.lifecycleFeatures, isEmpty);
      expect(fixture.options.profiler, isNull);
    });

    test(
      'keeps manual controls available when the host initializes Cocoa',
      () async {
        fixture.options.autoInitializeNativeSdk = false;
        await Sentry.init((_) {}, options: fixture.options);
        addTearDown(Sentry.close);
        final setup = fixture.getSut();
        expect(fixture.lifecycleFeatures, isEmpty);

        SentryFlutter.startProfiler();
        expect(fixture.options.profiler!.currentProfilerId, 'recording');
        SentryFlutter.stopProfiler();
        setup.close();
        expect(fixture.native.calls, ['start', 'stop']);
        expect(fixture.options.profiler, isNull);
      },
    );

    test(
      'warns when tracing is disabled or app start profiling is requested',
      () {
        final logger = fixture.captureWarnings();
        fixture.options.tracesSampleRate = null;
        fixture.options.profiling
          ..lifecycle = SentryProfileLifecycle.trace
          ..sessionSampleRate = 1
          ..profileAppStarts = true;
        fixture.getSut();
        expect(fixture.options.profiler, isNull);
        expect(fixture.lifecycleFeatures, isEmpty);
        expect(logger.warnings, contains(contains('tracesSampleRate')));
        expect(logger.warnings, contains(contains('profileAppStarts')));
      },
    );

    test('leaves a host-initialized native SDK alone in trace mode', () {
      final logger = fixture.captureWarnings();
      fixture.options.autoInitializeNativeSdk = false;
      fixture.options.profiling
        ..lifecycle = SentryProfileLifecycle.trace
        ..sessionSampleRate = 1;
      fixture.getSut();
      expect(fixture.options.profiler, isNull);
      expect(fixture.native.calls, isEmpty);
      expect(fixture.lifecycleFeatures, isEmpty);
      expect(logger.warnings, contains(contains('initialize the native SDK')));
    });

    test('ignores public manual controls in trace mode', () async {
      fixture.options.profiling
        ..lifecycle = SentryProfileLifecycle.trace
        ..sessionSampleRate = 1;
      await Sentry.init((_) {}, options: fixture.options);
      addTearDown(Sentry.close);
      final setup = fixture.getSut();
      addTearDown(setup.close);
      fixture.native.calls.clear();

      SentryFlutter.startProfiler();
      expect(fixture.native.calls, isEmpty);
      final root = Sentry.startInactiveSpan('work');
      SentryFlutter.stopProfiler();
      expect(fixture.native.calls, ['start']);
      root.end();
      expect(fixture.native.calls, ['start', 'stop']);
    });

    test('detaches before late roots can stop a new profiler', () {
      fixture.options.profiling
        ..lifecycle = SentryProfileLifecycle.trace
        ..sessionSampleRate = 1;
      final setup = fixture.getSut();
      final old = fixture.options.profiler!;
      final root = SpanId.newId();
      old.onRootSpanStart(root);
      setup.close();
      expect(fixture.options.profiler, isNull);

      fixture.getSut();
      fixture.options.profiler!.onRootSpanStart(SpanId.newId());
      fixture.native.calls.clear();
      old.onRootSpanEnd(root);
      expect(fixture.native.calls, isEmpty);
    });
  });
}

class Fixture {
  final native = FakeNativeProfiler();
  final options = defaultTestOptions()..tracesSampleRate = 1;

  Iterable<String> get lifecycleFeatures => options.sdk.features.where(
    (feature) =>
        feature.startsWith('continuousProfiling') &&
        feature.endsWith('Lifecycle'),
  );

  ProfilingSetup getSut() => ProfilingSetup(native)..install(options);

  MockLogger captureWarnings() {
    addTearDown(() => SentryInternalLogger.configure(isEnabled: false));
    return MockLogger()..captureInternalLogs();
  }
}

extension on MockLogger {
  Iterable<String> get warnings => items
      .where((item) => item.level == SentryLevel.warning)
      .map((item) => item.message);
}
