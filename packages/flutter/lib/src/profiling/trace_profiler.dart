import 'package:meta/meta.dart';

/// Shares Cocoa's manual profiler across concurrent sampled Dart roots.
@internal
final class TraceProfiler {
  final void Function() _start;
  final void Function() _stop;
  int _activeRoots = 0;

  TraceProfiler({required this._start, required this._stop});

  void Function() startRoot() {
    // A new start cancels Cocoa's pending stop, even in the same chunk.
    if (_activeRoots++ == 0) _start();
    var ended = false;
    return () {
      if (ended || _activeRoots == 0) return;
      ended = true;
      if (--_activeRoots == 0) _stop();
    };
  }

  void close() {
    if (_activeRoots > 0) _stop();
    _activeRoots = 0;
  }
}
