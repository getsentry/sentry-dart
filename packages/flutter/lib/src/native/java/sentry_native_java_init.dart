part of 'sentry_native_java.dart';

@internal
const androidSdkName = 'sentry.java.android.flutter';

@internal
const nativeSdkName = 'sentry.native.android.flutter';

/// Initializes the Sentry Android SDK. Returns whether native init was
/// actually attempted - false if it bailed out early (e.g. a null
/// application context), so the caller doesn't record the native SDK as
/// initialized when it isn't.
bool initSentryAndroid({
  required Hub hub,
  required SentryFlutterOptions options,
  required SentryNativeJava owner,
}) {
  final replayCallbacks = createReplayRecorderCallbacks(
    options: options,
    hub: hub,
    owner: owner,
  );

  final beforeSendReplayCallback = createBeforeSendReplayCallback(options);

  return using((arena) {
    final context = native.SentryFlutterPlugin.applicationContext
      ?..releasedBy(arena);
    if (context == null) {
      internalLogger.error(
        'Failed to initialize Sentry Android, application context is null.',
      );
      return false;
    }

    final optionsConfiguration = native.Sentry$OptionsConfiguration.implement(
      native.$Sentry$OptionsConfiguration<native.SentryAndroidOptions>(
        configure: (native.SentryAndroidOptions? androidOptions) {
          if (androidOptions == null) return;

          configureAndroidOptions(
            androidOptions: androidOptions,
            options: options,
            beforeSendReplay: beforeSendReplayCallback,
          );
          // After the Dart options, so an explicit proguardUuid wins.
          owner.tryCatchSync('setupProguardUuid', () {
            native.SentryFlutterPlugin.setupProguardUuid(androidOptions);
          });

          replayCallbacks.use((cb) {
            native.SentryFlutterPlugin.setupReplay(androidOptions, cb);
          });
        },
      ),
    );

    optionsConfiguration.use((cb) {
      native.SentryAndroid.init$2(context, cb);
    });
    return true;
  });
}

/// Builds the beforeSendReplay callback to override rrweb masking options
/// using Dart-layer privacy configuration.
native.SentryOptions$BeforeSendReplayCallback createBeforeSendReplayCallback(
  SentryFlutterOptions options,
) {
  return native.SentryOptions$BeforeSendReplayCallback.implement(
    native.$SentryOptions$BeforeSendReplayCallback(
      execute: (sentryReplayEvent, hint) {
        try {
          // sentry-java adds the options event to segment 0 only.
          if (sentryReplayEvent.segmentId != 0) return sentryReplayEvent;
          using((arena) {
            final replayRecording = hint.replayRecording?..releasedBy(arena);
            final optionsEvent = replayRecording?.payload?.use(
              _findOptionsEvent,
            )?..releasedBy(arena);
            if (optionsEvent != null) {
              final payload = optionsEvent.optionsPayload..releasedBy(arena);
              // jni 1.0.0 exposes Dart `Map` semantics via `asDart()`; the
              // `JMap` extension type no longer has `keys`/`addAll` directly.
              final payloadMap = payload.asDart();

              final keysToRemove = <JString>[];
              for (final key in payloadMap.keys) {
                key?.releasedBy(arena);
                if (key?.toDartString().contains('mask') ?? false) {
                  keysToRemove.add(key!);
                }
              }

              for (final key in keysToRemove) {
                payloadMap.remove(key)?.releasedBy(arena);
              }

              final jMap = dartToJMap(options.privacy.toJson())
                ..releasedBy(arena);
              payloadMap.addAll(jMap.asDart());
            }
          });
          return sentryReplayEvent;
        } finally {
          hint.release();
        }
      },
    ),
  );
}

