// Copyright 2017 The Chromium Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

/// A pure Dart client for Sentry.io crash reporting.
library;

// ignore: invalid_export_of_internal_element
export 'src/constants.dart';
export 'src/event_processor.dart';
export 'src/exception/exception_cause.dart';
export 'src/exception/exception_cause_extractor.dart';
export 'src/exception/exception_stacktrace_extractor.dart';
export 'src/exception/exception_type_identifier.dart';
export 'src/hint.dart';
export 'src/http_client/sentry_http_client.dart';
export 'src/http_client/sentry_http_client_error.dart';
export 'src/hub.dart';
export 'src/hub_adapter.dart';
export 'src/integration.dart';
export 'src/isolate/noop_isolate_error_integration.dart'
    if (dart.library.io) 'src/isolate/isolate_error_integration.dart';
// ignore: invalid_export_of_internal_element
export 'src/protocol.dart';
export 'src/protocol/sentry_feature_flag.dart';
export 'src/protocol/sentry_feature_flags.dart';
export 'src/protocol/sentry_feedback.dart';
export 'src/protocol/sentry_proxy.dart';
export 'src/zone/run_zoned_guarded_integration.dart';
export 'src/runtime_checker.dart';
export 'src/scope.dart';
export 'src/scope_observer.dart' hide HintAwareScopeObserver;
export 'src/sentry.dart';
export 'src/attachments/sentry_attachment.dart';
export 'src/telemetry/span/propagation/sentry_baggage.dart';
// ignore: invalid_export_of_internal_element
export 'src/sentry_client.dart';
// ignore: invalid_export_of_internal_element
export 'src/sdk_lifecycle_hooks.dart';
// ignore: invalid_export_of_internal_element
export 'src/profiling/sentry_profiler.dart';
export 'src/envelope/sentry_envelope.dart';
export 'src/envelope/sentry_envelope_item.dart';
export 'src/sentry_options.dart';
export 'src/telemetry/span/sentry_trace_lifecycle.dart';
export 'src/telemetry/span/streaming/sentry_span_v2.dart';
// ignore: invalid_export_of_internal_element
export 'src/telemetry/span/sentry_trace_origins.dart';
export 'src/telemetry/span/span_data_convention.dart';
export 'src/spotlight/spotlight.dart';
export 'src/exception/throwable_mechanism.dart';
export 'src/telemetry/span/tracing.dart';
// ignore: invalid_export_of_internal_element
export 'src/telemetry/span/instrumentation/instrumentation.dart';
export 'src/transport/transport.dart';
export 'src/type_check_hint.dart';
// ignore: invalid_export_of_internal_element
export 'src/utils.dart';
// ignore: invalid_export_of_internal_element
export 'src/utils/http_header_utils.dart';
// ignore: invalid_export_of_internal_element
export 'src/utils/http_sanitizer.dart';
// ignore: invalid_export_of_internal_element
export 'src/telemetry/span/propagation/tracing_utils.dart';
// ignore: invalid_export_of_internal_element
export 'src/utils/url_details.dart';
// ignore: invalid_export_of_internal_element
export 'src/utils/breadcrumb_log_level.dart';
export 'src/telemetry/telemetry.dart';
// ignore: invalid_export_of_internal_element
export 'src/utils/internal_logger.dart' show SentryInternalLogger;
