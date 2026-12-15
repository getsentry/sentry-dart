// ignore_for_file: deprecated_member_use_from_same_package

import 'dart:async';

import 'package:meta/meta.dart';

import '../../../../sentry.dart';
import '../../../sentry_options.dart' show EndProfileRoot;
import 'sentry_tracer_finish_status.dart';
import '../sampling/sample_rate_format.dart';
import '../../../utils/internal_logger.dart';

@internal
class SentryTracer extends ISentrySpan {
  final Hub _hub;
  late bool _waitForChildren;
  late String name;

  late final SentrySpan _rootSpan;
  String? _profilerId;
  String? get profilerId => _profilerId;
  EndProfileRoot? _endProfiling;
  final List<SentrySpan> _children = [];
  final Map<String, dynamic> _extra = {};

  final Map<String, SentryMeasurement> _measurements = {};
  Map<String, SentryMeasurement> get measurements => _measurements;

  Timer? _autoFinishAfterTimer;
  Duration? _autoFinishAfter;
  bool _idleTimeoutPaused = false;
  DateTime? _minimumEndTimestamp;

  @visibleForTesting
  Timer? get autoFinishAfterTimer => _autoFinishAfterTimer;

  OnTransactionFinish? _onFinish;
  var _finishStatus = SentryTracerFinishStatus.notFinishing();
  late final bool _trimEnd;

  late SentryTransactionNameSource transactionNameSource;

  SentryTraceContextHeader? _sentryTraceContextHeader;

  /// If [waitForChildren] is true, this transaction will not finish until all
  /// its children are finished.
  ///
  /// When [autoFinishAfter] is provided, started transactions will
  /// automatically be finished after this duration.
  ///
  /// If [trimEnd] is true, sets the end timestamp of the transaction to the
  /// highest timestamp of child spans, trimming the duration of the
  /// transaction. This is useful to discard extra time in the transaction that
  /// is not accounted for in child spans, like what happens in the
  /// [SentryNavigatorObserver](https://pub.dev/documentation/sentry_flutter/latest/sentry_flutter/SentryNavigatorObserver-class.html)
  /// idle transactions, where we finish the transaction after a given
  /// "idle time" and we don't want this "idle time" to be part of the transaction.
  SentryTracer(
    SentryTransactionContext transactionContext,
    this._hub, {
    DateTime? startTimestamp,
    bool waitForChildren = false,
    Duration? autoFinishAfter,
    bool trimEnd = false,
    OnTransactionFinish? onFinish,
  }) {
    if (startTimestamp == null &&
        transactionContext.samplingDecision?.sampled == true) {
      _endProfiling = _hub.options.startProfileRoot?.call();
      _profilerId = _hub.options.profilerIdProvider?.call();
    }
    _rootSpan = SentrySpan(
      this,
      transactionContext,
      _hub,
      samplingDecision: transactionContext.samplingDecision,
      startTimestamp: startTimestamp,
      isRootSpan: true,
    );
    _waitForChildren = waitForChildren;
    _autoFinishAfter = autoFinishAfter;

    _scheduleTimer();
    name = transactionContext.name;
    // always default to custom if not provided
    transactionNameSource =
        transactionContext.transactionNameSource ??
        SentryTransactionNameSource.custom;
    _trimEnd = trimEnd;
    _onFinish = onFinish;

    _dispatchOnSpanStart(_rootSpan);
  }

  @override
  Future<void> finish({
    SpanStatus? status,
    DateTime? endTimestamp,
    Hint? hint,
  }) async {
    final commonEndTimestamp = endTimestamp ?? _hub.options.clock();
    _autoFinishAfterTimer?.cancel();
    _finishStatus = SentryTracerFinishStatus.finishing(status);
    if (_rootSpan.finished) {
      return;
    }
    if (_waitForChildren && !_haveAllChildrenFinished()) {
      return;
    }
    _rootSpan.status ??= status;

    // remove span where its endTimestamp is before startTimestamp
    _children.removeWhere(
      (span) => !_hasSpanSuitableTimestamps(span, commonEndTimestamp),
    );

    var _rootEndTimestamp = commonEndTimestamp;

    // Trim the end timestamp of the transaction to the very last timestamp of child spans
    if (_trimEnd && children.isNotEmpty) {
      DateTime? latestEndTime;

      for (final child in children) {
        final childEndTimestamp = child.endTimestamp;
        if (childEndTimestamp != null) {
          if (latestEndTime == null ||
              childEndTimestamp.isAfter(latestEndTime)) {
            latestEndTime = child.endTimestamp;
          }
        }
      }

      if (latestEndTime != null) {
        _rootEndTimestamp = latestEndTime;
      }
    }

    final minimumEnd = _minimumEndTimestamp;
    if (minimumEnd != null && _rootEndTimestamp.isBefore(minimumEnd)) {
      _rootEndTimestamp = minimumEnd;
    }

    // the callback should run before because if the span is finished,
    // we cannot attach data, its immutable after being finished.
    try {
      final finish = _onFinish?.call(this);
      if (finish is Future) {
        await finish;
      }
      await _rootSpan.finish(endTimestamp: _rootEndTimestamp, hint: hint);
    } finally {
      final end = _endProfiling;
      _endProfiling = null;
      end?.call();
    }

    // remove from scope
    await _hub.configureScope((scope) {
      if (scope.span == this) {
        scope.span = null;
      }
    });

    // if it's an idle transaction which has no children, we drop it to save user's quota
    if (children.isEmpty && _autoFinishAfter != null) {
      return;
    }

    final transaction = SentryTransaction(this);
    transaction.measurements.addAll(_measurements);

    final trace = transaction.contexts.trace;
    if (trace != null &&
        _hub.options.traceLifecycle == SentryTraceLifecycle.static) {
      trace.data = {
        ...?trace.data,
        SemanticAttributesConstants.sentryTraceLifecycle:
            SentryTraceLifecycle.static.name,
      };
    }

    await _hub.captureTransaction(
      transaction,
      traceContext: traceContext(),
      hint: hint,
    );
  }

