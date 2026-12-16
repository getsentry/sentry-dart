import 'dart:async';
import 'dart:ffi';

import 'package:ffi/ffi.dart';
import 'package:meta/meta.dart';

import '../../../sentry_flutter.dart';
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
    _profilingEnabled = profiling.sessionSampleRate > 0;
    if (_profilingEnabled) {
      // ignore: invalid_use_of_internal_member
      options.sdk.addFeature(SentryFeatures.continuousProfiling);
    }
    return initNativeSdk({
      if (_profilingEnabled)
        'profiling': {
          'sessionSampleRate': profiling.sessionSampleRate,
          'profileAppStarts': profiling.profileAppStarts,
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
    if (!_canProfile) {
      // Cocoa may already be recording a manual launch profile scheduled on
      // the previous launch, before Flutter could read the new sample rate.
      await stopProfiler();
      return;
    }
    if (!options.isTracingEnabled()) return;

    // Resolve once so a span can read Cocoa's current ID synchronously.
    final address = await channel.invokeMethod<int>(
      'getProfilerIdGetterAddress',
    );
    if (_closed || address == null || address == 0) return;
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
  }

  @override
  Future<void> close() async {
    _closed = true;
    try {
      // ignore: invalid_use_of_internal_member
      options.profilerIdProvider = null;
      await _profilingSetup;
    } finally {
      await super.close();
    }
  }

  @override
  Future<void> startProfiler() async {
    // Without configureProfiling, Cocoa would start an unsampled profiler.
    if (!_closed && _canProfile) {
      await channel.invokeMethod<void>('startProfiler');
    }
  }

  @override
  Future<void> stopProfiler() async {
    if (!_closed) {
      await channel.invokeMethod<void>('stopProfiler');
    }
  }

  @override
  String? currentThreadId() {
    final thread = _machThreadSelf?.call() ?? 0;
    // 0 is MACH_PORT_NULL, so there is no valid thread port.
    return thread == 0 ? null : thread.toString();
  }

  // Cocoa's profiler and spans record Mach thread ports.
  late final int Function()? _machThreadSelf = _lookupMachThreadSelf();

  static int Function()? _lookupMachThreadSelf() {
    try {
      final process = DynamicLibrary.process();
      final pthreadSelf = process
          .lookupFunction<Pointer<Void> Function(), Pointer<Void> Function()>(
            'pthread_self',
            isLeaf: true,
          );
      final machThread = process
          .lookupFunction<
            Uint32 Function(Pointer<Void>),
            int Function(Pointer<Void>)
          >('pthread_mach_thread_np', isLeaf: true);
      return () => machThread(pthreadSelf());
    } catch (e) {
      internalLogger.warning('Failed to look up the native thread ID: $e');
      return null;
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
