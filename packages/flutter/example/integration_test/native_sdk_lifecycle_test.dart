// ignore_for_file: invalid_use_of_internal_member, depend_on_referenced_packages, experimental_member_use

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:jni/jni.dart';
import 'package:sentry_flutter/sentry_flutter.dart';
import 'package:sentry_flutter/src/native/java/binding.dart' as native;

import 'utils.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  group('SentryFlutter native lifecycle', () {
    tearDown(Sentry.close);

    testWidgets(
      'profiles synchronous work and cancels a pending stop on restart',
      (tester) async {
        // Flutter resets the lifecycle state between tests. iOS only starts
        // a new trace profile while the app is resumed.
        binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        final server = await _EnvelopeServer.start();
        addTearDown(server.close);
        await restoreFlutterOnErrorAfter(() async {
          await SentryFlutter.init((options) {
            options.dsn = server.dsn;
            // Auto-instrumentation must not start a recording before this root.
            const roots = {'synchronous work', 'second root', 'overlap'};
            options.tracesSampler = (context) =>
                roots.contains(context.spanContext.name) ? 1.0 : 0.0;
            options.profiling.sessionSampleRate = 1;
            options.profiling.lifecycle = SentryProfileLifecycle.trace;
          });
        });

        expect(Sentry.currentHub.options.profiler!.currentProfilerId, isNull);
        late final String profilerId;
        Sentry.startSpanSync('synchronous work', (root) {
          final id = root.attributes['sentry.profiler_id']?.value;
          expect(id, matches(RegExp(r'^[0-9a-f]{32}$')));
          profilerId = id as String;
          Sentry.startSpanSync('nested work', (child) {
            expect(child.attributes['sentry.profiler_id']?.value, id);
          });
        });

        // Restart in the same turn. The old ID stays visible while a stop is
        // pending, so wait for Cocoa to deliver the chunk before checking it.
        final second = Sentry.startInactiveSpan('second root');
        try {
          expect(second.attributes['sentry.profiler_id']?.value, profilerId);
          final overlap = Sentry.startInactiveSpan('overlap', parentSpan: null);
          expect(overlap.attributes['sentry.profiler_id']?.value, profilerId);
          overlap.end();
          await server
              .profileChunk(profilerId)
              .timeout(const Duration(seconds: 90));
          // Delivery can race Cocoa's stop at the end of the chunk. Require
          // the same recording to stay active after the upload.
          for (var i = 0; i < 5; i++) {
            await Future<void>.delayed(const Duration(milliseconds: 100));
            expect(
              Sentry.currentHub.options.profiler!.currentProfilerId,
              profilerId,
            );
          }
        } finally {
          second.end();
        }
      },
      timeout: const Timeout(Duration(minutes: 2)),
      skip: !Platform.isIOS && !Platform.isMacOS,
    );

    testWidgets('links a Dart span to the active Cocoa profiler', (
      tester,
    ) async {
      await restoreFlutterOnErrorAfter(() async {
        await SentryFlutter.init((options) {
          options.dsn = fakeDsn;
          options.tracesSampleRate = 1;
          options.profiling.sessionSampleRate = 1;
        });
      });

      await SentryFlutter.startProfiler();
      try {
        final span = Sentry.startInactiveSpan('profiled work');
        span.end();
        expect(
          span.attributes['sentry.profiler_id']?.value,
          matches(RegExp(r'^[0-9a-f]{32}$')),
        );
      } finally {
        await SentryFlutter.stopProfiler();
      }
    }, skip: !Platform.isIOS && !Platform.isMacOS);

    testWidgets('keeps native reporting enabled across detach and reattach', (
      tester,
    ) async {
      await restoreFlutterOnErrorAfter(() async {
        await SentryFlutter.init((options) {
          options.dsn = fakeDsn;
          options.debug = true;
        }, appRunner: () async {});
      });
      expect(native.Sentry.isEnabled, isTrue);

      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.detached);
      await tester.pump();
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();

      expect(native.Sentry.isEnabled, isTrue);
      final eventId = using((arena) {
        final message = 'Native capture after reattach'.toJString()
          ..releasedBy(arena);
        final id = native.Sentry.captureMessage(message)..releasedBy(arena);
        return id.toString$1().use((value) => value?.toDartString());
      });
      expect(eventId, isNotNull);
      expect(eventId, isNot(const SentryId.empty().toString()));
    }, skip: !Platform.isAndroid);
  });
}

/// Receives the envelopes the native SDK sends to a local DSN.
class _EnvelopeServer {
  _EnvelopeServer._(this._server) {
    _server.listen(_receive);
  }

  static Future<_EnvelopeServer> start() async =>
      _EnvelopeServer._(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));

  final HttpServer _server;
  final _envelopes = <String>[];
  final _received = StreamController<String>.broadcast();

  String get dsn => 'http://abc@127.0.0.1:${_server.port}/1';

  /// Completes once Cocoa uploads a profile chunk for [profilerId].
  Future<void> profileChunk(String profilerId) {
    bool matches(String envelope) =>
        envelope.contains('"profile_chunk"') && envelope.contains(profilerId);
    if (_envelopes.any(matches)) return Future.value();
    return _received.stream.firstWhere(matches);
  }

  Future<void> close() async {
    await _server.close(force: true);
    await _received.close();
  }

  Future<void> _receive(HttpRequest request) async {
    final body =
        request.headers.value(HttpHeaders.contentEncodingHeader) == 'gzip'
        ? gzip.decoder.bind(request)
        : request;
    final envelope = await utf8.decoder.bind(body).join();
    await request.response.close();
    _envelopes.add(envelope);
    _received.add(envelope);
  }
}