  @override
  void removeData(String key) {
    if (finished) {
      return;
    }

    _extra.remove(key);
  }

  @override
  void removeTag(String key) {
    if (finished) {
      return;
    }

    _rootSpan.removeTag(key);
  }

  @override
  void setData(String key, dynamic value) {
    if (finished) {
      return;
    }

    _extra[key] = value;
  }

  @override
  void setTag(String key, String value) {
    if (finished) {
      return;
    }

    _rootSpan.setTag(key, value);
  }

  @override
  ISentrySpan startChild(
    String operation, {
    String? description,
    DateTime? startTimestamp,
  }) {
    if (finished) {
      return NoOpSentrySpan();
    }

    if (children.length >= _hub.options.maxSpans) {
      internalLogger.warning(
        () =>
            'Span operation: $operation, description: $description dropped due to limit reached. Returning NoOpSpan.',
      );
      return NoOpSentrySpan();
    }

    return _rootSpan.startChild(
      operation,
      description: description,
      startTimestamp: startTimestamp,
    );
  }

  ISentrySpan startChildWithParentSpanId(
    SpanId parentSpanId,
    String operation, {
    String? description,
    DateTime? startTimestamp,
  }) {
    if (finished) {
      return NoOpSentrySpan();
    }

    // reset the timer if a new child is added
    _scheduleTimer();

    if (children.length >= _hub.options.maxSpans) {
      internalLogger.warning(
        () =>
            'Span operation: $operation, description: $description dropped due to limit reached. Returning NoOpSpan.',
      );
      return NoOpSentrySpan();
    }

    final context = SentrySpanContext(
      traceId: _rootSpan.context.traceId,
      parentSpanId: parentSpanId,
      operation: operation,
      description: description,
    );

    final child = SentrySpan(
      this,
      context,
      _hub,
      samplingDecision: _rootSpan.samplingDecision,
      startTimestamp: startTimestamp,
      finishedCallback: _finishedCallback,
    );

    if (_hub.options.traceLifecycle == SentryTraceLifecycle.static) {
      child.setData(
        SemanticAttributesConstants.sentryTraceLifecycle,
        SentryTraceLifecycle.static.name,
      );
    }

    _children.add(child);

    _dispatchOnSpanStart(child);

    return child;
  }

  Future<void> _finishedCallback({DateTime? endTimestamp, Hint? hint}) async {
    final finishStatus = _finishStatus;
    if (finishStatus.finishing) {
      await finish(
        status: finishStatus.status,
        endTimestamp: endTimestamp,
        hint: hint,
      );
    }
  }

  @override
  SpanStatus? get status => _rootSpan.status;

  @override
  SentrySpanContext get context => _rootSpan.context;

  @override
  String? get origin => _rootSpan.origin;

  @override
  set origin(String? origin) => _rootSpan.origin = origin;

  @override
  DateTime get startTimestamp => _rootSpan.startTimestamp;

  @override
  DateTime? get endTimestamp => _rootSpan.endTimestamp;

  Map<String, dynamic> get data => Map.unmodifiable(_extra);

  @override
  bool get finished => _rootSpan.finished;

  List<SentrySpan> get children => _children;

  @override
  dynamic get throwable => _rootSpan.throwable;

  @override
  set throwable(throwable) => _rootSpan.throwable = throwable;

  @override
  set status(SpanStatus? status) => _rootSpan.status = status;

  Map<String, String> get tags => _rootSpan.tags;

