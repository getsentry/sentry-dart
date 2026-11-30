// ignore_for_file: invalid_use_of_internal_member

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:integration_test/integration_test.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

/// Verifies on Android, iOS, and macOS that captured network request/response
/// detail (bodies and headers) travels only in the breadcrumb hint and stays
/// off the breadcrumb synced to the native scope and off regular events.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  const fakeDsn = 'https://abc@def.ingest.sentry.io/1234567';
  const requestSecret = 'request-secret-value';
  const responseSecret = 'response-secret-value';
  const requestBodySecret = 'hunter2';
  const responseBodySecret = 'response-body-secret';
  const requestBody = '{"password":"$requestBodySecret"}';
  const responseBody = '{"token":"$responseBodySecret"}';
  const secrets = [
    requestSecret,
    responseSecret,
    requestBodySecret,
    responseBodySecret,
  ];
  // Platforms whose native `loadContexts` returns the scope's breadcrumbs.
  final supported = Platform.isAndroid || Platform.isIOS || Platform.isMacOS;

  group('Replay network details', () {
    late Fixture fixture;

    setUp(() async {
      fixture = Fixture(responseBody, responseSecret);
      await fixture.start(fakeDsn);
    });

    tearDown(() async {
      await fixture.dispose();
    });

    test('are captured and passed via the breadcrumb hint', () async {
      await fixture.post(requestSecret, requestBody);

      final hint = fixture.httpBreadcrumbHint;
      expect(hint, isNotNull);
      final request = hint!.get(TypeCheckHint.replayNetworkRequestDetail);
      final response = hint.get(TypeCheckHint.replayNetworkResponseDetail);
      expect(jsonEncode(request), contains(requestBodySecret));
      expect(jsonEncode(request).toLowerCase(), contains(requestSecret));
      expect(jsonEncode(response), contains(responseBodySecret));
      expect(jsonEncode(response).toLowerCase(), contains(responseSecret));
    }, skip: !supported);

    test('stay off the native breadcrumb and regular events', () async {
      await fixture.post(requestSecret, requestBody);

      final breadcrumb = await fixture.nativeHttpBreadcrumb();
      final breadcrumbJson = jsonEncode(breadcrumb).toLowerCase();
      for (final secret in secrets) {
        expect(breadcrumbJson, isNot(contains(secret)));
      }

      await Sentry.captureException(Exception('regular event'));
      final event = jsonEncode(fixture.events.last.toJson()).toLowerCase();
      for (final secret in secrets) {
        expect(event, isNot(contains(secret)));
      }
    }, skip: !supported);
  });
}

class Fixture {
  Fixture(this._responseBody, this._responseSecret);

  final String _responseBody;
  final String _responseSecret;
  final events = <SentryEvent>[];
  Hint? httpBreadcrumbHint;
  late final HttpServer _server;
  late final http.Client _client;

  Uri get _url => Uri.parse('http://127.0.0.1:${_server.port}/data');

  Future<void> start(String dsn) async {
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server.listen((request) async {
      await request.drain<void>();
      request.response
        ..headers.contentType = ContentType.json
        ..headers.set('x-response-secret', _responseSecret)
        ..write(_responseBody);
      await request.response.close();
    });

    await SentryFlutter.init((options) {
      options
        ..dsn = dsn
        ..sendDefaultPii = true
        ..automatedTestMode = true
        ..beforeBreadcrumb = (breadcrumb, hint) {
          if (breadcrumb?.category == 'http') {
            httpBreadcrumbHint = hint;
          }
          return breadcrumb;
        }
        ..beforeSend = (event, hint) {
          events.add(event);
          return null;
        };
      // Replay itself stays off: capturing only needs the allow list.
      options.replay
        ..networkDetailAllowUrls.add('127.0.0.1')
        ..networkCaptureBodies = true
        ..networkRequestHeaders.add('x-request-secret')
        ..networkResponseHeaders.add('x-response-secret');
    });
    _client = SentryHttpClient(client: http.Client());
  }

  Future<void> post(String requestSecret, String body) async {
    final response = await _client.post(
      _url,
      headers: {
        'content-type': 'application/json',
        'x-request-secret': requestSecret,
      },
      body: body,
    );
    expect(response.statusCode, 200);
  }

  /// The native scope's breadcrumb for the request, once it got there.
  Future<Map<dynamic, dynamic>> nativeHttpBreadcrumb() async {
    // The breadcrumb's URL is sanitized and doesn't include the port.
    final breadcrumbUrl = '${_url.scheme}://${_url.host}${_url.path}';
    final deadline = DateTime.now().add(const Duration(seconds: 10));
    while (DateTime.now().isBefore(deadline)) {
      final contexts = await SentryFlutter.native?.loadContexts();
      final breadcrumbs = (contexts?['breadcrumbs'] as List?)?.cast<Map>();
      final found = breadcrumbs?.where(
        (crumb) =>
            crumb['category'] == 'http' &&
            (crumb['data'] as Map?)?['url'] == breadcrumbUrl,
      );
      if (found != null && found.isNotEmpty) return found.last;
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    fail('No native http breadcrumb after 10s');
  }

  Future<void> dispose() async {
    _client.close();
    await _server.close(force: true);
    await Sentry.close();
  }
}
