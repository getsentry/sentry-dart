import 'package:meta/meta.dart';

import '../utils/internal_logger.dart';

/// Experimental continuous profiling for iOS, macOS, and Android.
///
/// Android records only on API 35 and later, where the system profiler can
/// sample Dart frames.
@experimental
final class SentryProfilingOptions {
  double _sessionSampleRate = 0;

  /// Fraction of foreground sessions eligible for profiling, from 0 to 1.
  ///
  /// Defaults to 0 (disabled). The native SDK makes the sampling decision.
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

  /// Start profiling at launch for sampled sessions on iOS and macOS.
  /// Defaults to false. Not supported on Android.
  ///
  /// Cocoa saves the configuration for the next launch. Call
  /// `SentryFlutter.stopProfiler()` when the startup work finishes.
  bool profileAppStarts = false;
}
