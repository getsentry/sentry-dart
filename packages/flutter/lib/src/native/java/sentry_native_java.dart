// ignore_for_file: invalid_use_of_internal_member

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/services.dart' show MethodCall;
import 'package:jni/jni.dart';
import 'package:meta/meta.dart';

import '../../../sentry_flutter.dart';
import '../../replay/replay_config.dart';
import '../../replay/scheduled_recorder_config.dart';
import '../../utils/internal_logger.dart';
import '../native_app_start.dart';
import '../sentry_native_binding.dart';
import '../sentry_native_channel.dart';
import '../utils/data_normalizer.dart';
import '../utils/utf8_json.dart';
import 'android_core_worker.dart';
import 'android_replay_recorder.dart';
import 'binding.dart' as native;

part 'sentry_native_java_init.dart';

@internal
class SentryNativeJava extends SentryNativeChannel
    implements SentryNativeProfiler {
  bool _profilingEnabled = false;
  bool _profilingClosed = false;
  AndroidReplayRecorder? _replayRecorder;
  AndroidCoreWorker? _coreWorker;
  native.ReplayIntegration? _nativeReplay;
  ReplayConfig? _replayConfig;
  Hub? _hub;

  /// Whether `engineDetaching` was handled.
  ///
  /// From then on no replay recorder may be created, see `replayStarted`.
  bool _engineDetaching = false;

  SentryNativeJava(super.options) {
    // Initialize core worker here in the ctor instead of init().
    // Ensures it starts when autoInitializeNativeSdk is enabled and disabled.
    _coreWorker = AndroidCoreWorker.factory(options);
    _coreWorker?.start();
    _listenForEngineDetach();
  }

  void _listenForEngineDetach() {
    try {
      // This binding is created before WidgetsFlutterBindingIntegration runs,
      // and a method call handler needs the services binding.
      options.bindingUtils.ensureInitialized();
      // Not cleared in close(): a re-init creates the next binding, which
      // installs its own handler, before this one is closed.
      channel.setMethodCallHandler(_handleMethodCall);
    } catch (exception, stackTrace) {
      // Without the handler the workers are not closed at engine detach. This
      // log is usually not visible: on a first init the options callback,
      // which enables logging, has not run yet.
      internalLogger.error(
        'Failed to listen for engine detach',
        error: exception,
        stackTrace: stackTrace,
      );
      if (options.automatedTestMode) {
        rethrow;
      }
    }
  }

  Future<void> _handleMethodCall(MethodCall call) async {
    if (call.method != 'engineDetaching') return;
    // Nothing may be awaited before the workers are closed: the Android
    // plugin blocks the platform thread as soon as this call was dispatched,
    // so this isolate gets no further turn before the engine is destroyed.
    final token = call.arguments;
    if (token is! int) {
      internalLogger.error(
        'engineDetaching: expected an int token, got ${token.runtimeType}',
      );
      return;
    }
    _engineDetaching = true;
    final replayRecorder = _replayRecorder;
    _replayRecorder = null;
    // Each worker is closed on its own: one that is skipped because the other
    // failed could still exit after the engine is gone.
    _closeForEngineDetach(
      'replay recorder',
      () => replayRecorder?.closeForEngineDetach(token),
    );
    _closeForEngineDetach(
      'core worker',
      () => _coreWorker?.closeForEngineDetach(token),
    );
  }

  void _closeForEngineDetach(String workerName, void Function() close) {
    try {
      close();
    } catch (exception, stackTrace) {
      internalLogger.error(
        'Failed to close the $workerName for engine detach',
        error: exception,
        stackTrace: stackTrace,
      );
    }
  }

  @override
  bool get supportsReplay => true;

  @override
  SentryId? get replayId => _replayId;
  SentryId? _replayId;

  @override
  String? get proguardUuid => _proguardUuid ??= _readProguardUuid();

  /// Read on use rather than in [init]: the native SDK resolves it at its own
  /// init (from [SentryFlutterOptions.proguardUuid] or the
  /// `sentry-debug-meta.properties` asset), which may happen outside of
  /// [init] when `autoInitializeNativeSdk` is disabled. Cached once found; a
  /// null read is retried, as the native SDK may not have resolved it yet.
  String? _proguardUuid;

  String? _readProguardUuid() {
    native.ScopesAdapter? scopes;
    native.SentryOptions? nativeOptions;
    return tryCatchSync(
      'proguardUuid',
      () {
        scopes = native.ScopesAdapter.instance;
        nativeOptions = scopes?.options;
        return nativeOptions?.proguardUuid?.toDartString(releaseOriginal: true);
      },
      finallyFn: () {
        nativeOptions?.release();
        scopes?.release();
      },
    );
  }

  @visibleForTesting
  AndroidReplayRecorder? get testRecorder => _replayRecorder;

  @visibleForTesting
  set testRecorder(AndroidReplayRecorder? recorder) =>
      _replayRecorder = recorder;

  void _setNativeReplay(native.ReplayIntegration? nativeReplay) {
    _nativeReplay?.release();
    _nativeReplay = nativeReplay;
  }

  /// Cached JNI reference to the native replay integration. Only
  /// [_setNativeReplay] may drop it, which releases the previous reference.
  native.ReplayIntegration? get _replay => _nativeReplay ??=
      native.SentryFlutterPlugin.privateSentryGetReplayIntegration();

  @override
  void init(Hub hub) {
    _hub = hub;
    _profilingEnabled = options.profiling.sessionSampleRate > 0;
    if (_profilingEnabled) {
      options.sdk.addFeature(SentryFeatures.continuousProfiling);
    }
    // Only record the native SDK as initialized if init actually attempted
    // to run - initSentryAndroid can bail out early (e.g. a null
    // application context), and a later close() shouldn't try to tear down
    // a native SDK that was never started.
    nativeSdkAutoInitialized = initSentryAndroid(
      hub: hub,
      options: options,
      owner: this,
    );
  }

  @override
  FutureOr<void> captureEnvelope(Uint8List envelopeData) {
    _coreWorker?.captureEnvelope(envelopeData);
  }

  @override
  FutureOr<void> updateSessionForDroppedEventNonTerminating(bool unhandled) {
    return _coreWorker?.updateSessionForDroppedEventNonTerminating(unhandled);
  }

  @override
  FutureOr<List<DebugImage>?> loadDebugImages(SentryStackTrace stackTrace) =>
      _coreWorker?.loadDebugImages(stackTrace);

  @override
  FutureOr<Map<String, dynamic>?> loadContexts() => _coreWorker?.loadContexts();

  @override
  int? displayRefreshRate() => tryCatchSync('displayRefreshRate', () {
    return native.SentryFlutterPlugin.displayRefreshRate?.toDartInt(
      releaseOriginal: true,
    );
  });

  @override
  NativeAppStart? fetchNativeAppStart() {
    JByteArray? appStartUtf8JsonBytes;

    return tryCatchSync(
      'fetchNativeAppStart',
      () {
        if (!options.enableAutoPerformanceTracing) {
          return null;
        }
        appStartUtf8JsonBytes =
            native.SentryFlutterPlugin.fetchNativeAppStartAsBytes();
        if (appStartUtf8JsonBytes == null) return null;

        final byteRange = appStartUtf8JsonBytes!.getRange(
          0,
          appStartUtf8JsonBytes!.length,
        );
        final bytes = Uint8List.view(
          byteRange.buffer,
          byteRange.offsetInBytes,
          byteRange.length,
        );
        final appStartMap = decodeUtf8JsonMap(bytes);
        return NativeAppStart.fromJson(appStartMap);
      },
      finallyFn: () {
        appStartUtf8JsonBytes?.release();
      },
    );
  }

  @override
  void nativeCrash() {
    native.SentryFlutterPlugin.crash();
  }

  @override
  void pauseAppHangTracking() {
    assert(false, 'pauseAppHangTracking is not supported on Android.');
  }

  @override
  void resumeAppHangTracking() {
    assert(false, 'resumeAppHangTracking is not supported on Android.');
  }

  bool get _canProfile => _profilingEnabled || !options.autoInitializeNativeSdk;

  @override
  Future<void> initProfiling() async {
    if (_profilingClosed || !_canProfile || !options.isTracingEnabled()) {
      return;
    }
    // JNI calls are synchronous, so a span can read the active profiler ID
    // directly when it starts.
    options.profilerIdProvider = _currentProfilerId;
  }

  String? _currentProfilerId() {
    native.ScopesAdapter? scopes;
    native.SentryOptions? nativeOptions;
    native.IContinuousProfiler? profiler;
    native.SentryId? profilerId;
    return tryCatchSync(
      'currentProfilerId',
      () {
        scopes = native.ScopesAdapter.instance;
        nativeOptions = scopes?.options;
        profiler = nativeOptions?.continuousProfiler;
        if (profiler == null || !profiler!.isRunning()) return null;
        profilerId = profiler!.getProfilerId();
        final id = profilerId!.toString$1()?.toDartString(
          releaseOriginal: true,
        );
        return id == null || id == SentryId.empty().toString() ? null : id;
      },
      finallyFn: () {
        profilerId?.release();
        profiler?.release();
        nativeOptions?.release();
        scopes?.release();
      },
    );
  }

  @override
  Future<void> startProfiler() async {
    if (!_profilingClosed && _canProfile) {
      tryCatchSync('startProfiler', native.Sentry.startProfiler);
    }
  }

  @override
  Future<void> stopProfiler() async {
    if (!_profilingClosed) {
      tryCatchSync('stopProfiler', native.Sentry.stopProfiler);
    }
  }

  @override
  Future<void> close() async {
    _profilingClosed = true;
    options.profilerIdProvider = null;
    _replayConfig = null;
    // Start worker shutdown before awaiting replay cleanup.
    final coreWorkerClosed = _coreWorker?.close();
    await _replayRecorder?.stop();
    await coreWorkerClosed;
    _setNativeReplay(null);
    return super.close();
  }

  @override
  FutureOr<void> addBreadcrumb(
    Breadcrumb breadcrumb, {
    Map<String, dynamic>? networkRequestDetail,
    Map<String, dynamic>? networkResponseDetail,
  }) {
    final networkDetail =
        (networkRequestDetail != null || networkResponseDetail != null)
        ? {'request': ?networkRequestDetail, 'response': ?networkResponseDetail}
        : null;
    return _coreWorker?.addBreadcrumb(breadcrumb, networkDetail: networkDetail);
  }

  @override
  FutureOr<void> clearBreadcrumbs() => _coreWorker?.clearBreadcrumbs();

  @override
  FutureOr<void> setUser(SentryUser? user) => _coreWorker?.setUser(user);

  @override
  FutureOr<void> setContexts(String key, value) =>
      _coreWorker?.setContexts(key, value);

  @override
  FutureOr<void> removeContexts(String key) => _coreWorker?.removeContexts(key);

  @override
  void setTag(String key, String value) => tryCatchSync('setTag', () {
    using((arena) {
      final jKey = key.toJString()..releasedBy(arena);
      final jVal = value.toJString()..releasedBy(arena);
      native.Sentry.setTag(jKey, jVal);
    });
  });

  @override
  void removeTag(String key) => tryCatchSync('removeTag', () {
    using((arena) {
      final jKey = key.toJString()..releasedBy(arena);
      native.Sentry.removeTag(jKey);
    });
  });

  @override
  void setExtra(String key, dynamic value) => tryCatchSync('setExtra', () {
    using((arena) {
      final jKey = key.toJString()..releasedBy(arena);
      final jVal = normalize(value).toString().toJString()..releasedBy(arena);

      native.Sentry.setExtra(jKey, jVal);
    });
  });

  @override
  void removeExtra(String key) => tryCatchSync('removeExtra', () {
    using((arena) {
      final jKey = key.toJString()..releasedBy(arena);
      native.Sentry.removeExtra(jKey);
    });
  });

  @override
  SentryId captureReplay() {
    final id = tryCatchSync<SentryId>('captureReplay', () {
      return using((arena) {
        // The passed parameter is `isTerminating`. The returned id is empty when
        // nothing was captured, e.g. when onErrorSampleRate didn't sample.
        final nativeReplayId = _replay?.captureReplay(
          false.toJBoolean()..releasedBy(arena),
        );
        nativeReplayId?.releasedBy(arena);

        JString? jString;
        if (nativeReplayId != null) {
          jString = nativeReplayId.toString$1();
          jString?.releasedBy(arena);
        }

        final result = jString == null
            ? SentryId.empty()
            : SentryId.fromId(jString.toDartString());

        // A rejected error capture does not end the active buffered replay.
        // Keep its lifecycle ID so a later manual flush can promote it.
        if (result != SentryId.empty()) {
          _replayId = result;
        }
        return result;
      });
    });

    return id ?? SentryId.empty();
  }

  @override
  void startReplay() => tryCatchSync('startReplay', () => _replay?.start());

  @override
  void startReplayBuffering() =>
      tryCatchSync('startReplayBuffering', () => _replay?.startBuffering());

  @override
  void pauseReplay() => tryCatchSync('pauseReplay', () => _replay?.pause());

  @override
  void resumeReplay() => tryCatchSync('resumeReplay', () => _replay?.resume());

  @override
  void pauseReplayTouchTracking() => tryCatchSync(
    'pauseReplayTouchTracking',
    () => _replay?.pauseTouchTracking(),
  );

  @override
  void resumeReplayTouchTracking() => tryCatchSync(
    'resumeReplayTouchTracking',
    () => _replay?.resumeTouchTracking(),
  );

  @override
  void stopReplay() {
    try {
      tryCatchSync('stopReplay', () => _replay?.stop());
    } finally {
      // Invalidate queued promotion updates before the native stop callback.
      _replayId = null;
      _hub?.configureScope((scope) => scope.replayId = null);
    }
  }

  @override
  FutureOr<void> flushReplay() async {
    // Wait for native buffer promotion and its Dart scope update.
    await tryCatchAsync<void>('flushReplay', () async {
      final flushed = Completer<void>();
      // Async so a flush completing after a hot restart is dropped instead of
      // calling into the old isolate.
      final listener = native.ReplayFlushListener.implement(
        native.$ReplayFlushListener(
          onFlushed: flushed.complete,
          onFlushed$async: true,
        ),
      );
      try {
        native.SentryFlutterPlugin.privateSentryFlushReplay(listener);
        await flushed.future;
      } finally {
        listener.release();
      }
    });
  }

  @override
  void setReplayConfig(ReplayConfig config) =>
      tryCatchSync('setReplayConfig', () {
        final invalidConfig =
            config.width == 0.0 ||
            config.height == 0.0 ||
            config.windowWidth == 0.0 ||
            config.windowHeight == 0.0;
        if (invalidConfig) {
          internalLogger.error(
            'Replay config is not valid: '
            'width: ${config.width}, '
            'height: ${config.height}, '
            'windowWidth: ${config.windowWidth}, '
            'windowHeight: ${config.windowHeight}',
          );
          return;
        }

        // A new recorder needs configuration even without a widget size change.
        _replayConfig = config;
        _applyReplayConfig();
      });

  void _applyReplayConfig() => tryCatchSync('applyReplayConfig', () {
    final config = _replayConfig;
    // Defer native delivery until replayStarted has created the Dart recorder.
    if (config == null || _replayRecorder == null) return;

    // Since codec block size is 16, so we have to adjust the width and height to it,
    // otherwise the codec might fail to configure on some devices, see
    // https://cs.android.com/android/platform/superproject/+/master:frameworks/base/media/java/android/media/MediaCodecInfo.java;l=1999-2001
    var adjWidth = config.width;
    var adjHeight = config.height;

    // First update the smaller dimension, as changing that will affect the screen ratio more.
    if (adjWidth < adjHeight) {
      final newWidth = adjWidth.adjustReplaySizeToBlockSize();
      final scale = newWidth / adjWidth;
      final newHeight = (adjHeight * scale).adjustReplaySizeToBlockSize();
      adjWidth = newWidth;
      adjHeight = newHeight;
    } else {
      final newHeight = adjHeight.adjustReplaySizeToBlockSize();
      final scale = newHeight / adjHeight;
      final newWidth = (adjWidth * scale).adjustReplaySizeToBlockSize();
      adjHeight = newHeight;
      adjWidth = newWidth;
    }

    using((arena) {
      final replayConfig = native.ScreenshotRecorderConfig(
        adjWidth.round(),
        adjHeight.round(),
        adjWidth / config.windowWidth,
        adjHeight / config.windowHeight,
        config.frameRate,
        0, // bitRate is currently not used
      )..releasedBy(arena);

      _replay?.onConfigurationChanged(replayConfig);
    });
  });

  @override
  bool get supportsTraceSync => true;

  @override
  void setTrace(SentryId traceId, SpanId spanId) {
    tryCatchSync('setTrace', () {
      using((arena) {
        final jTraceId = traceId.toString().toJString()..releasedBy(arena);
        final jSpanId = spanId.toString().toJString()..releasedBy(arena);
        // The two double parameters are sampleRate and sampleRand.
        // We pass null for them because we don't need to support sampleRate and sampleRand.
        // sampleRate and sampleRand are only used by native for baggage headers
        // on outgoing HTTP requests. Since HTTP requests in Flutter go through
        // Dart, the Dart-side propagation context handles baggage already.
        // When there is a use case for sampleRate and sampleRand, we can add support for them.
        native.InternalSentrySdk.setTrace(jTraceId, jSpanId, null, null);
      });
    });
  }

  @override
  void registerTraceId(SentryId traceId) {
    if (traceId == SentryId.empty()) {
      return;
    }

    tryCatchSync('registerTraceId', () {
      using((arena) {
        final jTraceId = traceId.toString().toJString()..releasedBy(arena);
        final sentryId = native.SentryId.new$2(jTraceId)..releasedBy(arena);
        _replay?.registerTraceId(sentryId);
      });
    });
  }

  @override
  void registerSegmentName(String segmentName) {
    if (segmentName.isEmpty) {
      return;
    }

    tryCatchSync('registerSegmentName', () {
      using((arena) {
        final jSegmentName = segmentName.toJString()..releasedBy(arena);
        _replay?.registerSegmentName(jSegmentName);
      });
    });
  }
}