/// Returns the rrweb options event of a replay recording, or null.
///
/// sentry-java sorts the segment's events by timestamp, so the options event
/// is not the first one; the meta and video events come before it.
native.RRWebOptionsEvent? _findOptionsEvent(JList<native.RRWebEvent?> payload) {
  // Indexed access avoids allocating a Java iterator.
  final size = payload.size();
  for (var i = 0; i < size; i++) {
    final event = payload.get(i);
    if (event == null) continue;
    if (event.isA(native.RRWebOptionsEvent.type)) {
      return event.as(native.RRWebOptionsEvent.type, releaseOriginal: true);
    }
    event.release();
  }
  return null;
}

/// Builds replay recorder callbacks that bridge between native replay lifecycle
/// and the Dart-side recorder instance.
native.ReplayRecorderCallbacks? createReplayRecorderCallbacks({
  required SentryFlutterOptions options,
  required Hub hub,
  required SentryNativeJava owner,
}) {
  return native.ReplayRecorderCallbacks.implement(
    native.$ReplayRecorderCallbacks(
      replayStarted: (JString replayIdString, bool replayIsBuffering) async {
        // The engine is going away. A recorder created now would not know the
        // detach token, so its worker could exit after the engine is gone.
        if (owner._engineDetaching) {
          replayIdString.release();
          return;
        }
        final replayId = SentryId.fromId(
          replayIdString.toDartString(releaseOriginal: true),
        );

        owner._replayId = replayId;
        hub.configureScope((s) {
          // ignore: invalid_use_of_internal_member
          s.replayId = !replayIsBuffering ? replayId : null;
        });
        owner._setNativeReplay(
          native.SentryFlutterPlugin.privateSentryGetReplayIntegration(),
        );
        owner._replayRecorder = AndroidReplayRecorder.factory(options);
        owner._applyReplayConfig();
        await owner._replayRecorder!.start();
      },
      replayStateChanged: (JString replayIdString, bool replayIsBuffering) {
        final replayId = SentryId.fromId(
          replayIdString.toDartString(releaseOriginal: true),
        );
        if (replayId == SentryId.empty() || owner._replayId != replayId) {
          return;
        }
        hub.configureScope((s) {
          // ignore: invalid_use_of_internal_member
          s.replayId = !replayIsBuffering ? replayId : null;
        });
      },
      replayResumed: () async {
        await owner._replayRecorder?.resume();
      },
      replayPaused: () async {
        await owner._replayRecorder?.pause();
      },
      replayStopped: () async {
        owner._replayId = null;
        hub.configureScope((s) {
          // ignore: invalid_use_of_internal_member
          s.replayId = null;
        });

        final future = owner._replayRecorder?.stop();
        owner._replayRecorder = null;
        await future;
        owner._setNativeReplay(null);
      },
      replayReset: () {
        // ignored
      },
      replayConfigChanged: (int width, int height, int frameRate) async {
        final config = ScheduledScreenshotRecorderConfig(
          width: width.toDouble(),
          height: height.toDouble(),
          frameRate: frameRate,
        );

        await owner._replayRecorder?.onConfigurationChanged(config);
      },
    ),
  );
}

