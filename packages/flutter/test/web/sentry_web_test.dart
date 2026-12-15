@TestOn('browser')
library;

import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';
import 'dart:ui' show Rect;

import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:sentry/src/envelope/sentry_envelope_header.dart';
import 'package:sentry/src/envelope/sentry_envelope_item_header.dart';
import 'package:sentry_flutter/sentry_flutter.dart';
import 'package:sentry_flutter/src/native/utils/data_normalizer.dart';
import 'package:sentry_flutter/src/replay/replay_config.dart';
import 'package:sentry_flutter/src/web/script_loader/sentry_script_loader.dart';
import 'package:sentry_flutter/src/web/sentry_js_binding.dart';
import 'package:sentry_flutter/src/web/sentry_js_bundle.dart';
import 'package:sentry_flutter/src/web/replay/web_replay_event_processor.dart';
import 'package:sentry_flutter/src/web/replay/web_replay_canvas_bridge.dart';
import 'package:sentry_flutter/src/web/sentry_web.dart';
import 'package:sentry_flutter/src/sessions/web_session_handler.dart';
import 'package:web/web.dart' as web;

import '../mocks.dart';
import '../mocks.mocks.dart';

void main() {
  group(SentryWeb, () {
    late SentryFlutterOptions options;
    late Hub hub;

    setUp(() {
      hub = MockHub();
      options = defaultTestOptions();
    });

    group('with real binding', () {
      late SentryWeb sut;
      late SentryJsBinding binding;

      setUp(() async {
        final loader = SentryScriptLoader(options: options);
        await loader.loadWebSdk(debugScripts);
        binding = createJsBinding();
        sut = SentryWeb(binding, options);
      });

      tearDown(() async {
        await sut.close();
      });

      test('init: options mapped to JS SDK', () async {
        const expectedDsn = 'https://random@def.ingest.sentry.io/1234567';
        const expectedRelease = 'my-random-release';
        const expectedSampleRate = 0.2;
        const expectedEnv = 'my-random-env';
        const expectedDist = '999';
        const expectedAttachStacktrace = false;
        const expectedMaxBreadcrumbs = 1000;
        const expectedDebug = true;

        options.dsn = expectedDsn;
        options.release = expectedRelease;
        options.sampleRate = expectedSampleRate;
        options.environment = expectedEnv;
        options.dist = expectedDist;
        options.attachStacktrace = expectedAttachStacktrace;
        options.maxBreadcrumbs = expectedMaxBreadcrumbs;
        options.debug = expectedDebug;

        // quick check that Sentry is not initialized first
        expect(() => binding.getJsOptions()['dsn'], throwsA(anything));

        await sut.init(hub);

        final jsOptions = binding.getJsOptions();

        expect(jsOptions['dsn'], expectedDsn);
        expect(jsOptions['release'], expectedRelease);
        expect(jsOptions['sampleRate'], expectedSampleRate);
        expect(jsOptions['environment'], expectedEnv);
        expect(jsOptions['dist'], expectedDist);
        expect(jsOptions['attachStacktrace'], expectedAttachStacktrace);
        expect(jsOptions['maxBreadcrumbs'], expectedMaxBreadcrumbs);
        expect(jsOptions['debug'], expectedDebug);
        expect(jsOptions['defaultIntegrations'].length, 3);
        expect(
          jsOptions['defaultIntegrations'][0].toString(),
          contains('name: GlobalHandlers'),
        );
        expect(
          jsOptions['defaultIntegrations'][1].toString(),
          contains('name: Dedupe'),
        );
        // Adds the User-Agent, from which Sentry derives browser and OS.
        expect(
          jsOptions['defaultIntegrations'][2].toString(),
          contains('name: HttpContext'),
        );
      });

      test(
        'uses restrictive JS collection defaults when PII is disabled',
        () async {
          await sut.init(hub);
          final sentry = _globalThis['Sentry'] as JSObject;
          final client = sentry.callMethod<JSObject>('getClient'.toJS);
          final collection = client
              .callMethod<JSObject>('getDataCollectionOptions'.toJS)
              .dartify();
          expect(collection, {
            'userInfo': false,
            'cookies': false,
            'httpHeaders': {
              'request': {
                'deny': ['forwarded', '-ip', 'remote-', 'via', '-user'],
              },
              'response': {
                'deny': ['forwarded', '-ip', 'remote-', 'via', '-user'],
              },
            },
            'httpBodies': <String>[],
            'urlQueryParams': false,
            'graphQL': {'document': false, 'variables': false},
            'genAI': {'inputs': false, 'outputs': false},
            'mcp': {'inputs': true, 'outputs': true},
            'databaseQueryData': false,
            'queues': false,
            'stackFrameVariables': true,
            'frameContextLines': 5,
          });
        },
      );

      test('allows JS collection when PII is enabled', () async {
        options.sendDefaultPii = true;
        await sut.init(hub);
        final sentry = _globalThis['Sentry'] as JSObject;
        final client = sentry.callMethod<JSObject>('getClient'.toJS);
        final collection = client
            .callMethod<JSObject>('getDataCollectionOptions'.toJS)
            .dartify();
        expect(collection, {
          'userInfo': true,
          'cookies': true,
          'httpHeaders': {'request': true, 'response': true},
          'httpBodies': [
            'incomingRequest',
            'outgoingRequest',
            'incomingResponse',
            'outgoingResponse',
          ],
          'urlQueryParams': true,
          'graphQL': {'document': true, 'variables': true},
          'genAI': {'inputs': true, 'outputs': true},
          'mcp': {'inputs': true, 'outputs': true},
          'databaseQueryData': true,
          'queues': true,
          'stackFrameVariables': true,
          'frameContextLines': 5,
        });
      });

      for (final sendDefaultPii in <bool?>[null, false, true]) {
        test(
          'gates IP and page URL collection on JS errors with sendDefaultPii=$sendDefaultPii',
          () async {
            final originalUrl = web.window.location.href;
            final history = web.window.history;
            final originalState = history.state;
            addTearDown(
              () => history.replaceState(originalState, '', originalUrl),
            );
            final pageUrl = '${web.window.location.origin}/app';
            final fullUrl = '$pageUrl?source=test#/org-login?invite=test-id';
            history.replaceState(null, '', fullUrl);

            if (sendDefaultPii != null) {
              options.sendDefaultPii = sendDefaultPii;
            }
            await sut.init(hub);

            final sentry = _globalThis['Sentry'] as JSObject;
            final client = sentry.callMethod<JSObject>('getClient'.toJS);
            final event = Completer<Map<dynamic, dynamic>>();
            client.callMethod<JSAny?>(
              'on'.toJS,
              'beforeEnvelope'.toJS,
              ((JSArray captured) {
                final envelope = captured.dartify() as List;
                event.complete(
                  ((envelope[1] as List).first as List)[1]
                      as Map<dynamic, dynamic>,
                );
              }).toJS,
            );
            final error = _globalThis.callMethod<JSObject>(
              'Error'.toJS,
              'PII regression'.toJS,
            );
            sentry.callMethod<JSAny?>('captureException'.toJS, error);

            final captured = await event.future.timeout(
              const Duration(seconds: 5),
            );
            final sdk = captured['sdk'] as Map<dynamic, dynamic>;
            expect(
              (captured['request'] as Map)['url'],
              sendDefaultPii == true ? fullUrl : pageUrl,
            );
            expect(
              (sdk['settings'] as Map)['infer_ip'],
              sendDefaultPii == true ? 'auto' : 'never',
            );
          },
        );
      }

      for (final jsFirst in [true, false]) {
        test(
          'keeps mixed JS and Dart errors unhandled with jsFirst=$jsFirst',
          () async {
            options.release = 'session-test';
            await sut.init(hub);
            await sut.startSession();
            final sentry = _globalThis['Sentry'] as JSObject;
            final client = sentry.callMethod<JSObject>('getClient'.toJS);
            final sessions = <Map<dynamic, dynamic>>[];
            client.callMethod<JSAny?>(
              'on'.toJS,
              'beforeSendSession'.toJS,
              ((JSObject session) {
                sessions.add(session.dartify() as Map<dynamic, dynamic>);
              }).toJS,
            );
            final sent = Completer<void>();
            client.callMethod<JSAny?>(
              'on'.toJS,
              'beforeEnvelope'.toJS,
              ((JSArray envelope) {
                final items = (envelope.dartify() as List)[1] as List;
                if (((items.first as List).first as Map)['type'] == 'event') {
                  sent.complete();
                }
              }).toJS,
            );
            final event = SentryEvent(
              exceptions: [
                SentryException(
                  type: 'test',
                  value: 'test',
                  mechanism: Mechanism(type: 'test', handled: false),
                ),
              ],
            );
            Future<void> captureJsError() async {
              sentry.callMethod<JSAny?>(
                'captureEvent'.toJS,
                event.toJson().jsify(),
              );
              await sent.future.timeout(const Duration(seconds: 5));
            }

            final handler = WebSessionHandler(sut);
            if (jsFirst) {
              await captureJsError();
              await handler.updateSessionFromEvent(event);
            } else {
              await handler.updateSessionFromEvent(event);
              await captureJsError();
            }
            expect(sessions, hasLength(1));
            expect(sessions.single['status'], 'unhandled');
            expect(sessions.single['errors'], 1);
            expect((await sut.getSession())?['status'], 'unhandled');
          },
        );
      }

      test('options getter returns the original options', () {
        expect(sut.options, same(options));
      });

      test('native features are not supported', () {
        expect(sut.supportsLoadContexts, isFalse);
        expect(sut.supportsReplay, isFalse);
      });

      test(
        'replay is supported when a replay sample rate is set and web replay is enabled',
        () {
          options.replay.onErrorSampleRate = 1.0;
          options.replay.enableWebReplay = true;

          expect(sut.supportsReplay, isTrue);
        },
      );

      test('replay is not supported when web replay is not enabled', () {
        options.replay.sessionSampleRate = 1.0;
        options.replay.onErrorSampleRate = 1.0;

        expect(sut.supportsReplay, isFalse);
      });

      test(
        'init logs that replay is skipped when web replay is not enabled',
        () async {
          final logger = MockLogger()..captureInternalLogs();
          addTearDown(
            // ignore: invalid_use_of_internal_member
            () => SentryInternalLogger.configure(isEnabled: false),
          );
          options.replay.onErrorSampleRate = 1.0;

          await sut.init(hub);

          expect(
            logger.items.where(
              (item) => item.message.contains('enableWebReplay'),
            ),
            hasLength(1),
          );
          expect(binding.getJsOptions()['replaysOnErrorSampleRate'], isNull);
        },
      );

      test('capturing envelope is supported', () {
        expect(sut.supportsCaptureEnvelope, isTrue);
      });

      test('can send envelope without throwing', () async {
        await sut.init(hub);

        await sut.captureStructuredEnvelope(
          SentryEnvelope.fromEvent(
            SentryEvent(),
            SdkVersion(name: 'test', version: '0'),
          ),
        );
      });

      // The JS SDK's Replay turns a buffering replay into a session from this
      // hook, when an error carrying its replay ID is sent.
      test('reports sent events to the JS afterSendEvent hook', () async {
        await sut.init(hub);
        // Events are only collected for the hook when replay is enabled; set
        // after init so the JS SDK doesn't need the replay bundle.
        options.replay.onErrorSampleRate = 1.0;
        options.replay.enableWebReplay = true;
        final sentEventIds = <String>[];
        final sent = Completer<void>();
        final client = (_globalThis['Sentry'] as JSObject).callMethod<JSObject>(
          'getClient'.toJS,
        );
        client.callMethod<JSAny?>(
          'on'.toJS,
          'afterSendEvent'.toJS,
          ((JSObject event, JSAny? response) {
            sentEventIds.add((event['event_id'] as JSString).toDart);
            if (!sent.isCompleted) sent.complete();
          }).toJS,
        );
        final event = SentryEvent();

        await sut.captureStructuredEnvelope(
          SentryEnvelope.fromEvent(
            event,
            SdkVersion(name: 'test', version: '0'),
          ),
        );
        await sent.future.timeout(const Duration(seconds: 10));

        expect(sentEventIds, [event.eventId.toString()]);
      });

      test('logs an error when the JS SDK fails to send an envelope', () async {
        final logger = MockLogger()..captureInternalLogs();
        addTearDown(
          // ignore: invalid_use_of_internal_member
          () => SentryInternalLogger.configure(isEnabled: false),
        );
        await sut.init(hub);
        final client = (_globalThis['Sentry'] as JSObject).callMethod<JSObject>(
          'getClient'.toJS,
        );
        // A throwing beforeEnvelope listener rejects client.sendEnvelope();
        // the JS transport itself resolves on send failures.
        void throwingListener(JSAny? envelope) =>
            throw StateError('beforeEnvelope failed');
        final unsubscribe = client.callMethod<JSFunction>(
          'on'.toJS,
          'beforeEnvelope'.toJS,
          throwingListener.toJS,
        );
        addTearDown(() => unsubscribe.callAsFunction());

        await sut.captureStructuredEnvelope(
          SentryEnvelope.fromEvent(
            SentryEvent(),
            SdkVersion(name: 'test', version: '0'),
          ),
        );
        await Future<void>.delayed(Duration.zero);

        expect(
          logger.items.where(
            (item) =>
                item.level == SentryLevel.error &&
                item.message.contains('failed to send envelope'),
          ),
          hasLength(1),
        );
      });

      test(
        'loadDebugImages returns null if no debug ids are available',
        () async {
          await sut.init(hub);
          _globalThis['_sentryDebugIds'] = null;

          final frames = [
            SentryStackFrame(absPath: 'http://127.0.0.1:8080/main.dart.js'),
          ];
          final stackTrace = SentryStackTrace(frames: frames);
          final images = await sut.loadDebugImages(stackTrace);

          expect(images, isNull);
        },
      );

      test(
        'loadDebugImages returns null if no matching absPath or filename',
        () async {
          await sut.init(hub);
          _globalThis['_sentryDebugIds'] = debugIdMap.jsify();

          final frames = [SentryStackFrame(absPath: 'abc', fileName: 'def')];
          final stackTrace = SentryStackTrace(frames: frames);
          final images = await sut.loadDebugImages(stackTrace);

          expect(images, isNull);
        },
      );

      test(
        'loadDebugImages loads debug id to debug images with matching absPath',
        () async {
          await sut.init(hub);
          _globalThis['_sentryDebugIds'] = debugIdMap.jsify();

          final frames = [
            SentryStackFrame(absPath: 'http://127.0.0.1:8080/main.dart.js'),
          ];
          final stackTrace = SentryStackTrace(frames: frames);
          final images = await sut.loadDebugImages(stackTrace);

          expect(images, isNotNull);
          expect(images!.length, 1);
          expect(images.first.codeFile, frames.first.absPath);
          expect(images.first.debugId, debugId);
        },
      );

      test(
        'loadDebugImages loads debug id to debug images with matching filename',
        () async {
          await sut.init(hub);
          _globalThis['_sentryDebugIds'] = debugIdMap.jsify();

          final frames = [
            SentryStackFrame(fileName: 'http://127.0.0.1:8080/main.dart.js'),
          ];
          final stackTrace = SentryStackTrace(frames: frames);
          final images = await sut.loadDebugImages(stackTrace);

          expect(images, isNotNull);
          expect(images!.length, 1);
          expect(images.first.codeFile, frames.first.fileName);
          expect(images.first.debugId, debugId);
        },
      );
    });

    group('with real replay binding', () {
      late SentryWeb sut;
      late SentryJsBinding binding;

      setUp(() async {
        // The JS SDK resumes a replay session stored by an earlier test on
        // this origin, in that test's recording mode -- a resumed `session`
        // replay makes stop() upload its last segment to the fake DSN.
        (_globalThis['sessionStorage'] as JSObject).callMethod<JSAny?>(
          'removeItem'.toJS,
          'sentryReplaySession'.toJS,
        );
        final loader = SentryScriptLoader(options: options);
        await loader.loadWebSdk(debugReplayScripts);
        binding = createJsBinding();
        sut = SentryWeb(binding, options);
      });

      tearDown(() async {
        await sut.close();
      });

      // The session rate is covered with the mock binding: a sampled session
      // replay uploads on close, which would depend on the network.
      test('init maps replay options to JS SDK', () async {
        const expectedOnErrorSampleRate = 1.0;
        options.replay.onErrorSampleRate = expectedOnErrorSampleRate;
        options.replay.enableWebReplay = true;

        await sut.init(hub);

        final jsOptions = binding.getJsOptions();
        final integrations = jsOptions['integrations'] as List<dynamic>;

        expect(
          jsOptions['replaysOnErrorSampleRate'],
          expectedOnErrorSampleRate,
        );
        final integrationNames = integrations.map(
          // dartify() converts plain-object integrations, not class instances.
          (integration) => integration is Map
              ? integration['name']
              : ((integration as JSObject)['name'] as JSString).toDart,
        );
        expect(integrationNames, containsAll(['Replay', 'ReplayCanvas']));
      });

      // Buffer mode throughout: a session replay uploads its last segment
      // when stopped or closed, which would make this test depend on the
      // network. startReplay and flushReplay start a session replay, so
      // they're covered with the mock binding.
      test(
        'stopReplay and startReplayBuffering control the JS replay',
        () async {
          options.replay.onErrorSampleRate = 1.0;
          options.replay.enableWebReplay = true;
          await sut.init(hub);
          expect(binding.getReplayId(), isNotNull);

          await sut.stopReplay();
          expect(binding.getReplayId(), isNull);

          await sut.startReplayBuffering();
          expect(binding.getReplayId(), isNotNull);
          expect(sut.isReplayBuffering, isTrue);
        },
      );

      test('isReplayBuffering reflects the JS recording mode', () async {
        // Buffer mode: a session replay would upload on close, which would
        // make this test depend on the network.
        options.replay.onErrorSampleRate = 1.0;
        options.replay.enableWebReplay = true;
        await sut.init(hub);
        expect(sut.isReplayBuffering, isTrue);

        await sut.stopReplay();
        expect(sut.isReplayBuffering, isFalse);
      });
    });

    group('with mock binding', () {
      late MockSentryJsBinding mockBinding;
      late SentryWeb sut;

      setUp(() {
        mockBinding = MockSentryJsBinding();
        sut = SentryWeb(mockBinding, options);
      });

      test(
        'captureStructuredEnvelope: exception thrown does not block sending the envelopes',
        () async {
          // disable so the test doesnt fail
          options.automatedTestMode = false;

          final attachmentHeader = SentryEnvelopeItemHeader('test');
          final attachment = SentryEnvelopeItem(
            attachmentHeader,
            () => throw Exception('throw'),
          );
          final event = SentryEnvelopeItem.fromEvent(SentryEvent());

          final header = SentryEnvelopeHeader(null, null);
          final envelope = SentryEnvelope(header, [attachment, event]);

          await sut.captureStructuredEnvelope(envelope);

          final verification = verify(
            mockBinding.captureEnvelope(captureAny, any),
          );
          verification.called(1);

          final List<dynamic> capturedEnvelope =
              verification.captured.single as List<dynamic>;

          final envelopeItems = capturedEnvelope[1];
          expect(envelopeItems.length, 1);
        },
      );

      group('no-op or throwing methods', () {
        test('captureReplay throws unsupported error', () {
          expect(() => sut.captureReplay(), throwsUnsupportedError);
        });

        test('methods execute without calling JS binding', () {
          sut.captureEnvelope(Uint8List(0));
          sut.displayRefreshRate();
          sut.fetchNativeAppStart();
          sut.loadContexts();
          sut.nativeCrash();
          sut.resumeAppHangTracking();
          sut.pauseAppHangTracking();
          sut.setReplayConfig(
            ReplayConfig(windowWidth: 0, windowHeight: 0, width: 0, height: 0),
          );

          verifyZeroInteractions(mockBinding);
        });

        test('methods return expected default values', () {
          expect(sut.displayRefreshRate(), isNull);
          expect(sut.fetchNativeAppStart(), isNull);
          expect(sut.loadContexts(), isNull);
        });
      });

      group('with replay enabled', () {
        late _FakeWebReplayCanvasBridge bridge;
        late List<String> calls;

        final config = ReplayConfig(
          windowWidth: 100,
          windowHeight: 100,
          width: 100,
          height: 100,
        );

        setUp(() async {
          calls = [];
          bridge = _FakeWebReplayCanvasBridge(calls);
          TestWidgetsFlutterBinding.ensureInitialized();
          options.bindingUtils = TestBindingWrapper();
          options.replay.onErrorSampleRate = 1.0;
          options.replay.enableWebReplay = true;
          when(mockBinding.init(any)).thenReturn(null);
          when(mockBinding.close()).thenAnswer((_) => calls.add('jsClose'));
          when(
            mockBinding.getReplayId(onlyIfSampled: true),
          ).thenReturn('fixture-replay-id');
          when(
            mockBinding.startReplay(),
          ).thenAnswer((_) => calls.add('jsStart'));
          when(
            mockBinding.startReplayBuffering(),
          ).thenAnswer((_) => calls.add('jsStartBuffering'));
          when(mockBinding.stopReplay()).thenAnswer((_) async {
            calls.add('jsStop');
          });
          when(mockBinding.flushReplay()).thenAnswer((_) async {
            calls.add('jsFlush');
          });
          when(
            mockBinding.createManualReplayCanvasIntegration(),
          ).thenReturn(JSObject());
          sut = SentryWeb(
            mockBinding,
            options,
            createReplayCanvasBridge: (_) => bridge,
          );
          await sut.init(hub);
        });

        test('init maps replay sample rates to JS SDK', () async {
          options.replay.sessionSampleRate = 0.1;
          options.replay.enableWebReplay = true;
          sut = SentryWeb(
            mockBinding,
            options,
            createReplayCanvasBridge: (_) => bridge,
          );

          await sut.init(hub);

          final jsOptions =
              verify(mockBinding.init(captureAny)).captured.last
                  as Map<String, dynamic>;
          expect(jsOptions['replaysSessionSampleRate'], 0.1);
          expect(jsOptions['replaysOnErrorSampleRate'], 1.0);
        });

        // Tests start the recorder, whose scheduler would keep capturing.
        tearDown(() async {
          await sut.close();
        });

        test(
          'close stops the replay bridge before closing the JS SDK',
          () async {
            await sut.setReplayConfig(config);

            await sut.close();

            expect(calls, ['bridgeStart', 'bridgeStop', 'jsClose']);
          },
        );

        test('close removes the replay event processor', () async {
          expect(
            options.eventProcessors.whereType<WebReplayEventProcessor>(),
            hasLength(1),
          );

          await sut.close();

          expect(
            options.eventProcessors.whereType<WebReplayEventProcessor>(),
            isEmpty,
          );
        });

        test(
          'close closes the JS SDK even if stopping the recorder fails',
          () async {
            options.automatedTestMode = false;
            await sut.setReplayConfig(config);
            bridge.throwOnStop = true;

            await sut.close();

            expect(calls, ['bridgeStart', 'jsClose']);
          },
        );

        // ReplayIntegration doesn't await setReplayConfig, so teardown can
        // land while it's still configuring the recorder.
        test(
          'close stops the recorder that an in-flight setReplayConfig started',
          () async {
            final configured = sut.setReplayConfig(config);

            await sut.close();
            await configured;

            expect(calls, ['bridgeStart', 'bridgeStop', 'jsClose']);
          },
        );

        test('close stops the replay bridge after a failed start', () async {
          options.automatedTestMode = false;
          bridge.throwOnNextStart = true;
          await sut.setReplayConfig(config);

          await sut.close();

          expect(calls, ['bridgeStop', 'jsClose']);
        });

        test('replay calls after close do nothing', () async {
          await sut.close();
          calls.clear();

          await sut.setReplayConfig(config);
          await sut.startReplay();
          await sut.flushReplay();
          await sut.stopReplay();

          expect(calls, isEmpty);
        });

        test('setReplayConfig retries starting after a failed start', () async {
          options.automatedTestMode = false;
          bridge.throwOnNextStart = true;

          await sut.setReplayConfig(config);
          await sut.setReplayConfig(config);

          expect(bridge.startCalls, 2);
        });

        test('stopReplay stops the recorder before the JS replay', () async {
          await sut.setReplayConfig(config);

          await sut.stopReplay();

          expect(calls, ['bridgeStart', 'bridgeStop', 'jsStop']);
        });

        test(
          'stopReplay stops the JS replay even if stopping the recorder fails',
          () async {
            options.automatedTestMode = false;
            await sut.setReplayConfig(config);
            bridge.throwOnStop = true;

            await sut.stopReplay();

            expect(calls, ['bridgeStart', 'jsStop']);
          },
        );

        test(
          'startReplay restarts the recorder after stopping it failed',
          () async {
            options.automatedTestMode = false;
            await sut.setReplayConfig(config);
            bridge.throwOnStop = true;
            await sut.stopReplay();
            bridge.throwOnStop = false;
            calls.clear();

            await sut.startReplay();

            expect(calls, ['jsStart', 'bridgeStart']);
          },
        );

        // ReplayIntegration doesn't await setReplayConfig, so a stop can
        // land while the recorder is still starting.
        test('stopReplay stops a recorder that is still starting', () async {
          final configured = sut.setReplayConfig(config);
          await bridge.started;

          await sut.stopReplay();
          await configured;

          expect(calls, ['bridgeStart', 'bridgeStop', 'jsStop']);
        });

        test('concurrent starts start the recorder once', () async {
          final configured = sut.setReplayConfig(config);
          await sut.startReplay();
          await configured;

          expect(bridge.startCalls, 1);
        });

        test(
          'startReplay restarts the recorder after a deferred stop failed',
          () async {
            options.automatedTestMode = false;
            bridge.throwOnStop = true;
            final configured = sut.setReplayConfig(config);
            await bridge.started;
            await sut.stopReplay();
            await configured;
            bridge.throwOnStop = false;

            await sut.startReplay();

            expect(bridge.startCalls, 2);
          },
        );

        test(
          'startReplay during stopReplay leaves the recorder running',
          () async {
            await sut.setReplayConfig(config);
            calls.clear();

            final stopping = sut.stopReplay();
            await sut.startReplay();
            await stopping;

            expect(calls.where((c) => c.startsWith('bridge')), [
              'bridgeStop',
              'bridgeStart',
            ]);
          },
        );

        test('setReplayConfig does not restart a stopped recorder', () async {
          await sut.setReplayConfig(config);
          await sut.stopReplay();

          await sut.setReplayConfig(config);

          expect(bridge.startCalls, 1);
        });

        test('startReplay starts the JS replay and the recorder', () async {
          await sut.setReplayConfig(config);
          await sut.stopReplay();
          calls.clear();

          await sut.startReplay();

          expect(calls, ['jsStart', 'bridgeStart']);
        });

        test(
          'startReplayBuffering starts the JS replay buffering and the recorder',
          () async {
            await sut.setReplayConfig(config);
            await sut.stopReplay();
            calls.clear();

            await sut.startReplayBuffering();

            expect(calls, ['jsStartBuffering', 'bridgeStart']);
          },
        );

        test('flushReplay flushes the JS replay', () async {
          await sut.setReplayConfig(config);

          await sut.flushReplay();

          expect(calls, ['bridgeStart', 'jsFlush']);
        });

        test('flushReplay restarts a stopped recorder', () async {
          await sut.setReplayConfig(config);
          await sut.stopReplay();
          calls.clear();

          await sut.flushReplay();

          expect(calls, ['jsFlush', 'bridgeStart']);
        });

        test(
          'stopReplay during flushReplay runs after it and stops the recorder',
          () async {
            await sut.setReplayConfig(config);
            await sut.stopReplay();
            final flushed = Completer<void>();
            when(mockBinding.flushReplay()).thenAnswer((_) async {
              await flushed.future;
              calls.add('jsFlush');
            });
            calls.clear();

            final flushing = sut.flushReplay();
            final stopping = sut.stopReplay();
            flushed.complete();
            await flushing;
            await stopping;

            expect(calls, ['jsFlush', 'bridgeStart', 'bridgeStop', 'jsStop']);
          },
        );

        test('startReplay does not restart a running recorder', () async {
          await sut.setReplayConfig(config);

          await sut.startReplay();

          expect(bridge.startCalls, 1);
        });
      });

      test('replay controls do not call JS when replay is disabled', () async {
        when(mockBinding.init(any)).thenReturn(null);
        await sut.init(hub);

        await sut.startReplay();
        await sut.startReplayBuffering();
        await sut.stopReplay();
        await sut.flushReplay();

        verifyNever(mockBinding.startReplay());
        verifyNever(mockBinding.startReplayBuffering());
        verifyNever(mockBinding.stopReplay());
        verifyNever(mockBinding.flushReplay());
      });

      group('replay click breadcrumb message', () {
        Map<String, dynamic> replayBreadcrumbFor(Breadcrumb breadcrumb) {
          sut.addBreadcrumb(breadcrumb);
          return verify(
                mockBinding.addReplayBreadcrumb(captureAny),
              ).captured.single
              as Map<String, dynamic>;
        }

        test('uses the view class', () {
          final replayBreadcrumb = replayBreadcrumbFor(
            Breadcrumb.userInteraction(
              subCategory: 'click',
              viewClass: 'InkWell',
            ),
          );

          expect(replayBreadcrumb['message'], 'InkWell');
        });

        test('prefers the view id over the view class', () {
          final replayBreadcrumb = replayBreadcrumbFor(
            Breadcrumb.userInteraction(
              subCategory: 'click',
              viewId: 'login_button',
              viewClass: 'ElevatedButton',
            ),
          );

          expect(replayBreadcrumb['message'], 'login_button');
        });

        // The label is text that the replay video masks.
        test('does not use the label', () {
          final replayBreadcrumb = replayBreadcrumbFor(
            Breadcrumb.userInteraction(
              subCategory: 'click',
              data: {'label': 'secret label'},
            ),
          );

          expect(replayBreadcrumb.containsKey('message'), isFalse);
        });

        test('keeps an existing message', () {
          final replayBreadcrumb = replayBreadcrumbFor(
            Breadcrumb.userInteraction(
              subCategory: 'click',
              message: 'custom',
              viewClass: 'InkWell',
            ),
          );

          expect(replayBreadcrumb['message'], 'custom');
        });
      });

      // Labels are widget text that the replay video masks.
      group('replay click breadcrumb data', () {
        Map<String, dynamic> replayBreadcrumbDataFor(Breadcrumb breadcrumb) {
          sut.addBreadcrumb(breadcrumb);
          final captured =
              verify(
                    mockBinding.addReplayBreadcrumb(captureAny),
                  ).captured.single
                  as Map<String, dynamic>;
          return captured['data'] as Map<String, dynamic>;
        }

        test('drops the label', () {
          final data = replayBreadcrumbDataFor(
            Breadcrumb.userInteraction(
              subCategory: 'click',
              viewId: 'login_button',
              data: {'label': 'secret label'},
            ),
          );

          expect(data.containsKey('label'), isFalse);
          expect(data['view.id'], 'login_button');
        });

        test('drops the labels in the touch path', () {
          final data = replayBreadcrumbDataFor(
            Breadcrumb.userInteraction(
              subCategory: 'click',
              data: {
                'path': [
                  {'element': 'ElevatedButton', 'label': 'secret label'},
                  {'name': 'form', 'element': 'Column'},
                ],
              },
            ),
          );

          expect(data['path'], [
            {'element': 'ElevatedButton'},
            {'name': 'form', 'element': 'Column'},
          ]);
        });

        test('does not drop the label from the event breadcrumb', () {
          sut.addBreadcrumb(
            Breadcrumb.userInteraction(
              subCategory: 'click',
              data: {'label': 'secret label'},
            ),
          );

          final captured =
              verify(mockBinding.addBreadcrumb(captureAny)).captured.single
                  as Map<String, dynamic>;
          expect((captured['data'] as Map)['label'], 'secret label');
        });
      });

      // The JS Replay already records these from addBreadcrumb.
      test('does not copy recorded breadcrumbs to the replay', () {
        sut.addBreadcrumb(Breadcrumb(category: 'navigation'));
        sut.addBreadcrumb(Breadcrumb(category: 'http'));

        verify(mockBinding.addBreadcrumb(any)).called(2);
        verifyNever(
          mockBinding.addReplayBreadcrumb(any, hint: anyNamed('hint')),
        );
      });

      group('replay network requests', () {
        setUp(() {
          options.replay.enableWebReplay = true;
          options.replay.onErrorSampleRate = 1.0;
        });

        (Map<String, dynamic>, Map<String, dynamic>) replayRequestFor(
          Breadcrumb breadcrumb,
        ) {
          sut.addBreadcrumb(breadcrumb);
          final captured = verify(
            mockBinding.addReplayBreadcrumb(
              captureAny,
              hint: captureAnyNamed('hint'),
            ),
          ).captured;
          return (
            captured[0] as Map<String, dynamic>,
            captured[1] as Map<String, dynamic>,
          );
        }

        test('hands HTTP breadcrumbs to the replay as fetch requests', () {
          final end = DateTime.utc(2026, 1, 1, 12);
          final (breadcrumb, hint) = replayRequestFor(
            Breadcrumb.http(
              url: Uri.parse('https://example.com/api/items'),
              method: 'POST',
              statusCode: 201,
              requestDuration: const Duration(milliseconds: 250),
              requestBodySize: 12,
              responseBodySize: 34,
              timestamp: end,
            ),
          );

          expect(breadcrumb, {
            'category': 'fetch',
            'data': {
              'url': 'https://example.com/api/items',
              'method': 'POST',
              'status_code': 201,
              'request_body_size': 12,
              'response_body_size': 34,
            },
          });
          expect(hint, {
            'input': [
              'https://example.com/api/items',
              {'method': 'POST'},
            ],
            'startTimestamp': end.millisecondsSinceEpoch - 250,
            'endTimestamp': end.millisecondsSinceEpoch,
          });
        });

        test('times a request without a duration at its timestamp', () {
          final timestamp = DateTime.utc(2026, 1, 1, 12);
          final (_, hint) = replayRequestFor(
            Breadcrumb.http(
              url: Uri.parse('https://example.com/api/items'),
              method: 'GET',
              timestamp: timestamp,
            ),
          );

          expect(hint['startTimestamp'], timestamp.millisecondsSinceEpoch);
          expect(hint['endTimestamp'], timestamp.millisecondsSinceEpoch);
        });

        test('skips HTTP breadcrumbs without a URL', () {
          sut.addBreadcrumb(
            Breadcrumb(category: 'http', data: {'url': '', 'method': 'GET'}),
          );

          verifyNever(
            mockBinding.addReplayBreadcrumb(any, hint: anyNamed('hint')),
          );
        });

        test('skips HTTP breadcrumbs without a method', () {
          sut.addBreadcrumb(
            Breadcrumb(
              category: 'http',
              data: {'url': 'https://example.com/api/items'},
            ),
          );
          sut.addBreadcrumb(
            Breadcrumb(
              category: 'http',
              data: {'url': 'https://example.com/api/items', 'method': ''},
            ),
          );

          verifyNever(
            mockBinding.addReplayBreadcrumb(any, hint: anyNamed('hint')),
          );
        });

        test('skips HTTP breadcrumbs when replay is not supported', () {
          options.replay.enableWebReplay = false;

          sut.addBreadcrumb(
            Breadcrumb.http(
              url: Uri.parse('https://example.com/api/items'),
              method: 'GET',
            ),
          );

          verifyNever(
            mockBinding.addReplayBreadcrumb(any, hint: anyNamed('hint')),
          );
        });

        test('does not throw when the JS binding throws', () {
          options.automatedTestMode = false;
          when(
            mockBinding.addReplayBreadcrumb(any, hint: anyNamed('hint')),
          ).thenThrow(Exception('js failure'));

          expect(
            () => sut.addBreadcrumb(
              Breadcrumb.http(
                url: Uri.parse('https://example.com/api/items'),
                method: 'GET',
              ),
            ),
            returnsNormally,
          );
        });
      });

      test('scope methods do not throw when the JS binding throws', () {
        options.automatedTestMode = false;
        final error = Exception('js failure');
        when(mockBinding.setUser(any)).thenThrow(error);
        when(mockBinding.addBreadcrumb(any)).thenThrow(error);
        when(mockBinding.addReplayBreadcrumb(any)).thenThrow(error);
        when(mockBinding.clearBreadcrumbs()).thenThrow(error);
        when(mockBinding.setContext(any, any)).thenThrow(error);
        when(mockBinding.removeContext(any)).thenThrow(error);
        when(mockBinding.setExtra(any, any)).thenThrow(error);
        when(mockBinding.removeExtra(any)).thenThrow(error);
        when(mockBinding.setTag(any, any)).thenThrow(error);
        when(mockBinding.removeTag(any)).thenThrow(error);

        expect(
          () => sut.setUser(SentryUser(id: 'fixture-id')),
          returnsNormally,
        );
        expect(() => sut.addBreadcrumb(Breadcrumb()), returnsNormally);
        expect(() => sut.clearBreadcrumbs(), returnsNormally);
        expect(() => sut.setContexts('key', 'value'), returnsNormally);
        expect(() => sut.removeContexts('key'), returnsNormally);
        expect(() => sut.setExtra('key', 'value'), returnsNormally);
        expect(() => sut.removeExtra('key'), returnsNormally);
        expect(() => sut.setTag('key', 'value'), returnsNormally);
        expect(() => sut.removeTag('key'), returnsNormally);
      });

      group('scope sync', () {
        test('setUser passes the normalized user to the JS binding', () {
          final user = SentryUser(id: 'fixture-id', data: {'object': Object()});

          sut.setUser(user);

          final verification = verify(mockBinding.setUser(captureAny));
          verification.called(1);
          expect(verification.captured.single, normalizeMap(user.toJson()));
        });

        test('setUser with null clears the JS user', () {
          sut.setUser(null);

          verify(mockBinding.setUser(null)).called(1);
        });

        test(
          'addBreadcrumb passes the normalized breadcrumb to the JS binding',
          () {
            final breadcrumb = Breadcrumb(
              message: 'fixture-message',
              data: {'object': Object()},
              timestamp: DateTime.utc(2026, 1, 1),
            );
            final userInteractionBreadcrumb = Breadcrumb.userInteraction(
              subCategory: 'click',
              timestamp: DateTime.utc(2026, 1, 2),
            );

            sut.addBreadcrumb(breadcrumb);
            sut.addBreadcrumb(userInteractionBreadcrumb);

            final verification = verify(mockBinding.addBreadcrumb(captureAny));
            verification.called(2);
            expect(verification.captured[0], {
              'timestamp': breadcrumb.timestamp.millisecondsSinceEpoch / 1000,
              'message': 'fixture-message',
              'data': normalizeMap(breadcrumb.data),
              if (breadcrumb.level != null) 'level': breadcrumb.level!.name,
            });
            expect(verification.captured[1], {
              'timestamp':
                  userInteractionBreadcrumb.timestamp.millisecondsSinceEpoch /
                  1000,
              'category': 'ui.click',
              if (userInteractionBreadcrumb.level != null)
                'level': userInteractionBreadcrumb.level!.name,
              'type': 'user',
            });
          },
        );

        test(
          'addBreadcrumb passes a categorized replay breadcrumb to the JS binding',
          () {
            final breadcrumb = Breadcrumb(
              message: 'fixture-message',
              data: {'object': Object()},
              timestamp: DateTime.utc(2026, 1, 1),
            );
            final userInteractionBreadcrumb = Breadcrumb.userInteraction(
              subCategory: 'click',
              timestamp: DateTime.utc(2026, 1, 2),
            );

            sut.addBreadcrumb(breadcrumb);
            sut.addBreadcrumb(userInteractionBreadcrumb);

            final verification = verify(
              mockBinding.addReplayBreadcrumb(captureAny),
            );
            verification.called(2);
            expect(verification.captured[0], {
              'timestamp': breadcrumb.timestamp.millisecondsSinceEpoch / 1000,
              'message': 'fixture-message',
              'data': normalizeMap(breadcrumb.data),
              if (breadcrumb.level != null) 'level': breadcrumb.level!.name,
              'category': 'default',
            });
            expect(verification.captured[1], {
              'timestamp':
                  userInteractionBreadcrumb.timestamp.millisecondsSinceEpoch /
                  1000,
              'category': 'flutter.ui.click',
              if (userInteractionBreadcrumb.level != null)
                'level': userInteractionBreadcrumb.level!.name,
              'type': 'user',
            });
          },
        );

        test('clearBreadcrumbs clears the JS breadcrumbs', () {
          sut.clearBreadcrumbs();

          verify(mockBinding.clearBreadcrumbs()).called(1);
        });

        test('setContexts passes the normalized value to the JS binding', () {
          final value = {'object': Object()};

          sut.setContexts('fixture-context', value);

          final verification = verify(
            mockBinding.setContext('fixture-context', captureAny),
          );
          verification.called(1);
          expect(verification.captured.single, normalize(value));
        });

        test('removeContexts removes the JS context', () {
          sut.removeContexts('fixture-context');

          verify(mockBinding.removeContext('fixture-context')).called(1);
        });

        test('setExtra passes the normalized value to the JS binding', () {
          final value = {'object': Object()};

          sut.setExtra('fixture-extra', value);

          final verification = verify(
            mockBinding.setExtra('fixture-extra', captureAny),
          );
          verification.called(1);
          expect(verification.captured.single, normalize(value));
        });

        test('removeExtra removes the JS extra', () {
          sut.removeExtra('fixture-extra');

          verify(mockBinding.removeExtra('fixture-extra')).called(1);
        });

        test('setTag passes the tag to the JS binding', () {
          sut.setTag('fixture-tag', 'fixture-value');

          verify(mockBinding.setTag('fixture-tag', 'fixture-value')).called(1);
        });

        test('removeTag removes the JS tag', () {
          sut.removeTag('fixture-tag');

          verify(mockBinding.removeTag('fixture-tag')).called(1);
        });
      });

      test('payload uint8list: captures correct length', () async {
        final sdkVersion = SdkVersion(name: 'test', version: '1000');
        final event = SentryEvent();
        final attachment = SentryAttachment.fromByteData(ByteData(100), 'test');
        final envelope = SentryEnvelope.fromEvent(
          event,
          sdkVersion,
          attachments: [attachment],
        );

        await sut.captureStructuredEnvelope(envelope);

        final verification = verify(
          mockBinding.captureEnvelope(captureAny, any),
        );
        verification.called(1);

        final List<dynamic> capturedEnvelope =
            verification.captured.single as List<dynamic>;

        final envelopeItems = capturedEnvelope[1];
        final envelopeAttachment = envelopeItems[1];
        final envelopeAttachmentHeader = envelopeAttachment.first;
        final envelopeAttachmentItem = envelopeAttachment[1];

        expect(envelopeAttachmentHeader['length'], 100);
        expect(envelopeAttachmentItem.length, 100);
      });

      // The JS SDK's afterSendEvent hook, which these feed, only matters for
      // Replay.
      test('passes no envelope events when replay is disabled', () async {
        final envelope = SentryEnvelope.fromEvent(
          SentryEvent(),
          SdkVersion(name: 'test', version: '1000'),
        );

        await sut.captureStructuredEnvelope(envelope);

        final events =
            verify(mockBinding.captureEnvelope(any, captureAny)).captured.single
                as List<Map<String, dynamic>>;
        expect(events, isEmpty);
      });

      test('passes the envelope events to the binding', () async {
        options.replay.onErrorSampleRate = 1.0;
        options.replay.enableWebReplay = true;
        final event = SentryEvent(tags: {'replayId': 'fixture-replay-id'});
        final envelope = SentryEnvelope.fromEvent(
          event,
          SdkVersion(name: 'test', version: '1000'),
        );

        await sut.captureStructuredEnvelope(envelope);

        final events =
            verify(mockBinding.captureEnvelope(any, captureAny)).captured.single
                as List<Map<String, dynamic>>;
        expect(events, hasLength(1));
        expect(events.single['event_id'], event.eventId.toString());
        expect(events.single['tags'], {'replayId': 'fixture-replay-id'});
      });

      test('passes no events for an envelope without events', () async {
        // Events are only collected with replay enabled.
        options.replay.onErrorSampleRate = 1.0;
        options.replay.enableWebReplay = true;
        final attachment = SentryEnvelopeItem.fromAttachment(
          SentryAttachment.fromByteData(ByteData(10), 'test'),
        );
        final envelope = SentryEnvelope(SentryEnvelopeHeader(null, null), [
          attachment,
        ]);

        await sut.captureStructuredEnvelope(envelope);

        final events = verify(
          mockBinding.captureEnvelope(any, captureAny),
        ).captured.single;
        expect(events, isEmpty);
      });

      test('payload json: captures correct length', () async {
        final sdkVersion = SdkVersion(name: 'test', version: '1000');
        final event = SentryEvent();
        final envelope = SentryEnvelope.fromEvent(event, sdkVersion);

        await sut.captureStructuredEnvelope(envelope);

        final verification = verify(
          mockBinding.captureEnvelope(captureAny, any),
        );
        verification.called(1);

        final List<dynamic> capturedEnvelope =
            verification.captured.single as List<dynamic>;

        final envelopeItems = capturedEnvelope[1];
        final envelopeEvent = envelopeItems.first;
        final envelopeEventHeader = envelopeEvent.first;
        final envelopeEventItem = envelopeEvent[1];

        // ignore: invalid_use_of_internal_member
        final length = utf8JsonEncoder.convert(event.toJson()).length;
        final envelopeItemLength = envelopeEventItem.length;
        expect(envelopeEventHeader['length'], length);
        expect(envelopeItemLength, length);
      });
    });
  });
}

@JS('globalThis')
external JSObject get _globalThis;

class _FakeWebReplayCanvasBridge implements WebReplayCanvasBridge {
  _FakeWebReplayCanvasBridge(this.calls);

  final List<String> calls;
  int startCalls = 0;
  bool throwOnNextStart = false;
  bool throwOnStop = false;
  final _started = Completer<void>();

  /// Completes on the first successful [start]. Times out so a start that
  /// never runs fails the test instead of hanging it.
  Future<void> get started =>
      _started.future.timeout(const Duration(seconds: 5));

  @override
  void start() {
    startCalls++;
    if (throwOnNextStart) {
      throwOnNextStart = false;
      throw StateError('bridge failed to start');
    }
    calls.add('bridgeStart');
    if (!_started.isCompleted) _started.complete();
  }

  @override
  void updatePosition(Rect rect, double devicePixelRatio) {}

  @override
  void feedFrame(Uint8List rgba, int width, int height) {}

  @override
  void stop() {
    if (throwOnStop) throw StateError('bridge failed to stop');
    calls.add('bridgeStop');
  }
}
