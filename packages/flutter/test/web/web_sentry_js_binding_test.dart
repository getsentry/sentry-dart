@TestOn('browser')
library;

import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter_test/flutter_test.dart';
import 'package:sentry_flutter/src/version.dart';
import 'package:sentry_flutter/src/web/script_loader/sentry_script_loader.dart';
import 'package:sentry_flutter/src/web/sentry_js_binding.dart';
import 'package:sentry_flutter/src/web/sentry_js_bundle.dart';
import 'package:sentry_flutter/src/web/web_sentry_js_binding.dart';

import '../mocks.dart';

/// Test file for testing specific binding implementation such as caching.
/// Most of the other tests that involve the binding live in sentry_web_test.dart.
void main() {
  group(WebSentryJsBinding, () {
    late Fixture fixture;

    setUp(() {
      fixture = Fixture();
    });

    test(
      'getFilenameToDebugIdMap returns the cached result on subsequent calls',
      () async {
        final sut = await fixture.getSut();
        sut.init({});
        _globalThis['_sentryDebugIds'] = debugIdMap.jsify();

        final firstResult = sut.getFilenameToDebugIdMap();
        final cachedResult = sut.filenameToDebugIds;
        final secondResult = sut.getFilenameToDebugIdMap();

        expect(firstResult, isNotNull);
        expect(firstResult, cachedResult);
        expect(secondResult, cachedResult);
      },
    );

    test('sets the JS SDK name for native JS errors', () async {
      final sut = await fixture.getSut();
      sut.init({'dsn': fakeDsn});
      addTearDown(sut.close);

      const expectedMessage = 'native js captureException error';
      final processedEvent = await _captureNativeJsError(expectedMessage);
      final sdk = processedEvent['sdk'] as Map<dynamic, dynamic>?;
      final exception = processedEvent['exception'] as Map<dynamic, dynamic>?;
      final values = exception?['values'] as List<dynamic>?;
      final firstValue = values?.first as Map<dynamic, dynamic>?;

      expect(sdk, isNotNull);
      expect(sdk!['name'], 'sentry.javascript.browser.flutter');
      expect(firstValue?['value'], contains(expectedMessage));
    });

    test('attributes replay envelopes to the Flutter SDK', () async {
      final sut = await fixture.getSut(withReplay: true);
      final envelopes = _stubBaseTransport();
      sut.init({
        'dsn': fakeDsn,
        'replaysSessionSampleRate': 1.0,
        'integrations': [SentryJsIntegrationName.replay],
      });
      addTearDown(sut.close);

      final replayEnvelope = envelopes.next(_hasItem('replay_event'));
      await sut.flushReplay();
      final envelope = await replayEnvelope;

      final header = envelope[0] as Map<dynamic, dynamic>;
      final replayEvent = _itemPayload(envelope, 'replay_event');
      final expectedSdk = {
        'name': 'sentry.dart.flutter',
        'version': sdkVersion,
      };
      expect(header['sdk'], expectedSdk);
      expect(replayEvent['sdk'], containsPair('name', 'sentry.dart.flutter'));
      expect(replayEvent['sdk'], containsPair('version', sdkVersion));
    });

    test('keeps the JS SDK in JS error envelopes', () async {
      final sut = await fixture.getSut();
      final envelopes = _stubBaseTransport();
      sut.init({'dsn': fakeDsn});
      addTearDown(sut.close);

      final errorEnvelope = envelopes.next(_hasItem('event'));
      await _captureNativeJsError('native js envelope error');
      final envelope = await errorEnvelope;

      final header = envelope[0] as Map<dynamic, dynamic>;
      final event = _itemPayload(envelope, 'event');
      expect(header['sdk'], {
        'name': 'sentry.javascript.browser',
        'version': jsSdkVersion,
      });
      expect(
        event['sdk'],
        containsPair('name', 'sentry.javascript.browser.flutter'),
      );
      expect(event['sdk'], containsPair('version', jsSdkVersion));
    });

    test('httpContext integration adds the User-Agent to JS events', () async {
      final sut = await fixture.getSut();
      sut.init({
        'dsn': fakeDsn,
        'defaultIntegrations': [
          SentryJsIntegrationName.globalHandlers,
          SentryJsIntegrationName.httpContext,
        ],
      });
      addTearDown(sut.close);

      final processedEvent = await _captureNativeJsError('http context error');

      final request = processedEvent['request'] as Map<dynamic, dynamic>?;
      final headers = request?['headers'] as Map<dynamic, dynamic>?;
      expect(headers?['User-Agent'], isNotEmpty);
    });

    test('syncs scope data to captured JS events', () async {
      final sut = await fixture.getSut();
      sut.init({'dsn': fakeDsn});
      addTearDown(sut.close);

      sut.setUser({'id': 'fixture-id'});
      sut.addBreadcrumb({
        'message': 'fixture-breadcrumb',
        'category': 'fixture-category',
      });
      sut.setContext('fixture_context', {'value': 'context-value'});
      sut.setExtra('fixture_extra', 'extra-value');
      sut.setTag('fixture_tag', 'tag-value');

      final processedEvent = await _captureNativeJsError(
        'native js scope sync error',
      );
      final user = processedEvent['user'] as Map<dynamic, dynamic>?;
      final breadcrumbs = processedEvent['breadcrumbs'] as List<dynamic>?;
      final contexts = processedEvent['contexts'] as Map<dynamic, dynamic>?;
      final fixtureContext =
          contexts?['fixture_context'] as Map<dynamic, dynamic>?;
      final extra = processedEvent['extra'] as Map<dynamic, dynamic>?;
      final tags = processedEvent['tags'] as Map<dynamic, dynamic>?;
      final breadcrumb = breadcrumbs?.last as Map<dynamic, dynamic>?;

      expect(user?['id'], 'fixture-id');
      expect(breadcrumb?['message'], 'fixture-breadcrumb');
      expect(breadcrumb?['category'], 'fixture-category');
      expect(fixtureContext?['value'], 'context-value');
      expect(extra?['fixture_extra'], 'extra-value');
      expect(tags?['fixture_tag'], 'tag-value');
    });

    test(
      'createManualReplayCanvasIntegration exposes manual snapshot',
      () async {
        final sut = await fixture.getSut(withReplay: true);

        final integration =
            sut.createManualReplayCanvasIntegration() as JSObject?;

        expect(integration, isNotNull);
        expect(integration!['name'], 'ReplayCanvas'.toJS);
        expect(integration['snapshot'].typeofEquals('function'), isTrue);
        // Without it, the JS SDK samples canvases itself instead of waiting
        // for Dart to snapshot the shadow canvas.
        final canvasOptions = integration.callMethod<JSObject>(
          'getOptions'.toJS,
        );
        expect(canvasOptions['enableManualSnapshot'], true.toJS);
      },
    );

    // `blockAllMedia` doesn't cover <canvas>, so the replay integration must
    // block Flutter's real canvas explicitly (#2897).
    test(
      'replay integration blocks canvases except the shadow canvas',
      () async {
        final sut = await fixture.getSut(withReplay: true);
        sut.init({
          'dsn': fakeDsn,
          'replaysSessionSampleRate': 1.0,
          'integrations': [SentryJsIntegrationName.replay],
        });
        addTearDown(sut.close);

        final replay = _getReplayIntegration();
        final recordingOptions = replay!['_recordingOptions'] as JSObject;
        final blockSelector =
            (recordingOptions['blockSelector'] as JSString).toDart;

        expect(
          blockSelector,
          contains('canvas:not(#sentry-flutter-replay-canvas)'),
        );
      },
    );

    test(
      'replay integration drops the flutter-view DOM click breadcrumb',
      () async {
        final sut = await fixture.getSut(withReplay: true);
        sut.init({
          'dsn': fakeDsn,
          'replaysSessionSampleRate': 1.0,
          'integrations': [SentryJsIntegrationName.replay],
        });
        addTearDown(sut.close);

        final container = _getReplayIntegration()!['_replay'] as JSObject;
        final options = container.callMethod<JSObject>('getOptions'.toJS);
        final callback = options['beforeAddRecordingEvent'] as JSFunction;
        JSAny? apply(Map<String, Object?> event) =>
            callback.callAsFunction(null, event.jsify());

        Map<String, Object?> click(String tagName) => {
          'type': 5,
          'data': {
            'tag': 'breadcrumb',
            'payload': {
              'category': 'ui.click',
              'data': {
                'node': {'tagName': tagName},
              },
            },
          },
        };

        expect(apply(click('flutter-view')), isNull);
        expect(apply(click('button')), isNotNull);
        // 2 = rrweb `EventType.FullSnapshot`
        final snapshot = {'type': 2, 'data': <String, Object?>{}}.jsify();
        expect(
          jsIdentical(callback.callAsFunction(null, snapshot), snapshot),
          isTrue,
        );
      },
    );

    test(
      'replay records a fetch breadcrumb with a hint as a network request',
      () async {
        final sut = await fixture.getSut(withReplay: true);
        // Buffer mode, so the replay records without uploading anything.
        sut.init({
          'dsn': fakeDsn,
          'replaysOnErrorSampleRate': 1.0,
          'integrations': [SentryJsIntegrationName.replay],
        });
        addTearDown(sut.close);

        final container = _getReplayIntegration()!['_replay'] as JSObject;
        final options = container.callMethod<JSObject>('getOptions'.toJS);
        final beforeAddRecordingEvent =
            options['beforeAddRecordingEvent'] as JSFunction;
        final networkSpan = Completer<Map<dynamic, dynamic>>();
        options['beforeAddRecordingEvent'] = ((JSAny? event) {
          final payload = (event.dartify() as Map)['data']?['payload'];
          if (payload is Map &&
              payload['op'] == 'resource.fetch' &&
              !networkSpan.isCompleted) {
            networkSpan.complete(payload);
          }
          return beforeAddRecordingEvent.callAsFunction(null, event);
        }).toJS;

        // Replay drops events from more than 5 minutes ago.
        final end = DateTime.now().millisecondsSinceEpoch;
        final start = end - 250;
        sut.addReplayBreadcrumb(
          {
            'category': 'fetch',
            'data': {
              'url': 'https://example.com/api/items',
              'method': 'POST',
              'status_code': 201,
              'response_body_size': 34,
            },
          },
          hint: {
            'input': [
              'https://example.com/api/items',
              {'method': 'POST'},
            ],
            'startTimestamp': start,
            'endTimestamp': end,
          },
        );

        final span = await networkSpan.future.timeout(
          const Duration(seconds: 5),
        );
        expect(span['description'], 'https://example.com/api/items');
        expect(span['startTimestamp'], start / 1000);
        expect(span['endTimestamp'], end / 1000);
        final data = span['data'] as Map;
        expect(data['method'], 'POST');
        expect(data['statusCode'], 201);
        expect((data['response'] as Map)['size'], 34);
      },
    );

    test('emits replay breadcrumb hook', () async {
      final sut = await fixture.getSut();
      sut.init({'dsn': fakeDsn});
      addTearDown(sut.close);

      final client = _getClient();
      expect(client, isNotNull);

      final interceptedBreadcrumb = Completer<Map<dynamic, dynamic>>();
      final JSFunction callback = ((JSAny? breadcrumb) {
        if (breadcrumb == null || interceptedBreadcrumb.isCompleted) {
          return;
        }
        interceptedBreadcrumb.complete(
          (breadcrumb as JSObject).dartify() as Map<dynamic, dynamic>,
        );
      }).toJS;
      client!.on('beforeAddBreadcrumb'.toJS, callback);

      sut.addReplayBreadcrumb({
        'message': 'fixture-replay-breadcrumb',
        'category': 'default',
      });

      final breadcrumb = await interceptedBreadcrumb.future.timeout(
        const Duration(seconds: 5),
      );
      expect(breadcrumb['message'], 'fixture-replay-breadcrumb');
      expect(breadcrumb['category'], 'default');
    });

    test('removes scope data from captured JS events', () async {
      final sut = await fixture.getSut();
      sut.init({'dsn': fakeDsn});
      addTearDown(sut.close);

      sut.setUser({'id': 'fixture-id'});
      sut.setUser(null);
      sut.addBreadcrumb({'message': 'fixture-breadcrumb'});
      sut.clearBreadcrumbs();
      sut.setContext('fixture_context', {'value': 'context-value'});
      sut.removeContext('fixture_context');
      sut.setExtra('fixture_extra', 'extra-value');
      sut.removeExtra('fixture_extra');
      sut.setTag('fixture_tag', 'tag-value');
      sut.removeTag('fixture_tag');

      final processedEvent = await _captureNativeJsError(
        'native js scope removal error',
      );
      final user = processedEvent['user'] as Map<dynamic, dynamic>?;
      final breadcrumbs = processedEvent['breadcrumbs'] as List<dynamic>?;
      final contexts = processedEvent['contexts'] as Map<dynamic, dynamic>?;
      final extra = processedEvent['extra'] as Map<dynamic, dynamic>?;
      final tags = processedEvent['tags'] as Map<dynamic, dynamic>?;

      expect(user?['id'], isNull);
      expect(breadcrumbs, anyOf(isNull, isEmpty));
      expect(contexts?['fixture_context'], isNull);
      expect(extra?['fixture_extra'], isNull);
      expect(tags?['fixture_tag'], isNull);
    });
  });
}