/// Maps Dart-layer options into `SentryAndroidOptions`, including base SDK
/// configuration and Replay-specific settings.
void configureAndroidOptions({
  required native.SentryAndroidOptions androidOptions,
  required SentryFlutterOptions options,
  required native.SentryOptions$BeforeSendReplayCallback beforeSendReplay,
}) {
  using((arena) {
    androidOptions.dsn = options.dsn?.toJString()?..releasedBy(arena);
    androidOptions.sampleRate = options.sampleRate?.toJDouble()
      ?..releasedBy(arena);
    androidOptions.debug = options.debug;
    androidOptions.environment = options.environment?.toJString()
      ?..releasedBy(arena);
    // `release` collides with JObject.release(); JNIgen names the setter
    // `release$1`.
    androidOptions.release$1 = options.release?.toJString()?..releasedBy(arena);
    androidOptions.dist = options.dist?.toJString()?..releasedBy(arena);
    androidOptions.enableAutoSessionTracking =
        options.enableAutoSessionTracking;
    androidOptions.sessionTrackingIntervalMillis =
        options.autoSessionTrackingInterval.inMilliseconds;
    androidOptions.anrTimeoutIntervalMillis =
        options.anrTimeoutInterval.inMilliseconds;
    androidOptions.anrEnabled = options.anrEnabled;
    androidOptions.tombstoneEnabled = options.enableTombstone;
    androidOptions.attachThreads = options.attachThreads;
    androidOptions.attachStacktrace = options.attachStacktrace;

    final enableNativeBreadcrumbs = options.enableAutoNativeBreadcrumbs;
    androidOptions.enableActivityLifecycleBreadcrumbs = enableNativeBreadcrumbs;
    androidOptions.enableAppLifecycleBreadcrumbs = enableNativeBreadcrumbs;
    androidOptions.enableSystemEventBreadcrumbs = enableNativeBreadcrumbs;
    androidOptions.enableAppComponentBreadcrumbs = enableNativeBreadcrumbs;
    androidOptions.enableUserInteractionBreadcrumbs = enableNativeBreadcrumbs;

    androidOptions.maxBreadcrumbs = options.maxBreadcrumbs;
    final maxCacheItems = options.maxCacheItems;
    if (maxCacheItems != null) {
      androidOptions.maxCacheItems = maxCacheItems;
    }
    if (options.debug) {
      final levelName = options.diagnosticLevel.name.toUpperCase().toJString()
        ..releasedBy(arena);
      final androidLevel = native.SentryLevel.valueOf(levelName)
        ?..releasedBy(arena);
      if (androidLevel != null) {
        androidOptions.diagnosticLevel = androidLevel;
      }
    }
    androidOptions.sendDefaultPii = options.sendDefaultPii;
    androidOptions.enableScopeSync = options.enableNdkScopeSync;
    // When trace sync is enabled, Dart is the source of truth for propagation
    // context and pushes it to native via setTrace. Disable native auto
    // generation so it doesn't overwrite the Dart-provided trace ID.
    if (options.enableNativeTraceSync) {
      androidOptions.enableAutoTraceIdGeneration = false;
    }
    androidOptions.proguardUuid = options.proguardUuid?.toJString()
      ?..releasedBy(arena);
    androidOptions.enableSpotlight = options.spotlight.enabled;
    androidOptions.spotlightConnectionUrl = options.spotlight.url?.toJString()
      ?..releasedBy(arena);

    if (!options.enableNativeCrashHandling) {
      androidOptions.enableUncaughtExceptionHandler = false;
      androidOptions.anrEnabled = false;
    }

    androidOptions.sendClientReports = options.sendClientReports;
    androidOptions.maxAttachmentSize = options.maxAttachmentSize;
    androidOptions.strictTraceContinuation = options.strictTraceContinuation;
    androidOptions.orgId =
        // ignore: invalid_use_of_internal_member
        options.effectiveOrgId?.toJString()?..releasedBy(arena);
    androidOptions.connectionTimeoutMillis =
        options.connectionTimeout.inMilliseconds;
    androidOptions.readTimeoutMillis = options.readTimeout.inMilliseconds;

    final logs = androidOptions.logs..releasedBy(arena);
    logs.enabled = true;
    final metrics = androidOptions.metrics..releasedBy(arena);
    metrics.enabled = true;

    final sentryProxy = native.SentryOptions$Proxy()..releasedBy(arena);
    sentryProxy.host = options.proxy?.host?.toJString()?..releasedBy(arena);
    sentryProxy.port = options.proxy?.port?.toString().toJString()
      ?..releasedBy(arena);
    sentryProxy.user = options.proxy?.user?.toJString()?..releasedBy(arena);
    sentryProxy.pass = options.proxy?.pass?.toJString()?..releasedBy(arena);
    final type = options.proxy?.type.name.toUpperCase().toJString()
      ?..releasedBy(arena);
    if (type != null) {
      // `type` collides with the static JObjType accessor; the setter is
      // generated as `type$1`.
      sentryProxy.type$1 = native.Proxy$Type.valueOf(type)?..releasedBy(arena);
    }
    androidOptions.proxy = sentryProxy;

    native.SdkVersion? sdkVersion = androidOptions.sdkVersion
      ?..releasedBy(arena);
    final versionName = native.BuildConfig.VERSION_NAME!..releasedBy(arena);
    final versionNameString = versionName.toDartString();
    if (sdkVersion == null) {
      sdkVersion = native.SdkVersion(
        androidSdkName.toJString()..releasedBy(arena),
        versionName,
      )..releasedBy(arena);
    } else {
      sdkVersion.name = androidSdkName.toJString()..releasedBy(arena);
    }
    androidOptions.sentryClientName =
        '$androidSdkName/$versionNameString'.toJString()..releasedBy(arena);
    androidOptions.nativeSdkName = nativeSdkName.toJString()..releasedBy(arena);
    for (final integration in options.sdk.integrations) {
      sdkVersion.addIntegration(integration.toJString()..releasedBy(arena));
    }
    for (final package in options.sdk.packages) {
      sdkVersion.addPackage(
        package.name.toJString()..releasedBy(arena),
        package.version.toJString()..releasedBy(arena),
      );
    }

    native.SentryFlutterPlugin.setupBeforeSend(androidOptions);

    final sessionReplay = androidOptions.sessionReplay..releasedBy(arena);
    switch (options.replay.quality) {
      case SentryReplayQuality.low:
        sessionReplay.quality =
            native.SentryReplayOptions$SentryReplayQuality.LOW
              ..releasedBy(arena);
        break;
      case SentryReplayQuality.high:
        sessionReplay.quality =
            native.SentryReplayOptions$SentryReplayQuality.HIGH
              ..releasedBy(arena);
        break;
      default:
        sessionReplay.quality =
            native.SentryReplayOptions$SentryReplayQuality.MEDIUM
              ..releasedBy(arena);
    }
    sessionReplay.sessionSampleRate =
        options.replay.sessionSampleRate?.toJDouble()?..releasedBy(arena);
    sessionReplay.onErrorSampleRate =
        options.replay.onErrorSampleRate?.toJDouble()?..releasedBy(arena);

    if (options.replay.networkDetailAllowUrls.isNotEmpty) {
      sessionReplay.networkDetailAllowUrls = dartToJStringList(
        options.replay.networkDetailAllowUrls,
      )..releasedBy(arena);
      sessionReplay.networkDetailDenyUrls = dartToJStringList(
        options.replay.networkDetailDenyUrls,
      )..releasedBy(arena);
      // Custom header names and bodies may contain PII, so they mirror the
      // sendDefaultPii gate used on the Dart side.
      final extraHeaders = options.sendDefaultPii;
      sessionReplay.networkRequestHeaders = dartToJStringList(
        extraHeaders ? options.replay.networkRequestHeaders : const [],
      )..releasedBy(arena);
      sessionReplay.networkResponseHeaders = dartToJStringList(
        extraHeaders ? options.replay.networkResponseHeaders : const [],
      )..releasedBy(arena);
      sessionReplay.networkCaptureBodies =
          options.replay.networkCaptureBodies && options.sendDefaultPii;
    }

    sessionReplay.trackConfiguration = false;
    beforeSendReplay.use((cb) {
      androidOptions.beforeSendReplay = cb;
    });
    // Replays are recorded by the Flutter SDK, so attribute them to it
    // rather than to the Android SDK, as iOS and Web do.
    sessionReplay.sdkVersion = native.SdkVersion(
      options.sdk.name.toJString()..releasedBy(arena),
      options.sdk.version.toJString()..releasedBy(arena),
    )..releasedBy(arena);
  });
}
