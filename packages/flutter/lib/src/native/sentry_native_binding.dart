import 'dart:async';
import 'dart:typed_data';

import 'package:meta/meta.dart';

import '../../sentry_flutter.dart';
import '../replay/replay_config.dart';
import 'native_app_start.dart';

/// Implemented by native bindings that support manual continuous profiling.
@internal
abstract interface class SentryNativeProfiler {
  Future<void> initProfiling();
  Future<void> startProfiler();
  Future<void> stopProfiler();
}

/// Provide typed methods to access native layer.
@internal
abstract class SentryNativeBinding {
  FutureOr<void> init(Hub hub);

  FutureOr<void> close();

  FutureOr<NativeAppStart?> fetchNativeAppStart();

  bool get supportsCaptureEnvelope;

  FutureOr<void> captureEnvelope(Uint8List envelopeData);

  FutureOr<void> updateSessionForDroppedEventNonTerminating(bool unhandled);

  FutureOr<void> captureStructuredEnvelope(SentryEnvelope envelope);

  FutureOr<void> setUser(SentryUser? user);

  /// Adds [breadcrumb] to native Scope.
  ///
  /// If [breadcrumb] carries Session Replay's captured HTTP request/response
  /// detail, pass it via [networkRequestDetail]/[networkResponseDetail] so
  /// the native SDK can enrich a replay recording with it. This never
  /// touches native `Scope` directly, so it can't end up on native-captured
  /// events. Currently Android-only; other platforms ignore these
  /// parameters.
  FutureOr<void> addBreadcrumb(
    Breadcrumb breadcrumb, {
    Map<String, dynamic>? networkRequestDetail,
    Map<String, dynamic>? networkResponseDetail,
  });

  FutureOr<void> clearBreadcrumbs();

  bool get supportsLoadContexts;

  FutureOr<Map<String, dynamic>?> loadContexts();

  FutureOr<void> setContexts(String key, dynamic value);

  FutureOr<void> removeContexts(String key);

  FutureOr<void> setExtra(String key, dynamic value);

  FutureOr<void> removeExtra(String key);

  FutureOr<void> setTag(String key, String value);

  FutureOr<void> removeTag(String key);

  FutureOr<int?> displayRefreshRate();

  FutureOr<List<DebugImage>?> loadDebugImages(SentryStackTrace stackTrace);

  /// The ProGuard mapping UUIDs of the app, the one the native SDK attaches
  /// to its own events first. An app can have more than one R8 map ID.
  /// Only available on Android.
  List<String> get proguardUuids;

  /// The IDs of the app's Java/Kotlin source bundles, which the native SDK
  /// attaches to its own events as `jvm` debug images. Only available on
  /// Android.
  List<String> get bundleIds;

  FutureOr<void> pauseAppHangTracking();

  FutureOr<void> resumeAppHangTracking();

  FutureOr<void> nativeCrash();

  bool get supportsReplay;

  SentryId? get replayId;

  /// Whether the replay with [replayId] is buffering rather than recording a
  /// session.
  ///
  /// Bindings that can ask their replay SDK directly (web, via the JS
  /// Replay's recording mode) return `true` or `false`. Bindings that can't
  /// return `null`; callers then infer buffering from the scope: native
  /// layers put the replay ID on the scope only while recording a session,
  /// so a scope without a replay ID means the replay is buffering.
  bool? get isReplayBuffering;

  FutureOr<void> setReplayConfig(ReplayConfig config);

  FutureOr<SentryId> captureReplay();

  FutureOr<void> startReplay();

  FutureOr<void> startReplayBuffering();

  FutureOr<void> pauseReplay();

  FutureOr<void> resumeReplay();

  FutureOr<void> pauseReplayTouchTracking();

  FutureOr<void> resumeReplayTouchTracking();

  FutureOr<void> stopReplay();

  FutureOr<void> flushReplay();

  /// Starts a new session.
  ///
  /// Note: This is used on web platforms. Android and iOS handle sessions
  /// automatically through their respective native SDKs.
  /// Windows and Linux currently don't support sessions.
  ///
  /// @param ignoreDurations If true, the session will ignore the configured session duration
  FutureOr<void> startSession({bool ignoreDuration = false});

  /// Gets the current active session.
  ///
  /// Note: This is used on web platforms and returns null on non-web.
  FutureOr<Map<dynamic, dynamic>?> getSession();

  /// Updates the current session with the provided status and/or error count.
  ///
  /// Note: This is used on web platforms and is a no-op on non-web.
  FutureOr<void> updateSession({int? errors, String? status});

  /// Sends the current session immediately.
  ///
  /// NNote: This is used on web platforms and is a no-op on non-web.
  FutureOr<void> captureSession();

  /// Whether the native SDK supports syncing the trace.
  bool get supportsTraceSync;

  /// Sets the trace context on the native SDK scope.
  FutureOr<void> setTrace(SentryId traceId, SpanId spanId);

  /// Registers the active Dart trace ID with native replay.
  FutureOr<void> registerTraceId(SentryId traceId);

  /// Registers a segment name with native replay for the current replay segment.
  FutureOr<void> registerSegmentName(String segmentName);
}
