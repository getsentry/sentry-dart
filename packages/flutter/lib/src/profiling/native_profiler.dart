import 'package:meta/meta.dart';

/// Native controls must complete before the Dart span callback runs.
@internal
abstract interface class NativeProfiler {
  String? get currentProfilerId;
  void start();
  void stop();
}
