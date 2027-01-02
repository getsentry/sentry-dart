// For some reason, this test is not working in the browser but that's OK, we
// don't support video recording anyway.
@TestOn('vm')
library;

import 'dart:async';
import 'dart:ui';

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart' as widgets;
import 'package:flutter_test/flutter_test.dart';
import 'package:sentry_flutter/sentry_flutter.dart';
import 'package:sentry_flutter/src/replay/replay_recorder.dart';
import 'package:sentry_flutter/src/replay/scheduled_recorder.dart';
import 'package:sentry_flutter/src/replay/scheduled_recorder_config.dart';
import 'package:sentry_flutter/src/screen_capture/recorder.dart';
import 'package:sentry_flutter/src/screen_capture/recorder_config.dart';

import '../mocks.dart';
import 'test_widget.dart';

void main() async {
  TestWidgetsFlutterBinding.ensureInitialized();

  // with `tester.binding.setSurfaceSize` you are setting the `logical resolution`
  // not the `device screen resolution`.
  // The `device screen resolution = logical resolution * devicePixelRatio`

  testWidgets('captures full resolution images - portrait', (tester) async {
    await tester.runAsync(() async {
      await tester.binding.setSurfaceSize(Size(20, 40));
      final fixture = await _Fixture.create(tester);

      //devicePixelRatio is 3.0 therefore the resolution multiplied by 3
      expect(await fixture.capture(), '60x120');
    });
  });

  testWidgets('captures full resolution images - landscape', (tester) async {
    await tester.runAsync(() async {
      await tester.binding.setSurfaceSize(Size(40, 20));
      final fixture = await _Fixture.create(tester);

      //devicePixelRatio is 3.0 therefore the resolution multiplied by 3
      expect(await fixture.capture(), '120x60');
    });
  });

  testWidgets('captures high resolution images - portrait', (tester) async {
    await tester.runAsync(() async {
      await tester.binding.setSurfaceSize(Size(20, 40));
      final targetResolution = SentryScreenshotQuality.high.targetResolution();
      final fixture = await _Fixture.create(
        tester,
        width: targetResolution,
        height: targetResolution,
      );

      expect(await fixture.capture(), '960x1920');
    });
  });

  testWidgets('captures high resolution images - landscape', (tester) async {
    await tester.runAsync(() async {
      await tester.binding.setSurfaceSize(Size(40, 20));
      final targetResolution = SentryScreenshotQuality.high.targetResolution();
      final fixture = await _Fixture.create(
        tester,
        width: targetResolution,
        height: targetResolution,
      );

      expect(await fixture.capture(), '1920x960');
    });
  });

  testWidgets('captures medium resolution images', (tester) async {
    await tester.runAsync(() async {
      await tester.binding.setSurfaceSize(Size(20, 40));
      final targetResolution = SentryScreenshotQuality.medium
          .targetResolution();
      final fixture = await _Fixture.create(
        tester,
        width: targetResolution,
        height: targetResolution,
      );

      expect(await fixture.capture(), '640x1280');
    });
  });

  testWidgets('captures low resolution images', (tester) async {
    await tester.runAsync(() async {
      await tester.binding.setSurfaceSize(Size(20, 40));
      final targetResolution = SentryScreenshotQuality.low.targetResolution();
      final fixture = await _Fixture.create(
        tester,
        width: targetResolution,
        height: targetResolution,
      );

      expect(await fixture.capture(), '427x854');
    });
  });

  testWidgets('skips capture when the boundary has no size', (tester) async {
    await tester.runAsync(() async {
      final targetResolution = SentryScreenshotQuality.high.targetResolution();
      final fixture = await _Fixture.createZeroSized(
        tester,
        width: targetResolution,
        height: targetResolution,
      );

      expect(await fixture.capture(), isNull);
    });
  });

  group('while a ${widgets.SnapshotWidget} shows a frozen snapshot', () {
    Future<void> pumpFrozenSnapshot(WidgetTester tester) => pumpTestElement(
      tester,
      children: [
        widgets.SnapshotWidget(
          controller: widgets.SnapshotController(allowSnapshotting: true),
          child: const widgets.Text('Frozen text'),
        ),
      ],
    );

    testWidgets('scheduled replay recorder skips the capture', (tester) async {
      await tester.runAsync(() async {
        await pumpFrozenSnapshot(tester);
        final sut = _RenderCountingRecorder(
          defaultTestOptions()..bindingUtils = TestBindingWrapper(),
        )..config = ScheduledScreenshotRecorderConfig(frameRate: 1);

        expect(await sut.capture<String?>((_) async => 'captured'), isNull);
        expect(sut.renderCount, 0);
      });
    });

    // The iOS SDK requests each frame and waits for it before requesting the
    // next one, so this recorder must always produce one.
    testWidgets('replay recorder still captures', (tester) async {
      await tester.runAsync(() async {
        await pumpFrozenSnapshot(tester);
        final sut = ReplayScreenshotRecorder(
          defaultTestOptions()..bindingUtils = TestBindingWrapper(),
        )..config = ScreenshotRecorderConfig();

        expect(await sut.capture<String?>((_) async => 'captured'), 'captured');
      });
    });

    testWidgets('screenshot recorder still captures', (tester) async {
      await tester.runAsync(() async {
        await pumpFrozenSnapshot(tester);
        final fixture = _Fixture();

        expect(await fixture.capture(), isNotNull);
      });
    });
  });

  testWidgets('handles a failed image render without escaping to the zone', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await pumpTestElement(tester);
      final sut = _FailingRenderRecorder(
        defaultTestOptions()
          ..bindingUtils = TestBindingWrapper()
          ..automatedTestMode = false,
      )..config = ScreenshotRecorderConfig();

      final uncaught = <Object>[];
      String? result;
      await runZonedGuarded(() async {
        result = await sut.capture<String?>((_) async => 'captured');
      }, (error, stackTrace) => uncaught.add(error));

      expect(uncaught, isEmpty);
      expect(result, isNull);
    });
  });

  testWidgets('propagates a failed image render in test-mode', (tester) async {
    await tester.runAsync(() async {
      await pumpTestElement(tester);
      final sut = _FailingRenderRecorder(
        defaultTestOptions()
          ..bindingUtils = TestBindingWrapper()
          ..automatedTestMode = true,
      )..config = ScreenshotRecorderConfig();

      await expectLater(
        sut.capture<String?>((_) async => 'captured'),
        throwsA(
          predicate(
            (Exception e) =>
                e.toString().contains('testing image render error'),
          ),
        ),
      );
    });
  });

  testWidgets('calls yieldToEventLoop between capture phases', (tester) async {
    await tester.runAsync(() async {
      await pumpTestElement(tester);
      final sut = _YieldTrackingRecorder(
        defaultTestOptions()..bindingUtils = TestBindingWrapper(),
      )..config = ScreenshotRecorderConfig();

      await sut.capture<void>((_) async {});

      expect(sut.yieldCount, 3);
    });
  });

  testWidgets('propagates errors in test-mode', (tester) async {
    final fixture = await _Fixture.create(tester);
    fixture.options
      ..automatedTestMode = true
      ..privacy.maskCallback<widgets.Stack>((el, widget) {
        throw Exception('testing masking error');
      });

    expect(
      fixture.capture,
      throwsA(
        predicate(
          (Exception e) => e.toString().contains('testing masking error'),
        ),
      ),
    );
  });

  testWidgets('does not propagate errors in real apps', (tester) async {
    final fixture = await _Fixture.create(tester);
    fixture.options
      ..automatedTestMode = false
      ..privacy.maskCallback<widgets.Stack>((el, widget) {
        throw Exception('testing masking error');
      });

    expect(await fixture.capture(), isNull);
  });
}

