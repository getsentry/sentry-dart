import 'package:meta/meta.dart';

import '../utils/internal_logger.dart';

/// Controls when Flutter starts and stops continuous profiling.
@experimental
enum SentryProfileLifecycle {
  /// Use SentryFlutter.startProfiler and SentryFlutter.stopProfiler.
  manual,

  /// Record while sampled Dart root spans or transactions are active.
  /// Requires tracing and Flutter-managed Cocoa initialization.
  ///
  /// There is no automatic profiling timeout. End inactive spans and finish
  /// transactions, including children when waiting for them. An unfinished
  /// root can keep profiling active for the rest of the session.
  trace,
}

/// Experimental continuous profiling for iOS and macOS.
@experimental
final class SentryProfilingOptions {
  double _sessionSampleRate = 0;

  /// Defaults to manual recording. Trace mode ignores manual controls and
  /// app start profiling when Flutter initializes Cocoa.
  SentryProfileLifecycle lifecycle = SentryProfileLifecycle.manual;

  /// Fraction of foreground sessions eligible for profiling, from 0 to 1.
  ///
  /// Defaults to 0 (disabled). Cocoa makes the sampling decision.
  /// Values outside this range and NaN are ignored.
  double get sessionSampleRate => _sessionSampleRate;
  set sessionSampleRate(double value) {
    if (value.isNaN || value < 0 || value > 1) {
      internalLogger.warning(
        'Ignoring profiling sessionSampleRate $value. Expected a value from 0 to 1.',
      );
      return;
    }
    _sessionSampleRate = value;
  }

  /// Start profiling at launch for sampled sessions in manual mode.
  /// Defaults to false. Ignored in trace mode.
  ///
  /// Cocoa saves the configuration for the next launch. Call
  /// `SentryFlutter.stopProfiler()` when the startup work finishes.
  bool profileAppStarts = false;
}
