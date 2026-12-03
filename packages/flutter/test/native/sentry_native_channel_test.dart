// ignore_for_file: inference_failure_on_function_invocation

@TestOn('vm')
library;

import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' show FrameTiming;

import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:sentry/src/platform/mock_platform.dart';
import 'package:sentry_flutter/sentry_flutter.dart';
import 'package:sentry_flutter/src/native/factory.dart';
import 'package:sentry_flutter/src/native/native_sdk_integration.dart';
import 'package:sentry_flutter/src/native/sentry_native_binding.dart';
import 'package:sentry_flutter/src/native/utils/data_normalizer.dart';
import 'package:sentry_flutter/src/replay/replay_config.dart';

import '../mocks.dart';
import '../mocks.mocks.dart';

void main() {
  for (var mockPlatform in [
    MockPlatform.android(),
    MockPlatform.iOS(),
    MockPlatform.macOS(),
  ]) {
    group('$SentryNativeBinding', () {
      late SentryNativeBinding sut;
      late MockMethodChannel channel;

      setUp(() {
        channel = MockMethodChannel();
        final options = defaultTestOptions()
          ..platform = mockPlatform
          ..methodChannel = channel;
        sut = createBinding(options);
      });

      test('manual profiler controls only reach Cocoa', () async {
        final previous = SentryFlutter.native;
        addTearDown(() => SentryFlutter.native = previous);
        // The host owns the configured native SDK in this case.
        final options = defaultTestOptions()
          ..platform = mockPlatform
          ..methodChannel = channel
          ..autoInitializeNativeSdk = false;
        SentryFlutter.native = createBinding(options);
        when(
          channel.invokeMethod<void>('startProfiler'),
        ).thenAnswer((_) async {});
        when(
          channel.invokeMethod<void>('stopProfiler'),
        ).thenAnswer((_) async {});
        await SentryFlutter.startProfiler();
        await SentryFlutter.stopProfiler();
        if (mockPlatform.isAndroid) {
          verifyZeroInteractions(channel);
        } else {
          verifyInOrder([
            channel.invokeMethod<void>('startProfiler'),
            channel.invokeMethod<void>('stopProfiler'),
          ]);
        }
      });

      test('fetchNativeAppStart', () async {
        if (mockPlatform.isAndroid) {
          final matcher = _nativeUnavailableMatcher();
          expect(() => sut.fetchNativeAppStart(), matcher);
          verifyZeroInteractions(channel);
        } else {
          when(channel.invokeMethod('fetchNativeAppStart')).thenAnswer(
            (_) async => {
              'pluginRegistrationTime': 1,
              'appStartTime': 1,
              'isColdStart': true,
              // ignore: inference_failure_on_collection_literal
              'nativeSpanTimes': {},
            },
          );

          final actual = await sut.fetchNativeAppStart();

          expect(actual?.appStartTime, 1);
          expect(actual?.isColdStart, true);
        }
      });

      test('invalid fetchNativeAppStart returns null', () async {
        if (mockPlatform.isAndroid) {
          final matcher = _nativeUnavailableMatcher();
          expect(() => sut.fetchNativeAppStart(), matcher);
          verifyZeroInteractions(channel);
        } else {
          when(channel.invokeMethod('fetchNativeAppStart')).thenAnswer(
            (_) async => {
              'pluginRegistrationTime': 'invalid',
              'appStartTime': 'invalid',
              'isColdStart': 'invalid',
              // ignore: inference_failure_on_collection_literal
              'nativeSpanTimes': 'invalid',
            },
          );

          final actual = await sut.fetchNativeAppStart();

          expect(actual, isNull);
        }
      });

      test('setUser', () async {
        if (mockPlatform.isAndroid) {
          final matcher = _nativeUnavailableMatcher();
          final user = SentryUser(id: "fixture-id");
          expect(() => sut.setUser(user), matcher);
          verifyZeroInteractions(channel);
        } else {
          final user = SentryUser(id: "fixture-id", data: {'object': Object()});
          final normalizedUser = SentryUser(
            id: user.id,
            username: user.username,
            email: user.email,
            ipAddress: user.ipAddress,
            data: normalizeMap(user.data),
            // ignore: deprecated_member_use
            extras: user.extras,
            geo: user.geo,
            name: user.name,
            // ignore: invalid_use_of_internal_member
            unknown: user.unknown,
          );
          when(
            channel.invokeMethod('setUser', {'user': normalizedUser.toJson()}),
          ).thenAnswer((_) => Future.value());

          await sut.setUser(user);

          verify(
            channel.invokeMethod('setUser', {'user': normalizedUser.toJson()}),
          );
        }
      });

      test('addBreadcrumb', () async {
        if (mockPlatform.isAndroid) {
          final matcher = _nativeUnavailableMatcher();
          final breadcrumb = Breadcrumb();
          expect(() => sut.addBreadcrumb(breadcrumb), matcher);
          verifyZeroInteractions(channel);
        } else {
          final breadcrumb = Breadcrumb(data: {'object': Object()});
          final normalizedBreadcrumb = Breadcrumb(
            message: breadcrumb.message,
            category: breadcrumb.category,
            data: normalizeMap(breadcrumb.data),
            level: breadcrumb.level,
            type: breadcrumb.type,
            timestamp: breadcrumb.timestamp,
            // ignore: invalid_use_of_internal_member
            unknown: breadcrumb.unknown,
          );
          when(
            channel.invokeMethod('addBreadcrumb', {
              'breadcrumb': normalizedBreadcrumb.toJson(),
            }),
          ).thenAnswer((_) => Future.value());

          await sut.addBreadcrumb(breadcrumb);

          verify(
            channel.invokeMethod('addBreadcrumb', {
              'breadcrumb': normalizedBreadcrumb.toJson(),
            }),
          );
        }
      });

      test('clearBreadcrumbs', () async {
        if (mockPlatform.isAndroid) {
          final matcher = _nativeUnavailableMatcher();
          expect(() => sut.clearBreadcrumbs(), matcher);
          verifyZeroInteractions(channel);
        } else {
          when(
            channel.invokeMethod('clearBreadcrumbs'),
          ).thenAnswer((_) => Future.value());

          await sut.clearBreadcrumbs();

          verify(channel.invokeMethod('clearBreadcrumbs'));
        }
      });

      test('setContexts', () async {
        if (mockPlatform.isAndroid) {
          final matcher = _nativeUnavailableMatcher();
          expect(
            () => sut.setContexts('fixture-key', <String, dynamic>{}),
            matcher,
          );
          verifyZeroInteractions(channel);
        } else {
          final value = {'object': Object()};
          final normalizedValue = normalize(value);
          when(
            channel.invokeMethod('setContexts', {
              'key': 'fixture-key',
              'value': normalizedValue,
            }),
          ).thenAnswer((_) => Future.value());

          await sut.setContexts('fixture-key', value);

          verify(
            channel.invokeMethod('setContexts', {
              'key': 'fixture-key',
              'value': normalizedValue,
            }),
          );
        }
      });

      test('removeContexts', () async {
        if (mockPlatform.isAndroid) {
          final matcher = _nativeUnavailableMatcher();
          expect(() => sut.removeContexts('fixture-key'), matcher);
          verifyZeroInteractions(channel);
        } else {
          when(
            channel.invokeMethod('removeContexts', {'key': 'fixture-key'}),
          ).thenAnswer((_) => Future.value());

          await sut.removeContexts('fixture-key');

          verify(
            channel.invokeMethod('removeContexts', {'key': 'fixture-key'}),
          );
        }
      });

      test('setExtra', () async {
        if (mockPlatform.isAndroid) {
          final matcher = _nativeUnavailableMatcher();
          expect(
            () => sut.setExtra('fixture-key', <String, dynamic>{}),
            matcher,
          );
          verifyZeroInteractions(channel);
        } else {
          final value = {'object': Object()};
          final normalizedValue = normalize(value);
          when(
            channel.invokeMethod('setExtra', {
              'key': 'fixture-key',
              'value': normalizedValue,
            }),
          ).thenAnswer((_) => Future.value());

          await sut.setExtra('fixture-key', value);

          verify(
            channel.invokeMethod('setExtra', {
              'key': 'fixture-key',
              'value': normalizedValue,
            }),
          );
        }
      });

      test('removeExtra', () async {
        if (mockPlatform.isAndroid) {
          final matcher = _nativeUnavailableMatcher();
          expect(() => sut.removeExtra('fixture-key'), matcher);
          verifyZeroInteractions(channel);
        } else {
          when(
            channel.invokeMethod('removeExtra', {'key': 'fixture-key'}),
          ).thenAnswer((_) => Future.value());

          await sut.removeExtra('fixture-key');

          verify(channel.invokeMethod('removeExtra', {'key': 'fixture-key'}));
        }
      });

      test('setTag', () async {
        if (mockPlatform.isAndroid) {
          final matcher = _nativeUnavailableMatcher();
          expect(() => sut.setTag('fixture-key', 'fixture-value'), matcher);
          verifyZeroInteractions(channel);
        } else {
          when(
            channel.invokeMethod('setTag', {
              'key': 'fixture-key',
              'value': 'fixture-value',
            }),
          ).thenAnswer((_) => Future.value());

          await sut.setTag('fixture-key', 'fixture-value');

          verify(
            channel.invokeMethod('setTag', {
              'key': 'fixture-key',
              'value': 'fixture-value',
            }),
          );
        }
      });

      test('removeTag', () async {
        if (mockPlatform.isAndroid) {
          final matcher = _nativeUnavailableMatcher();
          expect(() => sut.removeTag('fixture-key'), matcher);
          verifyZeroInteractions(channel);
        } else {
          when(
            channel.invokeMethod('removeTag', {'key': 'fixture-key'}),
          ).thenAnswer((_) => Future.value());

          await sut.removeTag('fixture-key');

          verify(channel.invokeMethod('removeTag', {'key': 'fixture-key'}));
        }
      });

      test('captureEnvelope', () async {
        if (mockPlatform.isAndroid) {
          final matcher = _nativeUnavailableMatcher();

          final data = Uint8List.fromList([1, 2, 3]);

          expect(() => sut.captureEnvelope(data), matcher);

          verifyZeroInteractions(channel);
        } else {
          final data = Uint8List.fromList([1, 2, 3]);

          late Uint8List captured;
          when(channel.invokeMethod('captureEnvelope', any)).thenAnswer(
            (invocation) async => {
              captured = invocation.positionalArguments[1] as Uint8List,
            },
          );

          await sut.captureEnvelope(data);

          expect(captured, data);
        }
      });

      test('updates session for sampled out unhandled event', () async {
        if (mockPlatform.isAndroid) {
          return;
        }
        when(
          channel.invokeMethod(
            'updateSessionForDroppedEventNonTerminating',
            true,
          ),
        ).thenAnswer((_) => Future.value());

        await sut.updateSessionForDroppedEventNonTerminating(true);

        verify(
          channel.invokeMethod(
            'updateSessionForDroppedEventNonTerminating',
            true,
          ),
        );
      });

      test('loadContexts', () async {
        if (mockPlatform.isAndroid) {
          final matcher = _nativeUnavailableMatcher();
          expect(() => sut.loadContexts(), matcher);
          verifyZeroInteractions(channel);
        } else {
          when(channel.invokeMethod('loadContexts')).thenAnswer(
            (invocation) async => {
              'foo': [1, 2, 3],
              'bar': {'a': 'b'},
            },
          );

          final data = await sut.loadContexts();

          expect(data, {
            'foo': [1, 2, 3],
            'bar': {'a': 'b'},
          });
        }
      });

      test('loadDebugImages', () async {
        if (mockPlatform.isAndroid) {
          final matcher = _nativeUnavailableMatcher();
          expect(
            () => sut.loadDebugImages(SentryStackTrace(frames: [])),
            matcher,
          );
          verifyZeroInteractions(channel);
        } else {
          final json = [
            {
              'code_file': '/apex/com.android.art/javalib/arm64/boot.oat',
              'code_id': '13577ce71153c228ecf0eb73fc39f45010d487f8',
              'image_addr': '0x6f80b000',
              'image_size': 3092480,
              'type': 'elf',
              'debug_id': 'e77c5713-5311-28c2-ecf0-eb73fc39f450',
              'debug_file': 'test',
            },
          ];

          when(
            channel.invokeMethod('loadImageList', any),
          ).thenAnswer((invocation) async => json);

          final data = await sut.loadDebugImages(SentryStackTrace(frames: []));

          expect(data?.map((v) => v.toJson()), json);
        }
      });

      test('pauseAppHangTracking', () async {
        if (mockPlatform.isAndroid) {
          expect(() => sut.pauseAppHangTracking(), throwsAssertionError);

          verifyZeroInteractions(channel);
        } else {
          when(
            channel.invokeMethod('pauseAppHangTracking'),
          ).thenAnswer((_) => Future.value());

          await sut.pauseAppHangTracking();

          verify(channel.invokeMethod('pauseAppHangTracking'));
        }
      });

      test('resumeAppHangTracking', () async {
        if (mockPlatform.isAndroid) {
          expect(() => sut.resumeAppHangTracking(), throwsAssertionError);
          verifyZeroInteractions(channel);
        } else {
          when(
            channel.invokeMethod('resumeAppHangTracking'),
          ).thenAnswer((_) => Future.value());

          await sut.resumeAppHangTracking();

          verify(channel.invokeMethod('resumeAppHangTracking'));
        }
      });

      test('nativeCrash', () async {
        if (mockPlatform.isAndroid) {
          final matcher = _nativeUnavailableMatcher();
          expect(() => sut.nativeCrash(), matcher);
          verifyZeroInteractions(channel);
        } else {
          when(
            channel.invokeMethod('nativeCrash'),
          ).thenAnswer((_) => Future.value());

          await sut.nativeCrash();

          verify(channel.invokeMethod('nativeCrash'));
        }
      });

      test('setReplayConfig', () async {
        final config = ReplayConfig(
          windowWidth: 110,
          windowHeight: 220,
          width: 1.1,
          height: 2.2,
          frameRate: 3,
        );

        if (mockPlatform.isAndroid) {
          // Native delivery is deferred until a replay recorder exists.
          await sut.setReplayConfig(config);
          verifyZeroInteractions(channel);
        } else {
          when(
            channel.invokeMethod('setReplayConfig', any),
          ).thenAnswer((_) => Future.value());

          await sut.setReplayConfig(config);

          verifyNever(channel.invokeMethod('setReplayConfig', any));
        }
      });

      test('captureReplay', () async {
        if (mockPlatform.isAndroid) {
          final matcher = _nativeUnavailableMatcher();
          expect(() => sut.captureReplay(), matcher);
          verifyZeroInteractions(channel);
        } else {
          final sentryId = SentryId.newId();

          when(
            channel.invokeMethod<String>('captureReplay', any),
          ).thenAnswer((_) => Future.value(sentryId.toString()));

          final returnedId = await sut.captureReplay();

          verify(channel.invokeMethod<String>('captureReplay'));
          expect(returnedId, sentryId);
        }
      });

      test('manual replay controls invoke native methods', () async {
        if (mockPlatform.isAndroid) {
          return;
        }
        final controls = <String, FutureOr<void> Function()>{
          'startReplay': sut.startReplay,
          'startReplayBuffering': sut.startReplayBuffering,
          'pauseReplay': sut.pauseReplay,
          'resumeReplay': sut.resumeReplay,
          'pauseReplayTouchTracking': sut.pauseReplayTouchTracking,
          'resumeReplayTouchTracking': sut.resumeReplayTouchTracking,
          'stopReplay': sut.stopReplay,
        };

        for (final entry in controls.entries) {
          when(
            channel.invokeMethod<void>(entry.key),
          ).thenAnswer((_) => Future.value());

          await entry.value();

          verify(channel.invokeMethod<void>(entry.key)).called(1);
        }
      });

      test('registerTraceId invokes native method', () async {
        if (mockPlatform.isAndroid) {
          return;
        }
        final traceId = SentryId.newId();
        when(
          channel.invokeMethod('registerTraceId', any),
        ).thenAnswer((_) => Future.value());

        await sut.registerTraceId(traceId);

        verify(
          channel.invokeMethod('registerTraceId', {
            'traceId': traceId.toString(),
          }),
        ).called(1);
      });

      if (mockPlatform.isAndroid) {
        test('flushReplay uses JNI without invoking the channel', () async {
          await expectLater(sut.flushReplay(), _nativeUnavailableMatcher());
          verifyZeroInteractions(channel);
        });
      } else {
        test('flushReplay waits for native completion', () async {
          final nativeFlush = Completer<String?>();
          when(
            channel.invokeMethod<String>('flushReplay'),
          ).thenAnswer((_) => nativeFlush.future);
          var completed = false;

          final flush = Future<void>.sync(
            sut.flushReplay,
          ).then((_) => completed = true);
          await Future<void>.value();
          expect(completed, isFalse);

          nativeFlush.complete();
          await flush;

          expect(completed, isTrue);
          verify(channel.invokeMethod<String>('flushReplay')).called(1);
        });
      }

      if (mockPlatform.isIOS) {
        for (final stopCompletesFirst in [false, true]) {
          test(
            'flushReplay ignores a stale response ${stopCompletesFirst ? 'after stop completes' : 'while stop is pending'}',
            () async {
              final hub = Hub(defaultTestOptions());
              when(
                channel.invokeMethod<dynamic>('initNativeSdk', any),
              ).thenAnswer((_) async => null);
              await sut.init(hub);
              final nativeFlush = Completer<String?>();
              final nativeStop = Completer<void>();
              when(
                channel.invokeMethod<String>('flushReplay'),
              ).thenAnswer((_) => nativeFlush.future);
              when(
                channel.invokeMethod<void>('stopReplay'),
              ).thenAnswer((_) => nativeStop.future);

              final flush = Future<void>.sync(sut.flushReplay);
              final stop = Future<void>.sync(sut.stopReplay);
              if (stopCompletesFirst) {
                nativeStop.complete();
                await stop;
              }
              nativeFlush.complete('12345678901234567890123456789012');
              await flush;
              try {
                expect(sut.replayId, isNull);
                await hub.configureScope((scope) {
                  // ignore: invalid_use_of_internal_member
                  expect(scope.replayId, isNull);
                });
              } finally {
                if (!stopCompletesFirst) {
                  nativeStop.complete();
                  await stop;
                }
              }
            },
          );
        }

        test(
          'flushReplay preserves a restarted replay when an old response arrives',
          () async {
            final hub = Hub(defaultTestOptions());
            when(
              channel.invokeMethod<dynamic>('initNativeSdk', any),
            ).thenAnswer((_) async => null);
            await sut.init(hub);
            final oldNativeFlush = Completer<String?>();
            final newNativeFlush = Completer<String?>();
            var flushCalls = 0;
            when(channel.invokeMethod<String>('flushReplay')).thenAnswer(
              (_) => flushCalls++ == 0
                  ? oldNativeFlush.future
                  : newNativeFlush.future,
            );
            when(
              channel.invokeMethod<void>('stopReplay'),
            ).thenAnswer((_) async {});
            when(
              channel.invokeMethod<void>('startReplayBuffering'),
            ).thenAnswer((_) async {});

            final oldFlush = Future<void>.sync(sut.flushReplay);
            await sut.stopReplay();
            await sut.startReplayBuffering();
            final newFlush = Future<void>.sync(sut.flushReplay);
            newNativeFlush.complete('abcdefabcdefabcdefabcdefabcdefab');
            await newFlush;
            oldNativeFlush.complete('12345678901234567890123456789012');
            await oldFlush;

            expect(sut.replayId.toString(), 'abcdefabcdefabcdefabcdefabcdefab');
            await hub.configureScope((scope) {
              expect(
                // ignore: invalid_use_of_internal_member
                scope.replayId.toString(),
                'abcdefabcdefabcdefabcdefabcdefab',
              );
            });
          },
        );
      }

      if (mockPlatform.isIOS) {
        for (final value in [null, '00000000000000000000000000000000']) {
          test(
            'flushReplay clears the cached ID when native returns ${value == null ? 'null' : 'an empty ID'}',
            () async {
              when(
                channel.invokeMethod<String>('captureReplay', any),
              ).thenAnswer((_) async => '12345678901234567890123456789012');
              await sut.captureReplay();
              when(
                channel.invokeMethod<String>('flushReplay'),
              ).thenAnswer((_) async => value);

              await sut.flushReplay();

              expect(sut.replayId, isNull);
            },
          );
        }
      }

      test('stopReplay clears the last known replay ID', () async {
        if (!mockPlatform.isIOS) {
          return;
        }
        when(
          channel.invokeMethod<String>('captureReplay', any),
        ).thenAnswer((_) => Future.value(SentryId.newId().toString()));
        when(
          channel.invokeMethod<void>('stopReplay'),
        ).thenAnswer((_) => Future.value());

        await sut.captureReplay();
        expect(sut.replayId, isNotNull);

        await sut.stopReplay();

        expect(sut.replayId, isNull);
      });

      test(
        'captureReplay returns empty ID when native result is null',
        () async {
          if (mockPlatform.isAndroid) {
            return;
          }

          when(
            channel.invokeMethod<String>('captureReplay', any),
          ).thenAnswer((_) => Future.value());

          final returnedId = await sut.captureReplay();

          expect(returnedId, SentryId.empty());
        },
      );

      test('getSession is no-op', () async {
        await sut.getSession();

        verifyZeroInteractions(channel);
      });

      test('updateSession is no-op', () async {
        await sut.updateSession(status: 'test', errors: 1);

        verifyZeroInteractions(channel);
      });

      test('captureSession is no-op', () async {
        await sut.captureSession();

        verifyZeroInteractions(channel);
      });

      if (!mockPlatform.isAndroid) {
        test(
          'does not close the native SDK when init was never called',
          () async {
            await sut.close();

            verifyNever(channel.invokeMethod('closeNativeSdk'));
          },
        );

        test('closes the native SDK after init ran', () async {
          when(
            channel.invokeMethod('initNativeSdk', any),
          ).thenAnswer((_) => Future.value());
          when(
            channel.invokeMethod('closeNativeSdk'),
          ).thenAnswer((_) => Future.value());

          await sut.init(MockHub());
          await sut.close();

          verify(channel.invokeMethod('closeNativeSdk')).called(1);
        });
      }
    });
  }

  group('init options on iOS/macOS', () {
    late SentryNativeBinding sut;
    late MockMethodChannel channel;

    Future<Map<String, dynamic>> callInitAndCaptureArgs(
      SentryFlutterOptions options,
    ) async {
      when(
        channel.invokeMethod('initNativeSdk', any),
      ).thenAnswer((_) => Future.value());

      await sut.init(MockHub());

      final captured = verify(
        channel.invokeMethod('initNativeSdk', captureAny),
      ).captured;
      return captured.first as Map<String, dynamic>;
    }

    setUp(() {
      channel = MockMethodChannel();
    });

    test('omits profiling unless a session sample rate is enabled', () async {
      final options = defaultTestOptions()
        ..platform = MockPlatform.iOS()
        ..methodChannel = channel;
      sut = createBinding(options);
      final args = await callInitAndCaptureArgs(options);
      expect(args.containsKey('profiling'), isFalse);
      final previous = SentryFlutter.native;
      addTearDown(() => SentryFlutter.native = previous);
      SentryFlutter.native = sut;
      await SentryFlutter.startProfiler();
      verifyNever(channel.invokeMethod<void>('startProfiler'));
    });

    test(
      'requests a stop for a prior launch profile when Flutter opts out',
      () async {
        final options = defaultTestOptions()
          ..platform = MockPlatform.iOS()
          ..methodChannel = channel;
        when(
          channel.invokeMethod('initNativeSdk', any),
        ).thenAnswer((_) async {});
        when(
          channel.invokeMethod<void>('stopProfiler'),
        ).thenAnswer((_) async {});
        await NativeSdkIntegration(createBinding(options))(MockHub(), options);
        verifyInOrder([
          channel.invokeMethod('initNativeSdk', any),
          channel.invokeMethod<void>('stopProfiler'),
        ]);
      },
    );

    test(
      'ignores manual profiling controls after closing a host-owned binding',
      () async {
        final options = defaultTestOptions()
          ..platform = MockPlatform.iOS()
          ..methodChannel = channel
          ..autoInitializeNativeSdk = false;
        final binding = createBinding(options);
        final previous = SentryFlutter.native;
        addTearDown(() => SentryFlutter.native = previous);
        SentryFlutter.native = binding;
        await binding.close();
        await SentryFlutter.startProfiler();
        await SentryFlutter.stopProfiler();
        verifyZeroInteractions(channel);
      },
    );

    test('looks up the profiler when the host initializes Cocoa', () async {
      final options = defaultTestOptions()
        ..platform = MockPlatform.iOS()
        ..methodChannel = channel
        ..tracesSampleRate = 1
        ..autoInitializeNativeSdk = false;
      when(
        channel.invokeMethod<bool>('enableProfileFrames'),
      ).thenAnswer((_) async => false);
      when(
        channel.invokeMethod<int>('getProfilerIdGetterAddress'),
      ).thenAnswer((_) async => null);

      await NativeSdkIntegration(createBinding(options))(MockHub(), options);

      verify(channel.invokeMethod<int>('getProfilerIdGetterAddress')).called(1);
      verifyNever(channel.invokeMethod('initNativeSdk', any));
    });

    testWidgets(
      'records engine batches only while profiling integration is installed',
      (tester) async {
        final options = defaultTestOptions()
          ..platform = MockPlatform.iOS()
          ..methodChannel = channel
          ..autoInitializeNativeSdk = false;
        when(
          channel.invokeMethod<bool>('enableProfileFrames'),
        ).thenAnswer((_) async => true);
        when(
          channel.invokeMethod<void>('recordProfileFrames', any),
        ).thenAnswer((_) async {});
        when(
          channel.invokeMethod<void>('disableProfileFrames'),
        ).thenAnswer((_) async {});
        final integration = NativeSdkIntegration(createBinding(options));
        await integration(MockHub(), options);

        final batch = [
          FrameTiming(
            frameNumber:
                tester.binding.platformDispatcher.frameData.frameNumber + 1,
            vsyncStart: 1,
            buildStart: 2,
            buildFinish: 100,
            rasterStart: 101,
            rasterFinish: 800101,
            rasterFinishWallTime: 1700000000000000,
          ),
        ];
        tester.binding.platformDispatcher.onReportTimings!(batch);
        final captured =
            verify(
                  channel.invokeMethod<void>('recordProfileFrames', captureAny),
                ).captured.single
                as List;
        expect(captured.single, containsPair('frozen', true));
        expect(captured.single, containsPair('durationUs', 800099));
        await integration.close();
        tester.binding.platformDispatcher.onReportTimings?.call(batch);
        verifyNever(channel.invokeMethod<void>('recordProfileFrames', any));
        verify(channel.invokeMethod<void>('disableProfileFrames')).called(1);
      },
    );

    testWidgets('skips frames from before a display refresh rate change', (
      tester,
    ) async {
      final options = defaultTestOptions()
        ..platform = MockPlatform.macOS()
        ..methodChannel = channel
        ..autoInitializeNativeSdk = false;
      tester.view.display.refreshRate = 60;
      addTearDown(tester.view.display.resetRefreshRate);
      when(
        channel.invokeMethod<bool>('enableProfileFrames'),
      ).thenAnswer((_) async => true);
      when(
        channel.invokeMethod<void>('disableProfileFrames'),
      ).thenAnswer((_) async {});
      when(
        channel.invokeMethod<void>('recordProfileFrames', any),
      ).thenAnswer((_) async {});
      final integration = NativeSdkIntegration(createBinding(options));
      await integration(MockHub(), options);
      try {
        tester.view.display.refreshRate = 120;
        final transition =
            tester.binding.platformDispatcher.frameData.frameNumber;
        FrameTiming frame(int number) => FrameTiming(
          frameNumber: number,
          vsyncStart: 1,
          buildStart: 2,
          buildFinish: 100,
          rasterStart: 101,
          rasterFinish: 80101,
          rasterFinishWallTime: 1700000000000000 + number,
        );
        tester.binding.platformDispatcher.onReportTimings!([
          frame(transition),
          frame(transition + 1),
        ]);
        final batch =
            verify(
                  channel.invokeMethod<void>('recordProfileFrames', captureAny),
                ).captured.single
                as List;
        expect(batch, hasLength(1));
        expect(
          batch.single,
          containsPair('endUs', 1700000000000000 + transition + 1),
        );
        expect(batch.single, containsPair('hz', 120.0));
      } finally {
        await integration.close();
      }
    });

    testWidgets('skips engine batches when closed during profiling setup', (
      tester,
    ) async {
      final options = defaultTestOptions()
        ..platform = MockPlatform.iOS()
        ..methodChannel = channel
        ..autoInitializeNativeSdk = false;
      final enabled = Completer<bool>();
      when(
        channel.invokeMethod<bool>('enableProfileFrames'),
      ).thenAnswer((_) => enabled.future);
      when(
        channel.invokeMethod<void>('disableProfileFrames'),
      ).thenAnswer((_) async {});
      final integration = NativeSdkIntegration(createBinding(options));

      final installing = integration(MockHub(), options);
      final closing = integration.close();
      enabled.complete(true);
      await Future.wait([installing, closing]);

      tester.binding.platformDispatcher.onReportTimings?.call([
        FrameTiming(
          vsyncStart: 1,
          buildStart: 2,
          buildFinish: 100,
          rasterStart: 101,
          rasterFinish: 800101,
          rasterFinishWallTime: 1700000000000000,
        ),
      ]);
      verifyNever(channel.invokeMethod<void>('recordProfileFrames', any));
      verify(channel.invokeMethod<void>('disableProfileFrames')).called(1);
    });

    test('forwards profiling and app start settings on macOS', () async {
      final options = defaultTestOptions()
        ..platform = MockPlatform.macOS()
        ..methodChannel = channel;
      options.profiling.sessionSampleRate = 0.25;
      options.profiling.profileAppStarts = true;
      sut = createBinding(options);
      final args = await callInitAndCaptureArgs(options);
      expect(args['profiling'], {
        'sessionSampleRate': 0.25,
        'profileAppStarts': true,
      });
      final previous = SentryFlutter.native;
      addTearDown(() => SentryFlutter.native = previous);
      SentryFlutter.native = sut;
      when(
        channel.invokeMethod<void>('startProfiler'),
      ).thenAnswer((_) async {});
      await SentryFlutter.startProfiler();
      verify(channel.invokeMethod<void>('startProfiler')).called(1);
    });

    for (final platform in [MockPlatform.iOS(), MockPlatform.macOS()]) {
      test(
        'keeps manual WebView tracing out of ${platform.operatingSystem} options',
        () async {
          final options = defaultTestOptions(platform: platform)
            ..methodChannel = channel;
          // ignore: invalid_use_of_internal_member
          await Sentry.init((_) {}, options: options);
          addTearDown(Sentry.close);
          expect(
            SentryWebViewScript.build(allowedHosts: ['example.com']),
            isNotNull,
          );
          sut = createBinding(options);
          final args = await callInitAndCaptureArgs(options);
          expect(args.containsKey('webViewTracing'), isFalse);
        },
      );
    }

    test('forwards sampleRate', () async {
      final options = defaultTestOptions()
        ..platform = MockPlatform.iOS()
        ..methodChannel = channel
        ..sampleRate = 0.25;
      sut = createBinding(options);

      final args = await callInitAndCaptureArgs(options);

      expect(args['sampleRate'], 0.25);
    });

    test(
      'forwards disabled native failed request capture by default',
      () async {
        final options = defaultTestOptions()
          ..platform = MockPlatform.iOS()
          ..methodChannel = channel;
        sut = createBinding(options);

        final args = await callInitAndCaptureArgs(options);

        expect(args['captureFailedRequests'], false);
      },
    );

    test(
      'forwards enabled native failed request capture independently of Dart capture',
      () async {
        final options = defaultTestOptions()
          ..platform = MockPlatform.iOS()
          ..methodChannel = channel
          ..captureFailedRequests = false
          ..captureNativeFailedRequests = true;
        sut = createBinding(options);

        final args = await callInitAndCaptureArgs(options);

        expect(args['captureFailedRequests'], true);
      },
    );

    test(
      'forwards disabled native failed request capture independently of Dart capture',
      () async {
        final options = defaultTestOptions()
          ..platform = MockPlatform.iOS()
          ..methodChannel = channel
          ..captureFailedRequests = true
          ..captureNativeFailedRequests = false;
        sut = createBinding(options);

        final args = await callInitAndCaptureArgs(options);

        expect(args['captureFailedRequests'], false);
      },
    );
  });
}

/// Returns a matcher for the android-specific failures we expect when native
/// JNI code is unavailable in unit tests.
/// The actual functionality is tested via integration tests.
/// https://github.com/dart-lang/native/issues/1877
Matcher _nativeUnavailableMatcher({bool throwUnsupported = false}) {
  if (throwUnsupported) {
    return throwsUnsupportedError;
  }
  return throwsA(
    predicate(
      (e) =>
          e is Error &&
          e.toString().contains('Unable to locate the helper library'),
    ),
  );
}