class Fixture {
  final options = defaultTestOptions();

  Future<WebSentryJsBinding> getSut({bool withReplay = false}) async {
    final loader = SentryScriptLoader(options: options);
    await loader.loadWebSdk(withReplay ? debugReplayScripts : debugScripts);
    return WebSentryJsBinding();
  }
}

@JS('globalThis')
external JSObject get _globalThis;

@JS('Sentry.getClient')
external SentryJsClient? _getClient();

@JS()
@staticInterop
class SentryJsClient {
  external factory SentryJsClient();
}

extension _SentryJsClientExtension on SentryJsClient {
  external void on(JSString event, JSFunction callback);
}

Future<Map<dynamic, dynamic>> _captureNativeJsError(String expectedMessage) {
  final client = _getClient();
  if (client == null) {
    throw StateError('Sentry client is not registered');
  }

  final interceptedEvent = Completer<Map<dynamic, dynamic>>();
  void completeFailure(String message) {
    if (!interceptedEvent.isCompleted) {
      interceptedEvent.completeError(StateError(message));
    }
  }

  final JSFunction beforeSendEventCallback = ((JSAny? event, JSAny? _) {
    if (interceptedEvent.isCompleted) {
      return;
    }
    if (event == null) {
      completeFailure('beforeSendEvent callback received a null event.');
      return;
    }
    if (!event.isA<JSObject>()) {
      completeFailure(
        'beforeSendEvent callback received a non-JSObject event.',
      );
      return;
    }

    final eventMap = (event as JSObject).dartify() as Map<dynamic, dynamic>;
    final exception = eventMap['exception'];
    if (exception is! Map) {
      completeFailure("beforeSendEvent event is missing an 'exception' map.");
      return;
    }

    final values = exception['values'];
    if (values is! List || values.isEmpty) {
      completeFailure(
        "beforeSendEvent event exception map is missing a non-empty 'values' list.",
      );
      return;
    }

    final firstValue = values.first;
    if (firstValue is! Map) {
      completeFailure(
        "beforeSendEvent event exception values first item is not a map.",
      );
      return;
    }

    final value = firstValue['value'];
    if (value == null) {
      completeFailure("beforeSendEvent event is missing exception 'value'.");
      return;
    }

    if (!value.toString().contains(expectedMessage)) {
      completeFailure(
        "beforeSendEvent exception value does not contain '$expectedMessage'. Actual: '$value'",
      );
      return;
    }

    interceptedEvent.complete(eventMap);
  }).toJS;
  client.on('beforeSendEvent'.toJS, beforeSendEventCallback);

  final sentry = _globalThis['Sentry'] as JSObject?;
  final jsError = _globalThis.callMethod('Error'.toJS, expectedMessage.toJS);
  sentry!.callMethod('captureException'.toJS, jsError);

  return interceptedEvent.future.timeout(const Duration(seconds: 5));
}

