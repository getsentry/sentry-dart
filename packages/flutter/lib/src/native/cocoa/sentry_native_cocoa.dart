import 'dart:async';
import 'dart:ffi';
import 'dart:ui';

import 'package:ffi/ffi.dart';
import 'package:meta/meta.dart';

import '../../../sentry_flutter.dart';
import '../../bindings/frame_callback_handler.dart';
import '../../replay/replay_config.dart';
import '../../utils/internal_logger.dart';
import '../sentry_native_channel.dart';
import '../sentry_native_binding.dart';
import 'cocoa_replay_recorder.dart';
import 'profile_frame.dart';

@internal
class SentryNativeCocoa extends SentryNativeChannel
    implements SentryNativeProfiler {
  final _frameHandler = DefaultFrameCallbackHandler();
  bool _recordingFrames = false;
  bool _profilingEnabled = false;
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
    if (!_canProfile) return;
    if (await channel.invokeMethod<bool>('enableProfileFrames') == true) {
      _recordingFrames = true;
      _frameHandler.addTimingsCallback(_onTimings);
    }
    if (!options.isTracingEnabled()) return;

    // Resolve once so a span can read Cocoa's current ID synchronously.
    final address = await channel.invokeMethod<int>(
      'getProfilerIdGetterAddress',
    );
    if (address == null || address == 0) return;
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

  Future<void> _onTimings(List<FrameTiming> timings) async {
    final views = PlatformDispatcher.instance.views;
    if (views.isEmpty || !_recordingFrames) return;
    final rate = views.first.display.refreshRate;
    final frames = [for (final timing in timings) ?profileFrame(timing, rate)];
    if (frames.isEmpty) return;
    try {
      await channel.invokeMethod<void>('recordProfileFrames', frames);
    } catch (error, stackTrace) {
      internalLogger.debug(
        'Could not record profile frames',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  @override
  Future<void> close() async {
    try {
      if (_recordingFrames) {
        _recordingFrames = false;
        _frameHandler.removeTimingsCallback(_onTimings);
        await channel.invokeMethod<void>('disableProfileFrames');
      }
    } finally {
      await super.close();
    }
  }

  @override
  Future<void> startProfiler() async {
    // Without configureProfiling, Cocoa would start an unsampled profiler.
    if (_canProfile) {
      await channel.invokeMethod<void>('startProfiler');
    }
  }

  @override
  Future<void> stopProfiler() => channel.invokeMethod<void>('stopProfiler');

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
