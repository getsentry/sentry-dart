import 'package:meta/meta.dart';

import '../../../sentry.dart';
import '../../client_reports/discard_reason.dart';
import '../../utils/internal_logger.dart';
import '../default_attributes.dart';

@internal
class MetricCapturePipeline {
  final SentryOptions _options;

  MetricCapturePipeline(this._options);

  Future<void> captureMetric(SentryMetric metric, {Scope? scope}) async {
    try {
      if (scope != null) {
        metric.attributes.addAllIfAbsent(scope.attributes);
      }

      final userAttributes = scope?.user?.toAttributes();
      final hint = Hint();

      await _options.lifecycleRegistry.dispatchCallback<OnProcessMetric>(
        OnProcessMetric(metric, hint),
      );

      metric.attributes.addAllIfAbsent(
        defaultAttributes(
          _options,
          existing: metric.attributes,
          userAttributes: userAttributes,
        ),
      );

      final beforeSendMetric = _options.beforeSendMetric;
      SentryMetric? processedMetric = metric;
      if (beforeSendMetric != null) {
        try {
          processedMetric = await beforeSendMetric(metric, hint);
        } catch (exception, stackTrace) {
          processedMetric = null;
          internalLogger.error(
            'The beforeSendMetric callback threw an exception',
            error: exception,
            stackTrace: stackTrace,
          );
          if (_options.automatedTestMode) {
            rethrow;
          }
        }
      }
      if (processedMetric == null) {
        _options.recorder.recordLostMetric(
          DiscardReason.beforeSend,
          bytes: _approximateMetricBytes(metric),
        );
        internalLogger.debug(
          '$MetricCapturePipeline: Metric ${metric.name} dropped by beforeSendMetric',
        );
        return;
      }

      _options.telemetryProcessor.addMetric(processedMetric);
      internalLogger.debug(
        '$MetricCapturePipeline: Metric ${processedMetric.name} (${processedMetric.type}) captured',
      );
    } catch (exception, stackTrace) {
      _options.recorder.recordLostMetric(
        DiscardReason.internalSdkError,
        bytes: _approximateMetricBytes(metric),
      );
      internalLogger.error(
        'Error capturing metric ${metric.name}',
        error: exception,
        stackTrace: stackTrace,
      );
      if (_options.automatedTestMode) {
        rethrow;
      }
    }
  }
}

int? _approximateMetricBytes(SentryMetric metric) {
  try {
    return utf8JsonEncoder.convert(metric.toJson()).length;
  } catch (exception, stackTrace) {
    internalLogger.warning(
      'Failed to estimate dropped metric size',
      error: exception,
      stackTrace: stackTrace,
    );
    return null;
  }
}