@JS('Sentry.getReplay')
external JSObject? _getReplayIntegration();

/// Replaces the JS SDK's fetch transport with one that records the
/// envelopes it's given instead of sending them.
_SentEnvelopes _stubBaseTransport() {
  final sentry = _globalThis['Sentry'] as JSObject;
  final original = sentry['makeFetchTransport'];
  addTearDown(() => sentry['makeFetchTransport'] = original);

  final envelopes = _SentEnvelopes();
  sentry['makeFetchTransport'] = ((JSAny? _) {
    final transport = JSObject();
    transport['send'] = ((JSAny? envelope) {
      envelopes.add(envelope.dartify() as List<dynamic>);
      return Future<JSAny?>.value({'statusCode': 200}.jsify()).toJS;
    }).toJS;
    transport['flush'] = (([JSAny? _]) {
      return Future<JSAny?>.value(true.toJS).toJS;
    }).toJS;
    return transport;
  }).toJS;
  return envelopes;
}

class _SentEnvelopes {
  final _sent = <List<dynamic>>[];
  final _waiting = <(bool Function(List<dynamic>), Completer<List<dynamic>>)>[];

  void add(List<dynamic> envelope) {
    _sent.add(envelope);
    for (final (where, completer) in _waiting) {
      if (!completer.isCompleted && where(envelope)) {
        completer.complete(envelope);
      }
    }
  }

  /// The first envelope, sent before or after this call, that matches
  /// [where].
  Future<List<dynamic>> next(bool Function(List<dynamic>) where) {
    final completer = Completer<List<dynamic>>();
    final sent = _sent.where(where);
    if (sent.isNotEmpty) {
      completer.complete(sent.first);
    } else {
      _waiting.add((where, completer));
    }
    return completer.future.timeout(const Duration(seconds: 10));
  }
}

bool Function(List<dynamic>) _hasItem(String type) =>
    (envelope) => _items(envelope).any((item) => item[0]['type'] == type);

Map<dynamic, dynamic> _itemPayload(List<dynamic> envelope, String type) =>
    _items(envelope).firstWhere((item) => item[0]['type'] == type)[1]
        as Map<dynamic, dynamic>;

Iterable<List<dynamic>> _items(List<dynamic> envelope) =>
    (envelope[1] as List<dynamic>).cast<List<dynamic>>();
