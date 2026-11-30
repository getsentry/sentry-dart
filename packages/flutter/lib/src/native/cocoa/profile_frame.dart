import 'dart:math' show max;
import 'dart:ui';

/// Returns a continuous-profile measurement for an over-budget engine phase.
Map<String, Object>? profileFrame(FrameTiming timing, double refreshRate) {
  if (!refreshRate.isFinite || refreshRate <= 0) return null;
  final build = timing.buildDuration.inMicroseconds;
  final raster = timing.rasterDuration.inMicroseconds;
  final longest = max(build, raster);
  if (longest * refreshRate <= Duration.microsecondsPerSecond) return null;

  final start = timing.timestampInMicroseconds(FramePhase.buildStart);
  final end = timing.timestampInMicroseconds(FramePhase.rasterFinish);
  final wallEnd = timing.timestampInMicroseconds(
    FramePhase.rasterFinishWallTime,
  );
  if (start <= 0 || end < start || wallEnd <= 0 || build < 0 || raster < 0) {
    return null;
  }
  return {
    'endUs': wallEnd,
    'durationUs': end - start,
    'frozen': longest >= 700000,
    'hz': refreshRate,
  };
}
