import 'package:meta/meta.dart';

import '../telemetry/span/span_id.dart';

/// Synchronous so even a root that finishes in one Dart turn can be profiled.
@internal
abstract interface class SentryProfiler {
  String? get currentProfilerId;

  /// Returns the ID to attach to this sampled root after starting any recording.
  String? onRootSpanStart(SpanId spanId);

  /// Ignore roots that did not participate in this recording.
  void onRootSpanEnd(SpanId spanId);
}
