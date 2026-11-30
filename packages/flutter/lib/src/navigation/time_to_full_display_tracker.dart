// ignore_for_file: invalid_use_of_internal_member

import 'dart:async';

import 'package:meta/meta.dart';
// ignore: implementation_imports
import 'package:sentry/src/telemetry/span/transaction/sentry_tracer.dart';
import '../../sentry_flutter.dart';
import '../utils/internal_logger.dart';

@internal
class TimeToFullDisplayTracker {
  TimeToFullDisplayTracker(this._autoFinishAfter);

  final Duration _autoFinishAfter;

  SpanId? _parentSpanId;
  Completer<DateTime?>? _trackingCompleter;

  Future<void> track({
    required SentryTracer transaction,
    DateTime? ttidEndTimestamp,
    DateTime? ttfdEndTimestamp,
  }) async {
    final ttfdSpan = transaction.startChild(
      SentrySpanOperations.uiTimeToFullDisplay,
      description: '${transaction.name} full display',
      startTimestamp: transaction.startTimestamp,
    );
    // The transaction can finish before TTFD starts, e.g. when the user
    // navigates away while TTID is pending. Tracking would then wait for, and
    // take over, the next route's report.
    if (ttfdSpan is NoOpSentrySpan) {
      return;
    }
    _parentSpanId = transaction.context.spanId;
    ttfdSpan.origin = SentryTraceOrigins.manualUiTimeToDisplay;

    final determinedEndTimestamp =
        ttfdEndTimestamp ?? await _determineEndTime();
    final fallbackEndTimestamp = ttidEndTimestamp ?? getUtcDateTime();
    final endTimestamp = determinedEndTimestamp ?? fallbackEndTimestamp;

    // If a timestamp is provided, the operation was successful; otherwise, it timed out
    final status = determinedEndTimestamp != null
        ? SpanStatus.ok()
        : SpanStatus.deadlineExceeded();

    final duration = endTimestamp.difference(ttfdSpan.startTimestamp);
    if (duration.isNegative) {
      internalLogger.warning(
        'TTFD end ($endTimestamp) is before its start '
        '(${ttfdSpan.startTimestamp}), skipping measurement.',
      );
    } else if (status == SpanStatus.ok()) {
      // Should only add measurements if the span is successful
      final ttfdMeasurement = SentryMeasurement.timeToFullDisplay(duration);
      transaction.setMeasurement(
        ttfdMeasurement.name,
        ttfdMeasurement.value,
        unit: ttfdMeasurement.unit,
      );
    }

    await ttfdSpan.finish(status: status, endTimestamp: endTimestamp);
  }

  FutureOr<DateTime?> _determineEndTime() {
    _trackingCompleter = Completer<DateTime?>();
    return _trackingCompleter?.future.timeout(
      _autoFinishAfter,
      onTimeout: () => Future.value(null),
    );
  }

  Future<bool> reportFullyDisplayed({
    SpanId? spanId,
    DateTime? endTimestamp,
  }) async {
    final startSpanId = _parentSpanId;
    final endSpanId = spanId;

    if (startSpanId != null && endSpanId != null && startSpanId != endSpanId) {
      return true; // Called on unrelated transaction, ignore.
    }
    if (_trackingCompleter != null) {
      if (!_trackingCompleter!.isCompleted) {
        _trackingCompleter?.complete(endTimestamp ?? getUtcDateTime());
      }
      return true;
    } else {
      return false; // Called before track was called.
    }
  }

  void clear() {
    _parentSpanId = null;
    _trackingCompleter = null;
  }
}