// Direct JNI conversion is fine for primitives. Use the Map/List conversion
// branches below only for small, known-shape payloads. Arbitrary,
// user-controlled, or potentially large maps/lists should cross JNI as UTF-8
// JSON bytes and be deserialized on the Java/Kotlin side to avoid per-entry JNI
// calls and local reference churn.
@visibleForTesting
JObject dartToJObject(Object? value) => switch (value) {
  String s => s.toJString(),
  bool b => b.toJBoolean(),
  int i => i.toJLong(),
  double d => d.toJDouble(),
  List<dynamic> l => dartToJList(l),
  Map<String, dynamic> m => dartToJMap(m),
  _ => value.toString().toJString(),
};

@visibleForTesting
JList<JObject?> dartToJList(List<dynamic> values) {
  final jList = JArrayList<JObject>();
  for (final v in values.nonNulls) {
    final j = dartToJObject(v);
    jList.add(j);
    j.release();
  }
  return jList;
}

@visibleForTesting
JList<JString?> dartToJStringList(List<String> values) {
  final jList = JArrayList<JString>();
  for (final v in values) {
    final j = v.toJString();
    jList.add(j);
    j.release();
  }
  return jList;
}

@visibleForTesting
JMap<JString?, JObject?> dartToJMap(Map<String, dynamic> json) {
  final jMap = JHashMap<JString, JObject>();
  for (final entry in json.entries.where((e) => e.value != null)) {
    final jk = entry.key.toJString();
    final jv = dartToJObject(entry.value);
    jMap.put(jk, jv);
    jk.release();
    jv.release();
  }
  return jMap;
}

const _videoBlockSize = 16;

@visibleForTesting
extension ReplaySizeAdjustment on double {
  double adjustReplaySizeToBlockSize() {
    final remainder = this % _videoBlockSize;
    if (remainder <= _videoBlockSize / 2) {
      return this - remainder;
    } else {
      return this + (_videoBlockSize - remainder);
    }
  }
}
