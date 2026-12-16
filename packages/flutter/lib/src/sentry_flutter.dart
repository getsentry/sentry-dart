// ignore_for_file: invalid_use_of_internal_member, experimental_member_use

import 'dart:async';
import 'dart:ui';

import 'package:flutter/widgets.dart';
import 'package:meta/meta.dart';

import '../sentry_flutter.dart';
import 'exception/android_platform_exception_event_processor.dart';
import 'enrichment/flutter_enricher_event_processor.dart';
import 'exception/flutter_exception_event_processor.dart';
import 'exception/platform_exception_event_processor.dart';
import 'screenshot/screenshot_event_processor.dart';
import 'url_filter/url_filter_event_processor.dart';
import 'enrichment/widget_event_processor.dart';
import 'transport/file_system_transport.dart';
import 'exception/flutter_exception_type_identifier.dart';
import 'bindings/frame_callback_handler.dart';
import 'app_start/generic_app_start_integration.dart';
import 'app_start/standalone/app_start_trace.dart';
import 'app_start/standalone/standalone_app_start_handler.dart';
import 'app_start/standalone/standalone_app_start_integration.dart';
import 'connectivity/connectivity_integration.dart';
import 'enrichment/flutter_framework_feature_flag_integration.dart';
import 'frames_tracking/frames_tracking_integration.dart';
import 'integrations.dart';
import 'sessions/native_session_integration.dart';
import 'replay/replay_telemetry_integration.dart';
import 'screenshot/screenshot_integration.dart';
import 'native/native_trace_sync_integration.dart';
import 'enrichment/thread_info_integration.dart';
import 'sessions/web_session_integration.dart';
import 'native/factory.dart';
import 'native/native_scope_observer.dart';
import 'native/sentry_native_binding.dart';
import 'replay/replay_integration.dart';
import 'replay/network_details_capture.dart';
import 'replay/replay_api.dart';
import 'screen_capture/screenshot_support.dart';
import 'utils/internal_logger.dart';
import 'bindings/platform_dispatcher_wrapper.dart';
import 'version.dart';
import 'view_hierarchy/view_hierarchy_integration.dart';
import 'web/javascript_transport.dart';

/// Configuration options callback
typedef FlutterOptionsConfiguration =
    FutureOr<void> Function(SentryFlutterOptions);

