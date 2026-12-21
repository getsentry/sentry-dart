import 'package:sentry_flutter/src/profiling/native_profiler.dart';

class FakeNativeProfiler implements NativeProfiler {
  final calls = <String>[];
  bool sampled = true;
  @override
  String? currentProfilerId;

  @override
  void start() {
    calls.add('start');
    if (sampled) currentProfilerId = 'recording';
  }

  @override
  void stop() {
    calls.add('stop');
  }
}
