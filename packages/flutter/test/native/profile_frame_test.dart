import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:sentry_flutter/src/native/cocoa/profile_frame.dart';

void main() {
  FrameTiming timing(int build, int raster, {int delay = 0, int gap = 0}) {
    final start = 100 + delay;
    return FrameTiming(
      vsyncStart: 100,
      buildStart: start,
      buildFinish: start + build,
      rasterStart: start + build + gap,
      rasterFinish: start + build + gap + raster,
      rasterFinishWallTime: 1700000000000000,
    );
  }

  test('ignores pipelined or late frames when both phases meet budget', () {
    expect(
      profileFrame(timing(10000, 10000, delay: 800000, gap: 90000), 60),
      isNull,
    );
  });

  test('flags a raster stall at the engine completion time', () {
    expect(profileFrame(timing(1000, 20000, gap: 200), 60), {
      'endUs': 1700000000000000,
      'durationUs': 21200,
      'frozen': false,
      'hz': 60.0,
    });
  });

  test('uses the display budget and the frozen boundary', () {
    expect(profileFrame(timing(8333, 500), 120), isNull);
    expect(profileFrame(timing(8334, 500), 120)?['frozen'], false);
    expect(profileFrame(timing(500, 699999), 60)?['frozen'], false);
    expect(profileFrame(timing(700000, 500), 60)?['frozen'], true);
    expect(profileFrame(timing(20000, 500), 0), isNull);
  });
}