/// Extends [ReplayScreenshotRecorder] for its deferred `executeTask` — the
/// window in which an unobserved error on the image future escapes to the zone.
class _FailingRenderRecorder extends ReplayScreenshotRecorder {
  _FailingRenderRecorder(super.options);

  @override
  Future<Image> renderImage(
    RenderRepaintBoundary renderObject,
    double pixelRatio,
  ) async => throw Exception('testing image render error');
}

class _RenderCountingRecorder extends ScheduledScreenshotRecorder {
  _RenderCountingRecorder(super.options);

  var renderCount = 0;

  @override
  Future<Image> renderImage(
    RenderRepaintBoundary renderObject,
    double pixelRatio,
  ) {
    renderCount++;
    return super.renderImage(renderObject, pixelRatio);
  }
}

/// Verifies [ScreenshotRecorder.yieldToEventLoop] is invoked at each capture
/// phase boundary -- the hook web's recorder overrides to force real
/// macrotask yields (see #2897); other platforms rely on its no-op default.
class _YieldTrackingRecorder extends ScreenshotRecorder {
  _YieldTrackingRecorder(super.options);

  int yieldCount = 0;

  @override
  Future<void> yieldToEventLoop() {
    yieldCount++;
    return super.yieldToEventLoop();
  }
}

class _Fixture {
  late final ScreenshotRecorder sut = ScreenshotRecorder(
    options,
    config: recorderConfig,
  );
  late final options = defaultTestOptions()
    ..bindingUtils = TestBindingWrapper();
  late final recorderConfig = ScreenshotRecorderConfig(
    width: width,
    height: height,
  );
  final double? width;
  final double? height;

  _Fixture({this.width, this.height});

  static Future<_Fixture> create(
    WidgetTester tester, {
    double? width,
    double? height,
  }) async {
    final fixture = _Fixture(width: width, height: height);
    await pumpTestElement(tester);
    return fixture;
  }

  static Future<_Fixture> createZeroSized(
    WidgetTester tester, {
    double? width,
    double? height,
  }) async {
    final fixture = _Fixture(width: width, height: height);
    await pumpZeroSizedTestElement(tester);
    return fixture;
  }

  Future<String?> capture() => sut.capture<String?>((screenshot) {
    return Future.value("${screenshot.width}x${screenshot.height}");
  });
}
