// ignore_for_file: invalid_use_of_internal_member

import 'package:meta/meta.dart';

import '../../sentry_flutter.dart';
import 'native_profiler.dart';

/// Shares a single native recording across overlapping sampled Dart roots.
@internal
final class TraceProfiler implements SentryProfiler {
  final NativeProfiler _native;
  final bool Function()? _canStart;
  final _activeRoots = <SpanId>{};
  bool _closed = false;

  TraceProfiler(this._native, {this._canStart});

  @override
  String? get currentProfilerId => _closed ? null : _native.currentProfilerId;

  @override
  String? onRootSpanStart(SpanId spanId) {
    if (_closed) return null;
    if (_activeRoots.isNotEmpty) {
      final id = currentProfilerId;
      if (id != null) {
        _activeRoots.add(spanId);
        return id;
      }
      // iOS can end the recording when the app resigns active. Roots from
      // that recording must not keep a new recording alive after resume.
      _activeRoots.clear();
    }

    if (_canStart?.call() == false) return null;

    // Always start on the first root, even when an ID is still visible.
    // This cancels Cocoa's pending stop at the end of the current chunk.
    _native.start();
    final id = currentProfilerId;
    if (id != null) _activeRoots.add(spanId);
    return id;
  }

  @override
  void onRootSpanEnd(SpanId spanId) {
    if (_activeRoots.remove(spanId) && _activeRoots.isEmpty) {
      _native.stop();
    }
  }

  void close() {
    _closed = true;
    if (_activeRoots.isNotEmpty) {
      _activeRoots.clear();
      _native.stop();
    }
  }
}
