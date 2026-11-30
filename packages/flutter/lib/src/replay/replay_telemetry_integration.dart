// ignore_for_file: invalid_use_of_internal_member

import 'package:meta/meta.dart';
import 'package:sentry/sentry.dart';
import '../sentry_flutter_options.dart';
import '../native/sentry_native_binding.dart';
import '../utils/internal_logger.dart';

/// Integration that adds replay-related information to telemetry
/// using lifecycle callbacks.
@internal
class ReplayTelemetryIntegration implements Integration<SentryFlutterOptions> {
  static const String integrationName = 'ReplayTelemetry';

  final SentryNativeBinding? _native;
  ReplayTelemetryIntegration(this._native);

  SentryFlutterOptions? _options;
  SdkLifecycleCallback<OnProcessLog>? _onProcessLog;
  SdkLifecycleCallback<OnProcessMetric>? _onProcessMetric;
  SdkLifecycleCallback<OnProcessSpan>? _onProcessSpan;
  SdkLifecycleCallback<OnGenerateNewTrace>? _onGenerateNewTrace;

  @override
  Future<void> call(Hub hub, SentryFlutterOptions options) async {
    // Checked here rather than only when adding the integration: on web it
    // depends on the replay sample rates set in the options configuration.
    if (_native?.supportsReplay != true) return;

    // Deliberately not gated on `options.replay.isEnabled`: a replay can also
    // be started manually while both sample rates are zero. See
    // [_replayAttributes] for what decides whether anything is attached.
    _options = options;

    final SdkLifecycleCallback<OnProcessLog> onProcessLog = (event) {
      final attributes = _replayAttributes(hub.scope.replayId);
      if (attributes != null) {
        event.log.attributes.addAll(attributes);
      }
    };

    final SdkLifecycleCallback<OnProcessMetric> onProcessMetric = (event) {
      final attributes = _replayAttributes(hub.scope.replayId);
      if (attributes != null) {
        event.metric.attributes.addAll(attributes);
      }
    };

    final SdkLifecycleCallback<OnProcessSpan> onProcessSpan = (event) {
      final attributes = _replayAttributes(hub.scope.replayId);
      if (attributes != null) {
        event.span.setAttributes(attributes);
      }

      final span = event.span;
      if (identical(span, span.segmentSpan)) {
        return _native?.registerSegmentName(span.name);
      }
    };

    final SdkLifecycleCallback<OnGenerateNewTrace> onGenerateNewTrace =
        (event) async {
          await _native?.registerTraceId(event.traceId);
        };

    // Register synchronously, before any await, so a close() that runs while
    // init is still in flight always sees and removes these callbacks.
    _onProcessLog = onProcessLog;
    _onProcessMetric = onProcessMetric;
    _onProcessSpan = onProcessSpan;
    _onGenerateNewTrace = onGenerateNewTrace;
    options.lifecycleRegistry.registerCallback<OnProcessLog>(onProcessLog);
    options.lifecycleRegistry.registerCallback<OnProcessMetric>(
      onProcessMetric,
    );
    options.lifecycleRegistry.registerCallback<OnProcessSpan>(onProcessSpan);
    options.lifecycleRegistry.registerCallback<OnGenerateNewTrace>(
      onGenerateNewTrace,
    );
    options.sdk.addIntegration(integrationName);

    // Register the initial trace id. Subsequent changes are handled by
    // [onGenerateNewTrace].
    try {
      await _native?.registerTraceId(hub.scope.propagationContext.traceId);
    } catch (error, stackTrace) {
      internalLogger.warning(
        'Could not register the initial trace id with native replay',
        error: error,
        stackTrace: stackTrace,
      );
      if (options.automatedTestMode) {
        rethrow;
      }
    }
  }

  /// Attributes for the currently recording replay, keyed off live SDK state
  /// rather than the sample rates so that manually started replays are covered
  /// too. Null when nothing is recording.
  Map<String, SentryAttribute>? _replayAttributes(SentryId? scopeReplayId) {
    final replayId = scopeReplayId ?? _native?.replayId;
    if (replayId == null || replayId == SentryId.empty()) {
      return null;
    }

    // Both native layers put the replay ID on the scope only while recording in
    // session mode, so an ID the binding knows about but the scope doesn't
    // belongs to a replay that is still buffering. Web asks the JS SDK.
    final isBuffering = _native?.isReplayBuffering ?? scopeReplayId == null;

    return {
      SemanticAttributesConstants.sentryReplayId: SentryAttribute.string(
        replayId.toString(),
      ),
      if (isBuffering)
        SemanticAttributesConstants.sentryInternalReplayIsBuffering:
            SentryAttribute.bool(true),
    };
  }

  @override
  Future<void> close() async {
    final options = _options;
    final onProcessLog = _onProcessLog;
    final onProcessMetric = _onProcessMetric;
    final onProcessSpan = _onProcessSpan;
    final onGenerateNewTrace = _onGenerateNewTrace;

    if (options != null) {
      if (onProcessLog != null) {
        options.lifecycleRegistry.removeCallback<OnProcessLog>(onProcessLog);
      }
      if (onProcessMetric != null) {
        options.lifecycleRegistry.removeCallback<OnProcessMetric>(
          onProcessMetric,
        );
      }
      if (onProcessSpan != null) {
        options.lifecycleRegistry.removeCallback<OnProcessSpan>(onProcessSpan);
      }
      if (onGenerateNewTrace != null) {
        options.lifecycleRegistry.removeCallback<OnGenerateNewTrace>(
          onGenerateNewTrace,
        );
      }
    }

    _options = null;
    _onProcessLog = null;
    _onProcessMetric = null;
    _onProcessSpan = null;
    _onGenerateNewTrace = null;
  }
}
