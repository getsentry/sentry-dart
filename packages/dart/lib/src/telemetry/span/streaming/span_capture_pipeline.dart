import 'package:meta/meta.dart';

import '../../../../sentry.dart';
import '../../../utils/internal_logger.dart';
import '../../default_attributes.dart';

@internal
class SpanCapturePipeline {
  final SentryOptions _options;

  SpanCapturePipeline(this._options);

  Future<void> captureSpan(SentrySpanV2 span, {Scope? scope}) async {
    if (_options.traceLifecycle == SentryTraceLifecycle.static) {
      internalLogger.warning(
        'captureSpan: invalid usage with traceLifecycle static, skipping capture.',
      );
      return;
    }

    switch (span) {
      case UnsetSentrySpanV2():
        internalLogger.warning(
          'captureSpan: span is in an invalid state $UnsetSentrySpanV2.',
        );
      case NoOpSentrySpanV2():
        return;
      case RecordingSentrySpanV2 span:
        try {
          if (scope != null) {
            span.addAttributesIfAbsent(scope.attributes);
          }

          final userAttributes = scope?.user?.toAttributes();
          final hint = Hint();

          await _options.lifecycleRegistry.dispatchCallback<OnProcessSpan>(
            OnProcessSpan(span, hint),
          );

          span.setAttributesIfAbsent(
            defaultAttributes(
              _options,
              existing: span.attributes,
              userAttributes: userAttributes,
            ),
          );
          span.addAttributesIfAbsent({
            SemanticAttributesConstants.sentryTraceLifecycle:
                SentryAttribute.string(SentryTraceLifecycle.stream.name),
            SemanticAttributesConstants.sentrySegmentName:
                SentryAttribute.string(span.segmentSpan.name),
            SemanticAttributesConstants.sentryTransaction:
                SentryAttribute.string(span.segmentSpan.name),
            SemanticAttributesConstants.sentrySegmentId: SentryAttribute.string(
              span.segmentSpan.spanId.toString(),
            ),
            if (identical(span, span.segmentSpan))
              SemanticAttributesConstants.sentrySegmentNameSource:
                  SentryAttribute.string(
                    SentryTransactionNameSource.custom.name,
                  ),
          });

          final beforeSendSpan = _options.beforeSendSpan;
          if (beforeSendSpan != null) {
            try {
              await beforeSendSpan(span, hint);
            } catch (exception, stackTrace) {
              internalLogger.error(
                'The beforeSendSpan callback threw an exception',
                error: exception,
                stackTrace: stackTrace,
              );
              if (_options.automatedTestMode) {
                rethrow;
              }
            }
          }

          _options.telemetryProcessor.addSpan(span);
        } catch (error, stackTrace) {
          internalLogger.error(
            'Error while capturing span ${span.name}',
            error: error,
            stackTrace: stackTrace,
          );
          if (_options.automatedTestMode) {
            rethrow;
          }
        }
    }
  }
}
