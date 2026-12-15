import 'dart:async';
import 'dart:ffi';

import 'package:ffi/ffi.dart';
import 'package:meta/meta.dart';

import '../../../sentry_flutter.dart';
import '../../isolate/isolate_helper.dart';
import '../../profiling/trace_profiler.dart';
import '../../replay/replay_config.dart';
import '../../utils/internal_logger.dart';
import '../sentry_native_channel.dart';
import '../sentry_native_binding.dart';
import 'cocoa_replay_recorder.dart';

@internal
class SentryNativeCocoa extends SentryNativeChannel
    implements SentryNativeProfiler {
  Future<void>? _profilingSetup;
  bool _profilingEnabled = false;
  bool _traceMode = false;
  TraceProfiler? _traceProfiler;
  bool _closed = false;
  CocoaReplayRecorder? _replayRecorder;
  SentryId? _replayId;
  int _replayGeneration = 0;
  Hub? _hub;

  SentryNativeCocoa(super.options);

  @override
  bool get supportsReplay => options.platform.isIOS;

  @override
  SentryId? get replayId => _replayId;

  @override
  Future<void> init(Hub hub) async {
    _hub = hub;
    if (supportsReplay) {
      channel.setMethodCallHandler((call) async {
        switch (call.method) {
          case 'captureReplayScreenshot':
            _replayRecorder ??= CocoaReplayRecorder(options);

            final replayIdArg = call.arguments['replayId'];
            final replayIsBuffering =
                call.arguments['replayIsBuffering'] as bool? ?? false;

            final replayId = replayIdArg == null
                ? null
                : SentryId.fromId(replayIdArg as String);

            _replayId = replayId;
            final scopeReplayId = replayIsBuffering ? null : replayId;
            // ignore: invalid_use_of_internal_member
            if (hub.scope.replayId != scopeReplayId) {
              hub.configureScope((s) {
                // ignore: invalid_use_of_internal_member
                s.replayId = scopeReplayId;
              });
            }

            return _replayRecorder!.captureScreenshot();
          default:
            throw UnimplementedError('Method ${call.method} not implemented');
        }
      });
    }

    final profiling = options.profiling;
    // Cocoa stays manual. Its native trace lifecycle cannot see Dart roots.
    _traceMode = profiling.lifecycle == SentryProfileLifecycle.trace;
    _profilingEnabled = profiling.sessionSampleRate > 0;
    if (_profilingEnabled) {
      // ignore: invalid_use_of_internal_member
      options.sdk.addFeature(SentryFeatures.continuousProfiling);
    }
    return initNativeSdk({
      if (_profilingEnabled)
        'profiling': {
          'sessionSampleRate': profiling.sessionSampleRate,
          'profileAppStarts': !_traceMode && profiling.profileAppStarts,
        },
    });
  }

  bool get _canProfile => _profilingEnabled || !options.autoInitializeNativeSdk;

  @override
  Future<void> initProfiling() async {
    if (_closed) return;
    await (_profilingSetup ??= _initProfiling());
  }

  Future<void> _initProfiling() async {
    if (_traceMode) return _initTraceProfiling();
    if (!_canProfile) {
      // Cocoa may already be recording a manual launch profile scheduled on
      // the previous launch, before Flutter could read the new sample rate.
      await stopProfiler();
      return;
    }
    if (options.isTracingEnabled()) await _linkProfilerIds();
  }

  Future<void> _initTraceProfiling() async {
    // Only the Flutter root isolate owns the process-wide Cocoa profiler.
    // FFI runs on the calling thread, which need not be the platform thread.
    if (!IsolateHelper().isRootIsolate()) return;
    if (!options.isTracingEnabled()) {
      internalLogger.warning(
        'Trace profiling requires tracesSampleRate or tracesSampler.',
      );
    }
    if (options.profiling.profileAppStarts) {
      internalLogger.warning('Trace profiling ignores profileAppStarts.');
    }
    // Dart roots own start and stop, so end any launch profile Cocoa began.
    await channel.invokeMethod<void>('stopProfiler');
    if (!_canProfile || _closed || !options.isTracingEnabled()) return;
    if (!await _linkProfilerIds()) return;

    final controls = await channel.invokeMapMethod<String, int>(
      'getProfilerControlAddresses',
    );
    if (_closed) return;
    if (controls case {
      'start': final start,
      'stop': final stop,
    } when start != 0 && stop != 0) {
      final profiler = TraceProfiler(
        start: _profilerControl(start),
        stop: _profilerControl(stop),
      );
      _traceProfiler = profiler;
      // ignore: invalid_use_of_internal_member
      options.startProfileRoot = profiler.startRoot;
    }
  }

  /// Returns whether spans can now read Cocoa's profiler ID.
  Future<bool> _linkProfilerIds() async {
    // Resolve once so a span can read Cocoa's current ID synchronously.
    final address = await channel.invokeMethod<int>(
      'getProfilerIdGetterAddress',
    );
    if (_closed || address == null || address == 0) return false;
    final copyId =
        Pointer<NativeFunction<Pointer<Utf8> Function()>>.fromAddress(
          address,
        ).asFunction<Pointer<Utf8> Function()>();
    // ignore: invalid_use_of_internal_member
    options.profilerIdProvider = () {
      final id = copyId();
      if (id == nullptr) return null;
      try {
        return id.toDartString();
      } finally {
        malloc.free(id);
      }
    };
    return true;
  }

  static void Function() _profilerControl(int address) =>
      Pointer<NativeFunction<Void Function()>>.fromAddress(
        address,
      ).asFunction<void Function()>();

  @override
  Future<void> close() async {
    _closed = true;
    try {
      // ignore: invalid_use_of_internal_member
      options.profilerIdProvider = null;
      // ignore: invalid_use_of_internal_member
      options.startProfileRoot = null;
      _traceProfiler?.close();
      _traceProfiler = null;
      await _profilingSetup;
    } finally {
      await super.close();
    }
  }

  @override
  Future<void> startProfiler() async {
    // Without configureProfiling, Cocoa would start an unsampled profiler.
    if (!_closed && !_traceMode && _canProfile) {
      await channel.invokeMethod<void>('startProfiler');
    }
  }

  @override
  Future<void> stopProfiler() async {
    if (!_closed && !_traceMode) {
      await channel.invokeMethod<void>('stopProfiler');
    }
  }

  @override
  FutureOr<SentryId> captureReplay() async {
    final replayId = await super.captureReplay();
    _replayId = replayId;
    return replayId;
  }

  @override
  Future<void> flushReplay() async {
    final generation = _replayGeneration;
    final value = await channel.invokeMethod<String>('flushReplay');
    // A stop invalidates promotion responses that are already in flight.
    if (generation != _replayGeneration) return;
    final replayId = value == null ? null : SentryId.fromId(value);
    _replayId = replayId == const SentryId.empty() ? null : replayId;
    // Synchronize promotion before returning, without waiting for a screenshot.
    await _hub?.configureScope((s) {
      // ignore: invalid_use_of_internal_member
      s.replayId = _replayId;
    });
  }

  @override
  Future<void> stopReplay() async {
    _replayGeneration++;
    try {
      await super.stopReplay();
    } finally {
      // iOS reports replay IDs only through the screenshot provider, which goes
      // quiet once recording stops. Android has `replayStopped` for this.
      _replayId = null;
      _hub?.configureScope((s) {
        // ignore: invalid_use_of_internal_member
        s.replayId = null;
      });
    }
  }

  @override
  FutureOr<void> setReplayConfig(ReplayConfig config) {
    // Note: unused on iOS.
  }
}
