// ignore_for_file: invalid_use_of_internal_member

import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sentry_flutter/sentry_flutter.dart';
import 'package:sentry_flutter/src/screen_capture/widget_filter.dart';

import '../mocks.dart';
import 'test_widget.dart';

// Note: these tests predate existance of `SentryMaskingConfig` which now
// takes care of the decision making whether something is masked or not.
// We'll keep these tests although they're not unit-tests anymore.
void main() async {
  TestWidgetsFlutterBinding.ensureInitialized();
  final otherBundle = TestAssetBundle();
  final capturedLogs = <MockLogItem>[];
  final colorScheme = WidgetFilterColorScheme(
    defaultMask: Colors.white,
    defaultTextMask: Colors.green,
    background: Colors.red,
  );

  setUp(() {
    capturedLogs.clear();
    SentryInternalLogger.configure(
      isEnabled: true,
      minLevel: SentryLevel.debug,
      logOutput:
          ({
            required String name,
            required SentryLevel level,
            required String message,
            Object? error,
            StackTrace? stackTrace,
          }) {
            capturedLogs.add(
              MockLogItem(
                level,
                message,
                exception: error,
                stackTrace: stackTrace,
              ),
            );
          },
    );
  });

  tearDown(() {
    SentryInternalLogger.configure(isEnabled: false);
  });

  final createSut =
      ({
        bool redactImages = false,
        bool redactText = false,
        RuntimeChecker? runtimeChecker,
      }) {
        final privacyOptions = SentryPrivacyOptions()
          ..maskAllImages = redactImages
          ..maskAllText = redactText;
        capturedLogs.clear();
        final maskingConfig = privacyOptions.buildMaskingConfig(
          runtimeChecker ?? RuntimeChecker(),
        );
        return WidgetFilter(maskingConfig);
      };

  boundsRect(WidgetFilterItem item) =>
      '${item.bounds.width.floor()}x${item.bounds.height.floor()}';

  group('redact text', () {
    testWidgets('redacts the correct number of elements', (tester) async {
      final sut = createSut(redactText: true);
      final element = await pumpTestElement(tester);
      sut.obscure(
        context: element,
        root: element.renderObject as RenderRepaintBoundary,
        colorScheme: colorScheme,
      );
      expect(sut.items.length, 7);
    });

    testWidgets('does not redact text when disabled', (tester) async {
      final sut = createSut(redactText: false);
      final element = await pumpTestElement(tester);
      sut.obscure(
        context: element,
        root: element.renderObject as RenderRepaintBoundary,
        colorScheme: colorScheme,
      );
      expect(sut.items.length, 0);
    });

    testWidgets('does not redact elements that are outside the screen', (
      tester,
    ) async {
      final sut = createSut(redactText: true);
      final element = await pumpTestElement(tester);
      sut.obscure(
        context: element,
        root: element.renderObject as RenderRepaintBoundary,
        bounds: Rect.fromLTRB(0, 0, 100, 100),
        colorScheme: colorScheme,
      );
      expect(sut.items.length, 1);
    });

    testWidgets('correctly determines sizes', (tester) async {
      final sut = createSut(redactText: true);
      final element = await pumpTestElement(tester);
      sut.obscure(
        context: element,
        root: element.renderObject as RenderRepaintBoundary,
        colorScheme: colorScheme,
      );
      expect(sut.items.length, 7);
      expect(
        sut.items.map(boundsRect),
        unorderedEquals([
          '624x48',
          '169x20',
          '800x192',
          '800x24',
          '800x24',
          '50x20',
          '144x16',
        ]),
      );
    });
  });

  group('redact images', () {
    testWidgets('redacts the correct number of elements', (tester) async {
      final sut = createSut(redactImages: true);
      final element = await pumpTestElement(tester);
      sut.obscure(
        context: element,
        root: element.renderObject as RenderRepaintBoundary,
        colorScheme: colorScheme,
      );
      expect(sut.items.length, 3);
    });

    for (final newAssetImage in [AssetImage.new, ExactAssetImage.new]) {
      group('${newAssetImage('icon.png').runtimeType}', () {
        void testBundle(
          String description, {
          AssetBundle? explicit,
          AssetBundle? inherited,
          required bool masked,
        }) {
          testWidgets(description, (tester) async {
            final sut = createSut(redactImages: true);
            final image = Image(
              image: newAssetImage('icon.png', bundle: explicit),
              width: 24,
              height: 24,
              errorBuilder: (_, _, _) => const SizedBox.square(dimension: 24),
            );
            final element = await pumpTestElement(
              tester,
              children: [
                if (inherited != null)
                  DefaultAssetBundle(bundle: inherited, child: image)
                else
                  image,
              ],
            );
            sut.obscure(
              context: element,
              root: element.renderObject as RenderRepaintBoundary,
              colorScheme: colorScheme,
            );
            expect(sut.items, masked ? hasLength(1) : isEmpty);
          });
        }

        testBundle('uses the root bundle by default', masked: false);
        testBundle(
          'masks an inherited custom bundle',
          inherited: otherBundle,
          masked: true,
        );
        testBundle(
          'prefers an explicit root bundle',
          explicit: rootBundle,
          inherited: otherBundle,
          masked: false,
        );
        testBundle(
          'prefers an explicit custom bundle',
          explicit: otherBundle,
          inherited: rootBundle,
          masked: true,
        );
        testBundle(
          'recognizes a wrapped root bundle',
          inherited: SentryAssetBundle(),
          masked: false,
        );
        testBundle(
          'masks a wrapped custom bundle',
          inherited: SentryAssetBundle(bundle: otherBundle),
          masked: true,
        );
      });
    }

    testWidgets('does not redact text when disabled', (tester) async {
      final sut = createSut(redactImages: false);
      final element = await pumpTestElement(tester);
      sut.obscure(
        context: element,
        root: element.renderObject as RenderRepaintBoundary,
        colorScheme: colorScheme,
      );
      expect(sut.items.length, 0);
    });

    testWidgets('does not redact elements that are outside the screen', (
      tester,
    ) async {
      final sut = createSut(redactImages: true);
      final element = await pumpTestElement(tester);
      sut.obscure(
        context: element,
        root: element.renderObject as RenderRepaintBoundary,
        bounds: Rect.fromLTRB(0, 0, 500, 100),
        colorScheme: colorScheme,
      );
      expect(sut.items.length, 1);
    });

    testWidgets('correctly determines sizes', (tester) async {
      final sut = createSut(redactImages: true);
      final element = await pumpTestElement(tester);
      sut.obscure(
        context: element,
        root: element.renderObject as RenderRepaintBoundary,
        colorScheme: colorScheme,
      );
      expect(sut.items.length, 3);
      expect(boundsRect(sut.items[0]), '1x1');
      expect(boundsRect(sut.items[1]), '1x1');
      expect(boundsRect(sut.items[2]), '50x20');
    });
  });

  testWidgets('respects $SentryMask', (tester) async {
    final sut = createSut(redactText: false, redactImages: false);
    final element = await pumpTestElement(
      tester,
      children: [
        SentryMask(Padding(padding: EdgeInsets.all(100), child: Text('foo'))),
      ],
    );
    sut.obscure(
      context: element,
      root: element.renderObject as RenderRepaintBoundary,
      colorScheme: colorScheme,
    );
    expect(sut.items.length, 1);
    expect(boundsRect(sut.items[0]), '344x248');
  });

  testWidgets('respects $SentryUnmask', (tester) async {
    final sut = createSut(redactText: true, redactImages: true);
    final element = await pumpTestElement(
      tester,
      children: [
        SentryUnmask(Text('foo')),
        SentryUnmask(newImage()),
        SentryUnmask(SentryMask(Text('foo'))),
      ],
    );
    sut.obscure(
      context: element,
      root: element.renderObject as RenderRepaintBoundary,
      colorScheme: colorScheme,
    );
    expect(sut.items, isEmpty);
  });

  testWidgets('obscureElementOrParent', (tester) async {
    final sut = createSut(redactText: true);
    final element = await pumpTestElement(
      tester,
      children: [Padding(padding: EdgeInsets.all(100), child: Text('foo'))],
    );
    sut.obscure(
      context: element,
      root: element.renderObject as RenderRepaintBoundary,
      colorScheme: colorScheme,
    );
    expect(sut.items.length, 1);
    expect(boundsRect(sut.items[0]), '144x48');
    sut.throwInObscure = true;
    sut.obscure(
      context: element,
      root: element.renderObject as RenderRepaintBoundary,
      colorScheme: colorScheme,
    );
    expect(sut.items.length, 1);
    expect(boundsRect(sut.items[0]), '344x248');
  });

  group('warning on sensitive widgets', () {
    assert(MockRuntimeCheckerBuildMode.values.length == 3);
    for (final buildMode in MockRuntimeCheckerBuildMode.values) {
      testWidgets(buildMode.name, (tester) async {
        final sut = createSut(
          redactText: true,
          runtimeChecker: MockRuntimeChecker(buildMode: buildMode),
        );
        final element = await pumpTestElement(
          tester,
          children: [CustomPasswordWidget()],
        );
        sut.obscure(
          context: element,
          root: element.renderObject as RenderRepaintBoundary,
          colorScheme: colorScheme,
        );
        final logMessages = capturedLogs
            .where((item) => item.level == SentryLevel.warning)
            .map((item) => item.message)
            .toList();

        if (buildMode == MockRuntimeCheckerBuildMode.debug) {
          expect(
            logMessages,
            anyElement(
              contains(
                'name matches widgets that should usually be masked because they may contain sensitive data',
              ),
            ),
          );
        } else {
          expect(logMessages, isEmpty);
        }
      });
    }
  });

  group('under a $SnapshotWidget painter transform', () {
    Future<Element> pumpScaled(
      WidgetTester tester, {
      required List<double> scales,
    }) async {
      Widget child = const Stack(
        children: [
          Positioned(
            left: 0,
            top: 0,
            child: SentryMask(SizedBox(width: 100, height: 40)),
          ),
        ],
      );
      for (final scale in scales.reversed) {
        child = SnapshotWidget(
          controller: SnapshotController(),
          painter: _CenterScalePainter(scale),
          child: child,
        );
      }
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Center(
            child: RepaintBoundary(
              child: SizedBox(width: 400, height: 400, child: child),
            ),
          ),
        ),
      );
      return tester.element(find.byType(RepaintBoundary).first);
    }

    testWidgets('masks the scaled position', (tester) async {
      final sut = createSut();
      final element = await pumpScaled(tester, scales: [0.5]);
      sut.obscure(
        context: element,
        root: element.renderObject as RenderRepaintBoundary,
        colorScheme: colorScheme,
      );
      expect(sut.items.map((item) => item.bounds), [
        const Rect.fromLTWH(100, 100, 50, 20),
      ]);
    });

    testWidgets('composes nested transforms', (tester) async {
      final sut = createSut();
      final element = await pumpScaled(tester, scales: [0.5, 0.5]);
      sut.obscure(
        context: element,
        root: element.renderObject as RenderRepaintBoundary,
        colorScheme: colorScheme,
      );
      expect(sut.items.map((item) => item.bounds), [
        const Rect.fromLTWH(150, 150, 25, 10),
      ]);
    });

    group('with a painter that retains its layer', () {
      final pushes = <String, _RetainedPush>{
        'pushClipRect': (context, offset, bounds, painter, oldLayer) =>
            context.pushClipRect(
              true,
              offset,
              bounds,
              painter,
              oldLayer: oldLayer as ClipRectLayer?,
            ),
        'pushClipRRect': (context, offset, bounds, painter, oldLayer) =>
            context.pushClipRRect(
              true,
              offset,
              bounds,
              RRect.fromRectAndRadius(bounds, const Radius.circular(8)),
              painter,
              oldLayer: oldLayer as ClipRRectLayer?,
            ),
        'pushClipRSuperellipse': (context, offset, bounds, painter, oldLayer) =>
            context.pushClipRSuperellipse(
              true,
              offset,
              bounds,
              RSuperellipse.fromRectAndRadius(bounds, const Radius.circular(8)),
              painter,
              oldLayer: oldLayer as ClipRSuperellipseLayer?,
            ),
        'pushClipPath': (context, offset, bounds, painter, oldLayer) =>
            context.pushClipPath(
              true,
              offset,
              bounds,
              Path()..addRect(bounds),
              painter,
              oldLayer: oldLayer as ClipPathLayer?,
            ),
        'pushColorFilter': (context, offset, bounds, painter, oldLayer) =>
            context.pushColorFilter(
              offset,
              const ColorFilter.mode(Colors.transparent, BlendMode.dst),
              painter,
              oldLayer: oldLayer as ColorFilterLayer?,
            ),
        'pushOpacity': (context, offset, bounds, painter, oldLayer) =>
            context.pushOpacity(
              offset,
              200,
              painter,
              oldLayer: oldLayer as OpacityLayer?,
            ),
        'pushTransform': (context, offset, bounds, painter, oldLayer) =>
            context.pushTransform(
              true,
              offset,
              Matrix4.diagonal3Values(0.5, 0.5, 1),
              painter,
              oldLayer: oldLayer as TransformLayer?,
            ),
        'pushLayer': (context, offset, bounds, painter, oldLayer) {
          final layer = oldLayer ?? OffsetLayer();
          context.pushLayer(layer, painter, offset);
          return layer;
        },
      };

      for (final MapEntry(key: name, value: push) in pushes.entries) {
        testWidgets('keeps the layer of $name in the frame', (tester) async {
          final painter = _RetainingPainter(push);
          addTearDown(painter.dispose);
          await tester.pumpWidget(
            Directionality(
              textDirection: TextDirection.ltr,
              child: Center(
                child: RepaintBoundary(
                  child: SizedBox(
                    width: 400,
                    height: 400,
                    child: SnapshotWidget(
                      controller: SnapshotController(),
                      painter: painter,
                      child: const ColoredBox(color: Colors.blue),
                    ),
                  ),
                ),
              ),
            ),
          );
          final element = tester.element(find.byType(RepaintBoundary).first);
          final layer = painter.layer!;
          final parent = layer.parent;
          final children = [layer.firstChild, layer.lastChild];

          createSut().obscure(
            context: element,
            root: element.renderObject as RenderRepaintBoundary,
            colorScheme: colorScheme,
          );

          expect(layer.parent, same(parent));
          expect([layer.firstChild, layer.lastChild], children);
          expect(children, everyElement(isNotNull));
        });
      }
    });
  });

  group('an offscreen $SnapshotWidget', () {
    testWidgets('does not report a frozen snapshot', (tester) async {
      // A snapshot nobody can see must not make the recorder skip the frame.
      final controller = SnapshotController(allowSnapshotting: true);
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Center(
            child: RepaintBoundary(
              child: SizedBox(
                width: 400,
                height: 400,
                child: ClipRect(
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Positioned(
                        left: 1000,
                        top: 0,
                        child: SnapshotWidget(
                          controller: controller,
                          child: const SizedBox(width: 100, height: 40),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      final element = tester.element(find.byType(RepaintBoundary).first);

      final sut = createSut();
      sut.obscure(
        context: element,
        root: element.renderObject as RenderRepaintBoundary,
        colorScheme: colorScheme,
      );

      expect(sut.items, isEmpty);
      expect(sut.hasFrozenSnapshot, isFalse);
    });
  });

  group('during a $ZoomPageTransitionsBuilder push', () {
    const outgoingKey = ValueKey('outgoing');
    const incomingKey = ValueKey('incoming');
    const outgoingPageKey = ValueKey('outgoing page');
    const incomingPageKey = ValueKey('incoming page');

    Widget page(Key pageKey, Key key, Offset position) => ColoredBox(
      key: pageKey,
      color: Colors.white,
      child: Stack(
        children: [
          Positioned(
            left: position.dx,
            top: position.dy,
            child: SentryMask(SizedBox(key: key, width: 100, height: 40)),
          ),
        ],
      ),
    );

    /// Pushes a page and stops partway through the zoom.
    Future<Element> pumpMidZoom(
      WidgetTester tester, {
      required bool allowSnapshotting,
    }) async {
      final navigatorKey = GlobalKey<NavigatorState>();
      final builder = ZoomPageTransitionsBuilder(
        allowSnapshotting: allowSnapshotting,
      );
      await tester.pumpWidget(
        RepaintBoundary(
          child: MaterialApp(
            navigatorKey: navigatorKey,
            // Pumping a different builder must not lerp from the previous.
            themeAnimationDuration: Duration.zero,
            theme: ThemeData(
              pageTransitionsTheme: PageTransitionsTheme(
                builders: {
                  for (final platform in TargetPlatform.values)
                    platform: builder,
                },
              ),
            ),
            home: page(outgoingPageKey, outgoingKey, const Offset(20, 60)),
          ),
        ),
      );
      unawaited(
        navigatorKey.currentState!.push(
          MaterialPageRoute<void>(
            builder: (_) =>
                page(incomingPageKey, incomingKey, const Offset(200, 300)),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      return tester.element(find.byType(RepaintBoundary).first);
    }

    WidgetFilter obscure(Element element) {
      final sut = createSut();
      sut.obscure(
        context: element,
        root: element.renderObject as RenderRepaintBoundary,
        colorScheme: colorScheme,
      );
      return sut;
    }

    List<Rect> boundsOf(Iterable<WidgetFilterItem> items) =>
        items.map((item) => item.bounds).toList();

    /// Where [key]'s box is actually painted relative to [root], read from
    /// the layer tree. Only valid without snapshotting, which paints the
    /// page into a detached image instead.
    Rect paintedRect(WidgetTester tester, Key key, RenderObject root) {
      final box = tester.renderObject<RenderBox>(find.byKey(key));
      var boundary = box as RenderObject;
      while (!boundary.isRepaintBoundary) {
        boundary = boundary.parent!;
      }
      final layers = <ContainerLayer>[];
      for (
        ContainerLayer? layer = boundary.debugLayer as ContainerLayer;
        layer != null && layer != root.debugLayer;
        layer = layer.parent
      ) {
        layers.add(layer);
      }
      final transform = Matrix4.identity();
      for (final layer in layers.reversed) {
        layer.applyTransform(layer.firstChild, transform);
      }
      transform.multiply(box.getTransformTo(boundary));
      return MatrixUtils.transformRect(transform, box.paintBounds);
    }

    testWidgets('masks both pages where they are painted', (tester) async {
      final element = await pumpMidZoom(tester, allowSnapshotting: false);
      final root = element.renderObject!;
      final incoming = paintedRect(tester, incomingKey, root);
      final outgoing = paintedRect(tester, outgoingKey, root);
      // Guard against a vacuous pass: the zoom must be mid-scale.
      expect(incoming.size, isNot(const Size(100, 40)));
      expect(outgoing.size, isNot(const Size(100, 40)));

      expect(
        boundsOf(obscure(element).items),
        unorderedEquals([
          rectMoreOrLessEquals(incoming),
          rectMoreOrLessEquals(outgoing),
        ]),
      );
    });

    testWidgets('without snapshotting reports no frozen snapshot', (
      tester,
    ) async {
      final sut = obscure(await pumpMidZoom(tester, allowSnapshotting: false));

      expect(sut.hasFrozenSnapshot, isFalse);
    });

    group(
      'with snapshotting',
      () {
        testWidgets('reports a frozen snapshot', (tester) async {
          final sut = obscure(
            await pumpMidZoom(tester, allowSnapshotting: true),
          );

          expect(sut.hasFrozenSnapshot, isTrue);
        });

        testWidgets('covers both pages with the background', (tester) async {
          // The snapshots are frozen images, so content that moves under them
          // can't be tracked: each page is covered whole instead.
          final element = await pumpMidZoom(tester, allowSnapshotting: false);
          final root = element.renderObject!;
          final incoming = paintedRect(tester, incomingPageKey, root);
          final outgoing = paintedRect(tester, outgoingPageKey, root);

          final sut = obscure(
            await pumpMidZoom(tester, allowSnapshotting: true),
          );

          Matcher contains(Rect rect) => predicate<Rect>(
            (cover) => cover.expandToInclude(rect) == cover,
            'contains $rect',
          );
          expect(
            boundsOf(
              sut.items.where((item) => item.color == colorScheme.background),
            ),
            unorderedMatches([contains(incoming), contains(outgoing)]),
          );
        });

        testWidgets('leaves no pixel of a masked incoming page uncovered', (
          tester,
        ) async {
          // The outgoing page isn't snapshotted, so its cover can't hide
          // where the incoming snapshot is drawn.
          const sensitive = Color(0xff9c27b0);
          final navigatorKey = GlobalKey<NavigatorState>();
          await tester.pumpWidget(
            RepaintBoundary(
              child: MaterialApp(
                navigatorKey: navigatorKey,
                theme: ThemeData(
                  pageTransitionsTheme: PageTransitionsTheme(
                    builders: {
                      for (final platform in TargetPlatform.values)
                        platform: const ZoomPageTransitionsBuilder(),
                    },
                  ),
                ),
                onGenerateRoute: (_) => MaterialPageRoute<void>(
                  allowSnapshotting: false,
                  builder: (_) => const ColoredBox(color: Colors.white),
                ),
              ),
            ),
          );
          unawaited(
            navigatorKey.currentState!.push(
              MaterialPageRoute<void>(
                builder: (_) => const SentryMask(ColoredBox(color: sensitive)),
              ),
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 100));
          final element = tester.element(find.byType(RepaintBoundary).first);
          final root = element.renderObject as RenderRepaintBoundary;
          final items = obscure(element).items;
          final pixelRatio = tester.view.devicePixelRatio;

          final pixels = await tester.runAsync(() async {
            final frame = await root.toImage(pixelRatio: pixelRatio);
            final recorder = ui.PictureRecorder();
            final canvas = Canvas(recorder)
              ..drawImage(frame, Offset.zero, Paint())
              ..scale(pixelRatio);
            for (final item in items) {
              canvas.drawRect(item.bounds, Paint()..color = item.color);
            }
            final masked = await recorder.endRecording().toImage(
              frame.width,
              frame.height,
            );
            final bytes = await masked.toByteData();
            frame.dispose();
            masked.dispose();
            return bytes!.buffer.asUint32List();
          });

          // The bytes are RGBA, so each little-endian word reads as ABGR.
          final argb = sensitive.toARGB32();
          final abgr =
              (argb & 0xff00ff00) | (argb >> 16 & 0xff) | (argb & 0xff) << 16;
          expect(pixels!.where((pixel) => pixel == abgr).length, 0);
        });

        testWidgets('masks both pages on top of the covers', (tester) async {
          final withoutSnapshots = boundsOf(
            obscure(await pumpMidZoom(tester, allowSnapshotting: false)).items,
          );

          final items = obscure(
            await pumpMidZoom(tester, allowSnapshotting: true),
          ).items;
          final firstMask = items.indexWhere(
            (item) => item.color != colorScheme.background,
          );

          expect(
            items.take(firstMask).map((item) => item.color),
            everyElement(colorScheme.background),
          );
          expect(boundsOf(items.skip(firstMask)), [
            for (final rect in withoutSnapshots) rectMoreOrLessEquals(rect),
          ]);
        });
      },
      // Flutter does not snapshot zooms on web.
      skip: kIsWeb,
    );

    testWidgets('on web covers nothing, as Flutter paints the zoom live', (
      tester,
    ) async {
      final withoutSnapshots = boundsOf(
        obscure(await pumpMidZoom(tester, allowSnapshotting: false)).items,
      );

      final sut = obscure(await pumpMidZoom(tester, allowSnapshotting: true));

      expect(sut.hasFrozenSnapshot, isFalse);
      expect(boundsOf(sut.items), [
        for (final rect in withoutSnapshots) rectMoreOrLessEquals(rect),
      ]);
      expect(
        sut.items.where((item) => item.color == colorScheme.background),
        isEmpty,
      );
    }, skip: !kIsWeb);
  });
}

/// Scales the child by [scale] around the center while painting, like
/// Flutter's zoom page transition does.
class _CenterScalePainter extends SnapshotPainter {
  _CenterScalePainter(this.scale);

  final double scale;

  @override
  void paint(
    PaintingContext context,
    Offset offset,
    Size size,
    PaintingContextCallback painter,
  ) {
    final center = size.center(Offset.zero);
    final transform = Matrix4.translationValues(center.dx, center.dy, 0)
      ..scaleByDouble(scale, scale, 1, 1)
      ..translateByDouble(-center.dx, -center.dy, 0, 1);
    context.pushTransform(true, offset, transform, painter);
  }

  @override
  void paintSnapshot(
    PaintingContext context,
    Offset offset,
    Size size,
    ui.Image image,
    Size sourceSize,
    double pixelRatio,
  ) {}

  @override
  bool shouldRepaint(covariant _CenterScalePainter oldPainter) =>
      oldPainter.scale != scale;
}

typedef _RetainedPush =
    ContainerLayer? Function(
      PaintingContext context,
      Offset offset,
      Rect bounds,
      PaintingContextCallback painter,
      ContainerLayer? oldLayer,
    );

/// Paints its child through [push], reusing the layer of the previous paint
/// like render objects do with their `oldLayer`.
class _RetainingPainter extends SnapshotPainter {
  _RetainingPainter(this.push);

  final _RetainedPush push;
  final _handle = LayerHandle<ContainerLayer>();

  ContainerLayer? get layer => _handle.layer;

  @override
  void paint(
    PaintingContext context,
    Offset offset,
    Size size,
    PaintingContextCallback painter,
  ) {
    _handle.layer = push(context, offset, offset & size, painter, layer);
  }

  @override
  void paintSnapshot(
    PaintingContext context,
    Offset offset,
    Size size,
    ui.Image image,
    Size sourceSize,
    double pixelRatio,
  ) {}

  @override
  bool shouldRepaint(covariant _RetainingPainter oldPainter) => false;

  @override
  void dispose() {
    _handle.layer = null;
    super.dispose();
  }
}

class TestAssetBundle extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) async {
    return ByteData(0);
  }
}

class CustomPasswordWidget extends Column {
  const CustomPasswordWidget({super.key});
}
