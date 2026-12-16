// ignore_for_file: invalid_use_of_internal_member

import 'package:flutter/widgets.dart';
import 'package:meta/meta.dart';

import '../../sentry_flutter.dart';
import '../utils/internal_logger.dart';
import 'native_profiler.dart';
import 'trace_profiler.dart';

/// Installs the profiler for the configured lifecycle. The native SDK
/// integration installs it after native init and closes it before teardown.
@internal
final class ProfilingSetup {
  final NativeProfiler _native;
  SentryFlutterOptions? _options;
  SentryProfiler? _profiler;

  ProfilingSetup(this._native);

  void install(SentryFlutterOptions options) {
    final profiler = switch (options.profiling.lifecycle) {
      SentryProfileLifecycle.manual => _manualProfiler(options),
      SentryProfileLifecycle.trace => _traceProfiler(options),
    };
    if (profiler == null) return;
    _options = options;
    _profiler = profiler;
    options.profiler = profiler;
  }

  SentryProfiler? _manualProfiler(SentryFlutterOptions options) {
    // The host app configured the native SDK, including its sampling.
    if (!options.autoInitializeNativeSdk) return ManualProfiler(_native);
    if (options.profiling.sessionSampleRate == 0) {
      // A launch profile may have been scheduled on a previous launch, before
      // Flutter could read the new sample rate.
      _native.stop();
      return null;
    }
    options.sdk.addFeature(SentryFeatures.continuousProfilingManualLifecycle);
    return ManualProfiler(_native);
  }

  SentryProfiler? _traceProfiler(SentryFlutterOptions options) {
    final profiling = options.profiling;
    if (profiling.profileAppStarts) {
      internalLogger.warning('Trace profiling ignores profileAppStarts.');
    }
    if (!options.autoInitializeNativeSdk) {
      // Never take ownership of a recording the host app configured.
      internalLogger.warning(
        'Trace profiling requires Flutter to initialize the native SDK.',
      );
      return null;
    }
    // Dart roots own start and stop, so end any launch profile.
    _native.stop();
    if (profiling.sessionSampleRate == 0) return null;
    if (!options.isTracingEnabled()) {
      internalLogger.warning(
        'Trace profiling requires tracesSampleRate or tracesSampler.',
      );
      return null;
    }
    options.sdk.addFeature(SentryFeatures.continuousProfilingTraceLifecycle);
    // Cocoa stops when iOS resigns active, but a manual start can restart it
    // in the background. Check Flutter's current state on each new root.
    return TraceProfiler(
      _native,
      canStart: options.platform.isIOS
          ? () =>
                options.bindingUtils.instance?.lifecycleState ==
                AppLifecycleState.resumed
          : null,
    );
  }

  void close() {
    final options = _options;
    if (options != null && identical(options.profiler, _profiler)) {
      options.profiler = null;
    }
    if (_profiler case final TraceProfiler trace) trace.close();
    _profiler = null;
    _options = null;
  }
}

@internal
final class ManualProfiler implements SentryProfiler {
  final NativeProfiler _native;

  ManualProfiler(this._native);

  void start() => _native.start();
  void stop() => _native.stop();

  @override
  String? get currentProfilerId => _native.currentProfilerId;

  @override
  String? onRootSpanStart(SpanId spanId) => currentProfilerId;

  @override
  void onRootSpanEnd(SpanId spanId) {}
}
