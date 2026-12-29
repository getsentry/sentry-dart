import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:sentry_flutter/sentry_flutter.dart';
import 'package:sentry_flutter/src/debug_images/web_load_debug_images_integration.dart';

import '../fixtures/integration_fixture.dart';

void main() {
  group('$LoadWebDebugImagesIntegration', () {
    test(
      'appends JavaScript images without shifting Wasm frame indices',
      () async {
        final fixture = IntegrationTestFixture(
          LoadWebDebugImagesIntegration.new,
        );
        final wasm = DebugImage(type: 'wasm');
        final js = DebugImage(type: 'sourcemap');
        when(
          fixture.binding.loadDebugImages(any),
        ).thenAnswer((_) async => [js]);
        await fixture.registerIntegration();
        final event = SentryEvent(
          debugMeta: DebugMeta(images: [wasm]),
          threads: [
            SentryThread(
              stacktrace: SentryStackTrace(
                frames: [SentryStackFrame(platform: 'native')],
              ),
            ),
          ],
        );

        await fixture.options.eventProcessors.single.apply(event, Hint());

        expect(event.debugMeta!.images, [wasm, js]);
      },
    );
  });
}