  @override
  SentryTraceHeader toSentryTrace() => _rootSpan.toSentryTrace();

  bool _haveAllChildrenFinished() {
    for (final child in children) {
      if (!child.finished) {
        return false;
      }
    }
    return true;
  }

  bool _hasSpanSuitableTimestamps(
    SentrySpan span,
    DateTime endTimestampCandidate,
  ) => !span.startTimestamp.isAfter(
    (span.endTimestamp ?? endTimestampCandidate),
  );

  @override
  void setMeasurement(String name, num value, {SentryMeasurementUnit? unit}) {
    if (finished) {
      internalLogger.debug(
        () => "The tracer is already finished. Measurement $name cannot be set",
      );
      return;
    }
    _measurements[name] = SentryMeasurement(name, value, unit: unit);
  }

  void setMeasurementFromChild(
    String name,
    num value, {
    SentryMeasurementUnit? unit,
  }) {
    // We don't want to overwrite span measurement, if it comes from a child.
    if (!_measurements.containsKey(name)) {
      setMeasurement(name, value, unit: unit);
    }
  }

  @override
  SentryBaggageHeader? toBaggageHeader() {
    final context = traceContext();

    if (context != null) {
      final baggage = context.toBaggage();
      return SentryBaggageHeader.fromBaggage(baggage);
    }
    return null;
  }

  @override
  SentryTraceContextHeader? traceContext() {
    // TODO: freeze context after 1st envelope or outgoing HTTP request
    if (_sentryTraceContextHeader != null) {
      return _sentryTraceContextHeader;
    }

    _sentryTraceContextHeader = SentryTraceContextHeader(
      _rootSpan.context.traceId,
      _hub.options.parsedDsn.publicKey,
      release: _hub.options.release,
      environment: _hub.options.environment,
      userId: null, // because of PII not sending it for now
      transaction: _isHighQualityTransactionName(transactionNameSource)
          ? name
          : null,
      sampleRate: _sampleRateToString(_rootSpan.samplingDecision?.sampleRate),
      sampleRand: _sampleRandToString(_rootSpan.samplingDecision?.sampleRand),
      sampled: _rootSpan.samplingDecision?.sampled.toString(),
      orgId: _hub.options.effectiveOrgId,
    );

    return _sentryTraceContextHeader;
  }

  String? _sampleRateToString(double? sampleRate) {
    if (!isValidSampleRate(sampleRate)) {
      return null;
    }
    return sampleRate != null ? SampleRateFormat().format(sampleRate) : null;
  }

  String? _sampleRandToString(double? sampleRand) {
    if (!isValidSampleRand(sampleRand)) {
      return null;
    }
    return sampleRand != null ? SampleRateFormat().format(sampleRand) : null;
  }

  bool _isHighQualityTransactionName(SentryTransactionNameSource source) {
    return source != SentryTransactionNameSource.url;
  }

  @override
  SentryTracesSamplingDecision? get samplingDecision =>
      _rootSpan.samplingDecision;

  @override
  void scheduleFinish() {
    if (finished) {
      return;
    }
    if (_autoFinishAfterTimer != null) {
      _finishStatus = SentryTracerFinishStatus.notFinishing();
      _scheduleTimer();
    }
  }

  /// Suspends automatic idle completion and clears a pending finish request.
  void pauseIdleTimeout() {
    if (finished) return;
    _idleTimeoutPaused = true;
    _autoFinishAfterTimer?.cancel();
    _finishStatus = SentryTracerFinishStatus.notFinishing();
  }

  /// Resumes automatic idle completion with a fresh idle timeout.
  ///
  /// Keeps the latest [minimumEndTimestamp] supplied across calls. Omitting it
  /// preserves the existing minimum. Calls after completion have no effect.
  void resumeIdleTimeout({DateTime? minimumEndTimestamp}) {
    if (finished) return;
    final minimumEnd = minimumEndTimestamp?.toUtc();
    final previousMinimumEnd = _minimumEndTimestamp;
    if (minimumEnd != null &&
        (previousMinimumEnd == null ||
            minimumEnd.isAfter(previousMinimumEnd))) {
      _minimumEndTimestamp = minimumEnd;
    }
    _idleTimeoutPaused = false;
    _scheduleTimer();
  }

  void _scheduleTimer() {
    if (_idleTimeoutPaused) return;
    final autoFinishAfter = _autoFinishAfter;
    if (autoFinishAfter != null) {
      _autoFinishAfterTimer?.cancel();
      _autoFinishAfterTimer = Timer(autoFinishAfter, () async {
        await finish(status: status ?? SpanStatus.ok());
      });
    }
  }

  void _dispatchOnSpanStart(ISentrySpan span) {
    _hub.options.lifecycleRegistry.dispatchCallback(OnSpanStart(span));
  }
}
