import 'dart:async';

import 'package:sentry/sentry.dart';

import 'sentry_native_binding.dart';
import '../isolate/isolate_helper.dart';
import '../profiling/profiling_setup.dart';
import '../sentry_flutter_options.dart';
import '../utils/internal_logger.dart';

Integration<SentryFlutterOptions> createSdkIntegration(
  SentryNativeBinding native,
) {
  return NativeSdkIntegration(native);
}

/// Enables Sentry's native SDKs (Android and iOS) with options.
class NativeSdkIntegration implements Integration<SentryFlutterOptions> {
  NativeSdkIntegration(this._native);

  SentryFlutterOptions? _options;
  final SentryNativeBinding _native;
  Future<void>? _closeFuture;
  ProfilingSetup? _profiling;

  @override
  Future<void> call(Hub hub, SentryFlutterOptions options) async {
    _options = options;

    try {
      if (options.autoInitializeNativeSdk) {
        await _native.init(hub);
        options.sdk.addIntegration('nativeSdkIntegration');
      }
      if (_native case final NativeProfilerProvider provider
          when _closeFuture == null && IsolateHelper().isRootIsolate()) {
        final native = provider.createProfiler();
        if (native != null) {
          _profiling = ProfilingSetup(native)..install(options);
        }
      }
    } catch (exception, stackTrace) {
      internalLogger.fatal(
        'nativeSdkIntegration failed to be installed',
        error: exception,
        stackTrace: stackTrace,
      );
      if (_options?.automatedTestMode ?? false) {
        rethrow;
      }
    }
  }

  @override
  Future<void> close() => _closeFuture ??= _closeNative();

  Future<void> _closeNative() async {
    // Android starts its worker even when native SDK initialization is disabled.
    try {
      _profiling?.close();
      await _native.close();
    } catch (exception, stackTrace) {
      internalLogger.fatal(
        'nativeSdkIntegration failed to be closed',
        error: exception,
        stackTrace: stackTrace,
      );
      if (_options?.automatedTestMode ?? false) {
        rethrow;
      }
    }
  }
}
