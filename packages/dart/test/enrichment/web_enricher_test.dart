@TestOn('browser')
library;

import 'package:sentry/sentry.dart';
import 'package:sentry/src/enrichment/web_enricher_event_processor.dart';
import 'package:sentry/src/platform/mock_platform.dart';
import 'package:sentry/src/platform/web_platform_context_provider.dart';
import 'package:test/test.dart';
import 'package:web/web.dart' as web;

import '../mocks.dart';
import '../test_utils.dart';

// can be tested on command line with
// `dart test -p chrome --name web_enricher`
void main() {
  group('web_enricher', () {
    late Fixture fixture;

    setUp(() {
      fixture = Fixture();
    });

    test('add path as transaction if transaction is null', () async {
      var enricher = fixture.getSut();
      final event = await enricher.apply(SentryEvent(), Hint());

      expect(event?.transaction, isNotNull);
    });

    test("don't overwrite transaction", () async {
      var enricher = fixture.getSut();
      final event = await enricher.apply(
        SentryEvent(transaction: 'foobar'),
        Hint(),
      );

      expect(event?.transaction, 'foobar');
    });

    test('add request with user-agent header', () async {
      var enricher = fixture.getSut();
      final event = await enricher.apply(SentryEvent(), Hint());

      expect(event?.request?.headers['User-Agent'], isNotNull);
      expect(event?.request?.url, isNotNull);
    });

    group('page URL fallback', () {
      late String pageUrl;

      setUp(() {
        final originalUrl = web.window.location.href;
        final history = web.window.history;
        final originalState = history.state;
        addTearDown(() => history.replaceState(originalState, '', originalUrl));
        pageUrl = '${web.window.location.origin}/app';
      });

      // HttpSanitizer drops the port, so compare by path.

      for (final hash in ['#/session/test-id', '#/org-login?invite=test-id']) {
        test(
          'drops query and fragment $hash when sendDefaultPii is false',
          () async {
            web.window.history.replaceState(
              null,
              '',
              '$pageUrl?source=test$hash',
            );
            final enricher = fixture.getSut();

            final event = await enricher.apply(SentryEvent(), Hint());

            expect(event?.request?.url, endsWith('/app'));
            expect(event?.request?.queryString, isNull);
            expect(event?.request?.fragment, isNull);
          },
        );
      }

      test('keeps query and fragment when sendDefaultPii is true', () async {
        web.window.history.replaceState(
          null,
          '',
          '$pageUrl?source=test#/session/test-id',
        );
        final enricher = fixture.getSut(sendDefaultPii: true);

        final event = await enricher.apply(SentryEvent(), Hint());

        expect(event?.request?.url, endsWith('/app'));
        expect(event?.request?.queryString, 'source=test');
        expect(event?.request?.fragment, '/session/test-id');
      });

      test(
        'keeps an explicit request URL when sendDefaultPii is false',
        () async {
          final enricher = fixture.getSut();

          final event = await enricher.apply(
            SentryEvent(request: SentryRequest(url: 'https://a.test/p?q=1')),
            Hint(),
          );

          expect(event?.request?.url, 'https://a.test/p');
          expect(event?.request?.queryString, 'q=1');
        },
      );
    });

    test('adds header to request if request already exists', () async {
      var event = SentryEvent(
        request: SentryRequest(url: 'foo.bar', headers: {'foo': 'bar'}),
      );
      var enricher = fixture.getSut();
      event = (await enricher.apply(event, Hint()))!;

      expect(event.request?.headers['User-Agent'], isNotNull);
      expect(event.request?.headers['foo'], 'bar');
      expect(event.request?.url, 'foo.bar');
    });

    test('does not add auth headers to request', () async {
      var event = SentryEvent(
        request: SentryRequest(
          url: 'foo.bar',
          headers: {'Authorization': 'foo', 'authorization': 'bar'},
        ),
      );
      var enricher = fixture.getSut();
      event = (await enricher.apply(event, Hint()))!;

      expect(event.request?.headers['Authorization'], isNull);
      expect(event.request?.headers['authorization'], isNull);
    });

    test('user-agent is not overridden if already present', () async {
      var event = SentryEvent(
        request: SentryRequest(
          url: 'foo.bar',
          headers: {'User-Agent': 'best browser agent'},
        ),
      );
      var enricher = fixture.getSut();
      event = (await enricher.apply(event, Hint()))!;

      expect(event.request?.headers['User-Agent'], 'best browser agent');
      expect(event.request?.url, 'foo.bar');
    });

    test('adds device and os', () async {
      var enricher = fixture.getSut();
      final event = await enricher.apply(SentryEvent(), Hint());

      expect(event?.contexts.device, isNotNull);
    });

    test('adds Dart context', () async {
      final enricher = fixture.getSut();
      final event = await enricher.apply(SentryEvent(), Hint());

      final dartContext = event?.contexts['dart_context'];
      expect(dartContext, isNotNull);
      expect(dartContext['compile_mode'], isNotNull);
    });

    test('device has screendensity', () async {
      var enricher = fixture.getSut();
      final event = await enricher.apply(SentryEvent(), Hint());

      expect(event?.contexts.device?.screenDensity, isNotNull);
    });

    test('culture has timezone', () async {
      var enricher = fixture.getSut();
      final event = await enricher.apply(SentryEvent(), Hint());

      expect(event?.contexts.culture?.timezone, isNotNull);
    });

    test('does not override event', () async {
      final fakeEvent = SentryEvent(
        contexts: Contexts(
          device: SentryDevice(
            online: false,
            memorySize: 200,
            orientation: SentryOrientation.landscape,
            screenHeightPixels: 1080,
            screenWidthPixels: 1920,
            screenDensity: 2,
          ),
          operatingSystem: SentryOperatingSystem(name: 'sentry_os'),
          culture: SentryCulture(timezone: 'foo_timezone'),
        ),
      );

      final enricher = fixture.getSut();

      final event = await enricher.apply(fakeEvent, Hint());

      // contexts.device
      expect(event?.contexts.device?.online, fakeEvent.contexts.device?.online);
      expect(
        event?.contexts.device?.memorySize,
        fakeEvent.contexts.device?.memorySize,
      );
      expect(
        event?.contexts.device?.orientation,
        fakeEvent.contexts.device?.orientation,
      );
      expect(
        event?.contexts.device?.screenHeightPixels,
        fakeEvent.contexts.device?.screenHeightPixels,
      );
      expect(
        event?.contexts.device?.screenWidthPixels,
        fakeEvent.contexts.device?.screenWidthPixels,
      );
      expect(
        event?.contexts.device?.screenDensity,
        fakeEvent.contexts.device?.screenDensity,
      );
      // contexts.culture
      expect(
        event?.contexts.culture?.timezone,
        fakeEvent.contexts.culture?.timezone,
      );
      // contexts.operatingSystem
      expect(
        event?.contexts.operatingSystem?.name,
        fakeEvent.contexts.operatingSystem?.name,
      );
    });

    test('$WebEnricherEventProcessor gets added on init', () async {
      late SentryOptions sentryOptions;
      await Sentry.init((options) {
        options.dsn = fakeDsn;
        sentryOptions = options;
      });
      await Sentry.close();

      expect(
        sentryOptions.eventProcessors.map((e) => e.runtimeType.toString()),
        contains('$WebEnricherEventProcessor'),
      );
    });

    test('SafeNavigationGetterExtensions safely accesses deviceMemory', () {
      // Test that the extension can safely access deviceMemory without throwing
      final navigator = web.window.navigator;

      // This should not throw an exception even if deviceMemory is not supported
      final deviceMemory = navigator.safeDeviceMemory;

      // deviceMemory can be null if not supported by the browser
      // or a double value if supported
      expect(deviceMemory == null || deviceMemory > 0, isTrue);
    });
  });
}

class Fixture {
  WebEnricherEventProcessor getSut({bool sendDefaultPii = false}) {
    final options = defaultTestOptions()
      ..sendDefaultPii = sendDefaultPii
      ..platform = MockPlatform.fuchsia(); // Does not have native integration
    return WebEnricherEventProcessor(
      web.window,
      options,
      WebPlatformContextProvider(web.window),
    );
  }
}