/// Sentry Flutter SDK main entry point
mixin SentryFlutter {
  /// Represents the time when the Sentry init set up has started.
  @internal
  static DateTime? sentrySetupStartTime;

  /// Initializes the Sentry Flutter SDK.
  ///
  /// Unlike [Sentry.init], this method creates the Flutter default integrations.
  ///
  /// [optionsConfiguration] is a callback that allows you to configure the Sentry
  /// options. The [SentryFlutterOptions] should not be adjusted anywhere else than
  /// during [init], so that's why they're not directly exposed outside of this method.
  ///
  /// You can use the static members of [Sentry] from within other packages without the
  /// need of initializing it in the package; as long as they have been already properly
  /// initialized in the application package.
  // coverage:ignore-start
  static Future<void> init(
    FlutterOptionsConfiguration optionsConfiguration, {
    AppRunner? appRunner,
    @internal SentryFlutterOptions? options,
  }) async {
    SentryScreenshotWidget.reset();
    options ??= SentryFlutterOptions();

    sentrySetupStartTime ??= options.clock();

    if (options.platform.supportsNativeIntegration) {
      _native = createBinding(options);
    }

    final wrapper = PlatformDispatcherWrapper(PlatformDispatcher.instance);
    options.isMultiViewApp = wrapper.isMultiViewEnabled(options);

    // Flutter Web doesn't capture [Future] errors if using [PlatformDispatcher.onError] and not
    // the [runZonedGuarded].
    // likely due to https://github.com/flutter/flutter/issues/100277
    final isOnErrorSupported = !options.platform.isWeb;

    final bool isRootZone = options.runtimeChecker.isRootZone;

    // If onError is not supported and no custom zone exists, use runZonedGuarded to capture errors.
    final bool useRunZonedGuarded = !isOnErrorSupported && isRootZone;

    RunZonedGuardedOnError? runZonedGuardedOnError = useRunZonedGuarded
        ? _createRunZonedGuardedOnError()
        : null;

    // first step is to install the native integration and set default values,
    // so we are able to capture future errors.
    final defaultIntegrations = _createDefaultIntegrations(
      options,
      isOnErrorSupported,
    );
    for (final defaultIntegration in defaultIntegrations) {
      options.addIntegration(defaultIntegration);
    }

    await _initDefaultValues(options);

    // End SDK initialization before invoking application work in the runner,
    // or when initialization completes if the caller runs the app separately.
    final initializedOptions = options;
    final runner = appRunner;
    void recordAppStartInitEnd() => initializedOptions.standaloneAppStartTrace
        ?.recordInitEnd(initializedOptions.clock());

    await Sentry.init(
      (o) {
        assert(options == o);
        return optionsConfiguration(o as SentryFlutterOptions);
      },
      appRunner: runner == null
          ? null
          : () async {
              recordAppStartInitEnd();
              await runner();
            },
      options: options,
      callAppRunnerInRunZonedGuarded: useRunZonedGuarded,
      runZonedGuardedOnError: runZonedGuardedOnError,
    );

    if (runner == null) {
      recordAppStartInitEnd();
    }

    // Insert it at the start of the list, before the Dart Exceptions that are set in Sentry.init
    // so we can identify Flutter exceptions first.
    options.prependExceptionTypeIdentifier(FlutterExceptionTypeIdentifier());
  }

  static Future<void> _initDefaultValues(SentryFlutterOptions options) async {
    options.addEventProcessor(FlutterExceptionEventProcessor());
    options.networkDetailsCapture = FlutterNetworkDetailsCapture(options);

    // Not all platforms have a native integration.
    if (_native != null) {
      if (_native!.supportsCaptureEnvelope) {
        if (options.platform.isWeb) {
          options.transport = JavascriptTransport(_native!);
        } else {
          options.transport = FileSystemTransport(_native!, options);
        }
      }
      options.addScopeObserver(NativeScopeObserver(_native!));
    }

    options.addEventProcessor(FlutterEnricherEventProcessor(options));
    options.addEventProcessor(WidgetEventProcessor());
    options.addEventProcessor(UrlFilterEventProcessor(options));

    if (options.platform.isAndroid) {
      options.addEventProcessor(
        AndroidPlatformExceptionEventProcessor(options, _native),
      );
    }

    options.addEventProcessor(PlatformExceptionEventProcessor());

    _setSdk(options);
  }

  /// Install default integrations
  /// https://medium.com/flutter-community/error-handling-in-flutter-98fce88a34f0
  static List<Integration> _createDefaultIntegrations(
    SentryFlutterOptions options,
    bool isOnErrorSupported,
  ) {
    final integrations = <Integration>[];
    final platform = options.platform;

    // Will call WidgetsFlutterBinding.ensureInitialized() before all other integrations.
    integrations.add(WidgetsFlutterBindingIntegration());

    // Use PlatformDispatcher.onError instead of zones.
    if (isOnErrorSupported) {
      integrations.add(OnErrorIntegration());
    }

    // Will catch any errors that may occur in the Flutter framework itself.
    integrations.add(FlutterErrorIntegration());

    // This tracks Flutter application events, such as lifecycle events.
    integrations.add(WidgetsBindingIntegration());

    // Adds Flutter framework feature flags.
    integrations.addFlutterFrameworkFeatureFlagIntegration();

    // The ordering here matters, as we'd like to first start the native integration.
    // That allow us to send events to the network and then the Flutter integrations.
    final native = _native;
    if (native != null) {
      // LoadReleaseIntegration needs to be executed after all the error handlers are in place.
      // Calling a MethodChannel might result in errors.
      // We also need to call this before the native sdk integrations so release is properly propagated.
      integrations.add(LoadReleaseIntegration());
      integrations.add(createSdkIntegration(native));
      if (platform.isAndroid || platform.isIOS || platform.isMacOS) {
        integrations.add(NativeSessionIntegration(native));
      }
      if (native.supportsTraceSync) {
        integrations.add(NativeTraceSyncIntegration(native));
      }
      integrations.add(createLoadDebugImagesIntegration(native));
      if (!platform.isWeb) {
        if (native.supportsLoadContexts) {
          integrations.add(LoadContextsIntegration(native));
        }
        integrations.add(FramesTrackingIntegration(native));
        if (platform.isIOS || platform.isAndroid) {
          final frameCallbackHandler = DefaultFrameCallbackHandler();
          integrations.add(
            StandaloneAppStartIntegration(
              StandaloneAppStartHandler(
                frameCallbackHandler: frameCallbackHandler,
                native: native,
              ),
            ),
          );
        }
        integrations.add(ReplayIntegration(native));
      } else {
        // Updating sessions manually is only relevant for web
        // iOS & Android sessions are handled by the native SDKs directly
        //
        // Important:
        // Complete initialization of the integration depends on the SentryNavigatorObserver
        integrations.add(WebSessionIntegration(native));
        integrations.add(FramesTrackingIntegration(native));
        // Drives the web replay recorder via `setReplayConfig`. A no-op
        // unless `native.supportsReplay`.
        integrations.add(ReplayIntegration(native));
      }
      options.enableDartSymbolication = false;
    }

    if (platform.isWeb ||
        platform.isLinux ||
        platform.isWindows ||
        platform.isMacOS) {
      integrations.add(GenericAppStartIntegration());
    }

    if (options.isScreenshotSupported) {
      integrations.add(ScreenshotIntegration());
    }

    if (platform.isWeb) {
      integrations.add(ConnectivityIntegration());
    }

    // works with Skia, CanvasKit and HTML renderer
    integrations.add(SentryViewHierarchyIntegration());

    integrations.add(DebugPrintIntegration());

    // Only add ReplayTelemetryIntegration on platforms that support replay.
    // On web, that depends on the replay sample rates, which aren't set until
    // after this, so the integration checks again when it runs.
    if (native != null && (native.supportsReplay || platform.isWeb)) {
      integrations.add(ReplayTelemetryIntegration(native));
    }

    if (!platform.isWeb) {
      integrations.add(
        ThreadInfoIntegration(
          nativeThreadId: switch (native) {
            final SentryNativeProfiler profiler => profiler.currentThreadId,
            _ => null,
          },
        ),
      );
    }
    return integrations;
  }

  static RunZonedGuardedOnError _createRunZonedGuardedOnError() {
    return (Object error, StackTrace stackTrace) async {
      final errorDetails = FlutterErrorDetails(
        exception: error,
        stack: stackTrace,
      );
      FlutterError.dumpErrorToConsole(errorDetails, forceReport: true);
    };
  }

  static void _setSdk(SentryFlutterOptions options) {
    // overwrite sdk info with current flutter sdk
    final sdk = SdkVersion(
      name: sdkName,
      version: sdkVersion,
      integrations: options.sdk.integrations,
      packages: options.sdk.packages,
      features: options.sdk.features,
    );
    sdk.addPackage('pub:sentry_flutter', sdkVersion);
    options.sdk = sdk;
  }
  // coverage:ignore-end

  @Deprecated(
    'Use reportFullyDisplayed() on a SentryDisplay instance instead. Read the TTFD documentation at https://docs.sentry.io/platforms/dart/guides/flutter/integrations/routing-instrumentation/#time-to-full-display.',
  )
  static Future<void> reportFullyDisplayed() async {
    final options = Sentry.currentHub.options;
    if (options is SentryFlutterOptions) {
      try {
        final transactionId = options.timeToDisplayTracker.transactionId;
        await options.timeToDisplayTracker.reportFullyDisplayed(
          spanId: transactionId,
        );
      } catch (exception, stackTrace) {
        internalLogger.error(
          'Error while reporting TTFD',
          error: exception,
          stackTrace: stackTrace,
        );
      }
    }
  }

  /// Returns the current display.
  ///
  /// Use it to report fully displayed for a widget when using the [SentryNavigatorObserver].
  ///
  /// Example:
  /// ```dart
  /// // At the start of async work
  /// final currentDisplay = SentryFlutter.currentDisplay;
  ///
  /// // After async work completes
  /// if (currentDisplay != null) {
  ///   currentDisplay.reportFullyDisplayed();
  /// }
  /// ```
  static SentryDisplay? currentDisplay({Hub? hub}) {
    hub ??= Sentry.currentHub;

    final options = hub.options;
    if (options is! SentryFlutterOptions) {
      return null;
    }
    if (!options.enableTimeToFullDisplayTracing) {
      internalLogger.debug(
        'TTFD is not enabled. Returning null for currentDisplay.',
      );
      return null;
    }
    final SpanId? spanId;
    if (options.traceLifecycle == SentryTraceLifecycle.stream) {
      spanId = options.timeToDisplayTrackerV2.ttfdSpanId;
    } else {
      spanId = options.timeToDisplayTracker.transactionId;
    }
    if (spanId == null) {
      internalLogger.error(
        'Could not process TTFD for screen ${SentryNavigatorObserver.currentRouteName} - spanId should not be null',
      );
      return null;
    }
    return SentryDisplay(spanId, hub: hub);
  }

  /// Extends the active standalone App Start trace, if one exists.
  ///
  /// The App Start then measures up to [finishExtendedAppStart] instead of the
  /// first frame, so startup work that runs past the first frame is part of the
  /// reported duration.
  ///
  /// **Always finish what you extend.** Until the extension finishes, the App
  /// Start is still in progress: it stays open past its idle timeout, and if
  /// it hits its 30 second deadline first the extension is dropped from the
  /// reported duration, which falls back to the first frame. Pair this with
  /// [finishExtendedAppStart] in a `try` / `finally` so an early return or a
  /// throw cannot strand it.
  ///
  /// Requires tracing on iOS or Android. Does nothing on other platforms, once
  /// the first frame has rendered, or when the App Start is already extended —
  /// each of those is logged rather than reported back to the caller.
  ///
  /// Call this in [init]'s `appRunner` before `runApp`:
  ///
  /// ```dart
  /// await SentryFlutter.init(
  ///   (options) {
  ///     options
  ///       ..dsn = 'YOUR_DSN'
  ///       ..tracesSampleRate = 1.0;
  ///   },
  ///   appRunner: () async {
  ///     SentryFlutter.extendAppStart();
  ///     runApp(const MyApp());
  ///
  ///     try {
  ///       await completeStartupWork();
  ///     } finally {
  ///       await SentryFlutter.finishExtendedAppStart();
  ///     }
  ///   },
  /// );
  /// ```
  static void extendAppStart() {
    final options = Sentry.currentHub.options;
    if (options is! SentryFlutterOptions) {
      return;
    }
    try {
      final trace = options.standaloneAppStartTrace;
      if (trace == null) {
        logAppStartExtensionRefusal(
          'standalone app-start tracing is not active',
        );
        return;
      }
      // The refusal is logged by the trace; this entry point reports nothing
      // back to the caller.
      trace.tryExtend(options.clock());
    } catch (error, stackTrace) {
      internalLogger.error(
        'Failed to extend app start',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  /// Returns the active static-lifecycle extended App Start span.
  ///
  /// The returned span may be finished directly with [ISentrySpan.finish].
  /// This completes the extension like [finishExtendedAppStart]; calling both
  /// is unnecessary.
  ///
  /// Use this getter when [SentryFlutterOptions.traceLifecycle] is
  /// [SentryTraceLifecycle.static]. It returns `null` when standalone App Start
  /// is inactive, already finished, unavailable, or using the streaming
  /// lifecycle instead.
  static ISentrySpan? getExtendedAppStartSpan() {
    final options = Sentry.currentHub.options;
    if (options is! SentryFlutterOptions) {
      return null;
    }
    try {
      return options.standaloneAppStartTrace?.extendedSpan;
    } catch (error, stackTrace) {
      internalLogger.error(
        'Failed to read the extended app-start span',
        error: error,
        stackTrace: stackTrace,
      );
      return null;
    }
  }

  /// Returns the active streaming-lifecycle extended App Start span.
  ///
  /// The returned span may be ended directly with [SentrySpanV2.end].
  /// This completes the extension like [finishExtendedAppStart]; calling both
  /// is unnecessary.
  ///
  /// Use this getter when [SentryFlutterOptions.traceLifecycle] is
  /// [SentryTraceLifecycle.stream]. It returns `null` when standalone App Start
  /// is inactive, already finished, unavailable, or using the static lifecycle
  /// instead.
  static SentrySpanV2? getExtendedAppStartSpanV2() {
    final options = Sentry.currentHub.options;
    if (options is! SentryFlutterOptions) {
      return null;
    }
    try {
      return options.standaloneAppStartTrace?.extendedSpanV2;
    } catch (error, stackTrace) {
      internalLogger.error(
        'Failed to read the extended app-start span',
        error: error,
        stackTrace: stackTrace,
      );
      return null;
    }
  }

  /// Finishes the active standalone App Start extension, if one exists.
  ///
  /// This is what releases the App Start opened by [extendAppStart] to report.
  /// Alternatively, finish or end the span returned by the lifecycle-specific
  /// extended App Start getter — either one completes the extension, so there
  /// is no need to do both.
  ///
  /// Spans you started under the extension are left running. They hold the App
  /// Start open on their own until they finish or it hits its deadline, so
  /// finish them too if they should not delay it.
  ///
  /// Does nothing when there is no extension left to finish — it was never
  /// started, or the App Start has already been reported because it hit its
  /// deadline first. As with [extendAppStart], each of those is logged rather
  /// than reported back to the caller.
  static Future<void> finishExtendedAppStart() async {
    final options = Sentry.currentHub.options;
    if (options is! SentryFlutterOptions) {
      return;
    }
    try {
      final trace = options.standaloneAppStartTrace;
      if (trace == null) {
        logAppStartExtensionFinishRefusal(
          'there is no app start left to finish',
        );
        return;
      }
      await trace.finishExtended(options.clock());
    } catch (error, stackTrace) {
      internalLogger.error(
        'Failed to finish the extended app start',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  /// Starts continuous profiling on iOS and macOS for sampled sessions.
  /// Set [SentryProfilingOptions.sessionSampleRate] during Flutter initialization.
  /// If the app initializes Cocoa itself, set `configureProfiling` there to
  /// enable session sampling. Without it, Cocoa records every manual start.
  /// On other platforms this completes without starting a profiler.
  @experimental
  static Future<void> startProfiler() async {
    if (_native case final SentryNativeProfiler profiler) {
      await profiler.startProfiler();
    }
  }

  /// Requests that Cocoa stop recording after the current profile chunk.
  /// The returned future completes when Cocoa handles the request.
  /// On other platforms this completes without taking any action.
  @experimental
  static Future<void> stopProfiler() async {
    if (_native case final SentryNativeProfiler profiler) {
      await profiler.stopProfiler();
    }
  }

  /// Pauses the app hang tracking.
  /// Only for iOS and macOS.
  static Future<void> pauseAppHangTracking() async {
    if (_native == null) {
      _logNativeIntegrationNotAvailable("pauseAppHangTracking");
    } else {
      await _native!.pauseAppHangTracking();
    }
  }

  /// Resumes the app hang tracking.
  /// Only for iOS and macOS
  static Future<void> resumeAppHangTracking() async {
    if (_native == null) {
      _logNativeIntegrationNotAvailable("resumeAppHangTracking");
    } else {
      await _native!.resumeAppHangTracking();
    }
  }

  /// Uses [SentryScreenshotWidget] to capture the current screen as a
  /// [SentryAttachment].
  static Future<SentryAttachment?> captureScreenshot() async {
    final options = Sentry.currentHub.options;
    if (!SentryScreenshotWidget.isMounted) {
      internalLogger.debug(
        'SentryScreenshotWidget could not be found in the widget tree.',
      );
      return null;
    }
    final processors = options.eventProcessors
        .whereType<ScreenshotEventProcessor>();
    if (processors.isEmpty) {
      internalLogger.debug('ScreenshotEventProcessor could not be found.');
      return null;
    }
    final processor = processors.first;
    final bytes = await processor.createScreenshot();
    if (bytes != null) {
      return SentryAttachment.fromScreenshotData(bytes);
    } else {
      return null;
    }
  }

  @internal
  static SentryNativeBinding? get native => _native;

  @internal
  static set native(SentryNativeBinding? value) => _native = value;

  static SentryNativeBinding? _native;

  /// Controls Session Replay recording.
  ///
  /// Only Android, iOS and Web support Session Replay. On every other platform
  /// the methods on the returned [SentryReplay] are no-ops.
  static final SentryReplay replay = DefaultSentryReplay(() => _native);

  /// Use `nativeCrash()` to crash the native implementation and test/debug the crash reporting for native code.
  /// This should not be used in production code.
  /// Only for Android, iOS and macOS
  static Future<void> nativeCrash() async {
    if (_native == null) {
      _logNativeIntegrationNotAvailable("nativeCrash");
      return Future<void>.value();
    }
    return _native!.nativeCrash();
  }

  static void _logNativeIntegrationNotAvailable(String methodName) {
    internalLogger.debug(
      'Native integration is not available. Make sure SentryFlutter is initialized before accessing the $methodName API.',
    );
  }
}
