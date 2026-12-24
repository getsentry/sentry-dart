import 'package:collection/collection.dart';
import 'package:sentry/sentry.dart';
import 'package:sentry/src/client_reports/discard_reason.dart';
import 'package:sentry/src/telemetry/span/instrumentation/span_links.dart';
import 'package:sentry/src/telemetry/span/propagation/propagation_context.dart';
import 'package:sentry/src/telemetry/span/transaction/sentry_tracer.dart';
import 'package:sentry/src/transport/data_category.dart';
import 'package:test/test.dart';

import 'mocks.dart';
import 'mocks/mock_client_report_recorder.dart';
import 'mocks/mock_sentry_client.dart';
import 'test_utils.dart';

void main() {
  bool scopeEquals(Scope? a, Scope b) {
    return identical(a, b) ||
        a!.level == b.level &&
            a.transaction == b.transaction &&
            a.user == b.user &&
            IterableEquality().equals(a.fingerprint, b.fingerprint) &&
            IterableEquality().equals(a.breadcrumbs, b.breadcrumbs) &&
            MapEquality().equals(a.tags, b.tags) &&
            MapEquality().equals(a.extra, b.extra);
  }

  group('Hub instantiation', () {
    test('should instantiate with a dsn', () {
      final hub = Hub(defaultTestOptions());
      expect(hub.isEnabled, true);
    });
  });

  group('Hub captures', () {
    late Fixture fixture;
    late SentryEvent fakeEvent;

    setUp(() {
      fixture = Fixture();
      fakeEvent = getFakeEvent();
    });

    test('should capture event with the default scope', () async {
      final hub = fixture.getSut();
      await hub.captureEvent(fakeEvent);

      var scope = fixture.client.captureEventCalls.first.scope;

      expect(fixture.client.captureEventCalls.first.event, fakeEvent);

      expect(scopeEquals(scope, Scope(fixture.options)), true);
    });

    group('with an active streaming span', () {
      test('captureEvent passes the span on the scope', () async {
        final hub = fixture.getSut();

        await hub.startSpan('span', (span) async {
          await hub.captureEvent(fakeEvent);

          expect(
            fixture.client.captureEventCalls.single.scope?.getActiveSpan(),
            span,
          );
        });
      });

      test('captureException passes the span on the scope', () async {
        final hub = fixture.getSut();

        await hub.startSpan('span', (span) async {
          await hub.captureException(fakeException);

          expect(
            fixture.client.captureEventCalls.single.scope?.getActiveSpan(),
            span,
          );
        });
      });

      test('captureMessage passes the span on the scope', () async {
        final hub = fixture.getSut();

        await hub.startSpan('span', (span) async {
          await hub.captureMessage('message');

          expect(
            fixture.client.captureMessageCalls.single.scope?.getActiveSpan(),
            span,
          );
        });
      });

      test('captureFeedback passes the span on the scope', () async {
        final hub = fixture.getSut();

        await hub.startSpan('span', (span) async {
          await hub.captureFeedback(SentryFeedback(message: 'message'));

          expect(
            fixture.client.captureFeedbackCalls.single.scope?.getActiveSpan(),
            span,
          );
        });
      });

      test('captureException passes the active idle span', () async {
        final hub = fixture.getSut();
        final span = hub.startIdleSpan('idle');
        addTearDown(span.end);

        await hub.captureException(fakeException);

        expect(
          fixture.client.captureEventCalls.single.scope?.getActiveSpan(),
          span,
        );
      });

      test('does not set the span on the hub scope', () async {
        final hub = fixture.getSut();

        await hub.startSpan('span', (_) async {
          await hub.captureException(fakeException);
        });

        expect(hub.scope.getActiveSpan(), isNull);
      });

      test('captureException keeps a span set in withScope', () async {
        final hub = fixture.getSut();
        final explicit = hub.startInactiveSpan('explicit');

        await hub.startSpan('ambient', (_) async {
          await hub.captureException(
            fakeException,
            withScope: (scope) =>
                scope.setActiveSpan(explicit as RecordingSentrySpanV2),
          );
        });

        expect(
          fixture.client.captureEventCalls.single.scope?.getActiveSpan(),
          explicit,
        );
      });

      test('captureException prefers the span the throwable aborted', () async {
        final hub = fixture.getSut();
        final throwable = Exception('aborted');
        final aborted = hub.startInactiveSpan('aborted');
        throwableSpanLinks.link(throwable, aborted);

        await hub.startSpan('ambient', (_) async {
          await hub.captureException(throwable);
        });

        expect(
          fixture.client.captureEventCalls.single.scope?.getActiveSpan(),
          aborted,
        );
      });

      test('captureEvent prefers the span the throwable aborted', () async {
        final hub = fixture.getSut();
        final throwable = Exception('aborted');
        final aborted = hub.startInactiveSpan('aborted');
        throwableSpanLinks.link(throwable, aborted);

        await hub.startSpan('ambient', (_) async {
          await hub.captureEvent(SentryEvent(throwable: throwable));
        });

        expect(
          fixture.client.captureEventCalls.single.scope?.getActiveSpan(),
          aborted,
        );
      });

      test(
        'captureException prefers a withScope span over the aborted span',
        () async {
          final hub = fixture.getSut();
          final throwable = Exception('aborted');
          throwableSpanLinks.link(throwable, hub.startInactiveSpan('aborted'));
          final explicit = hub.startInactiveSpan('explicit');

          await hub.captureException(
            throwable,
            withScope: (scope) =>
                scope.setActiveSpan(explicit as RecordingSentrySpanV2),
          );

          expect(
            fixture.client.captureEventCalls.single.scope?.getActiveSpan(),
            explicit,
          );
        },
      );
    });

    group('with a throwable that aborted a span', () {
      test('captureException links the span after it ended', () async {
        final hub = fixture.getSut();
        final throwable = Exception('aborted');
        final aborted = hub.startInactiveSpan('aborted');
        throwableSpanLinks.link(throwable, aborted);
        aborted.end();

        await hub.captureException(throwable);

        expect(
          fixture.client.captureEventCalls.single.scope?.getActiveSpan(),
          aborted,
        );
      });

      test(
        'captureException links a reused throwable to the last span it aborted',
        () async {
          final hub = fixture.getSut();
          const throwable = FormatException('reused');
          final first = StreamingInstrumentationSpan(
            hub.startInactiveSpan('first', parentSpan: null),
          );
          first.throwable = throwable;
          await first.finish();
          final second = StreamingInstrumentationSpan(
            hub.startInactiveSpan('second', parentSpan: null),
          );
          second.throwable = throwable;
          await second.finish();

          await hub.captureException(throwable);

          expect(
            fixture.client.captureEventCalls.single.scope?.getActiveSpan(),
            second.spanReference,
          );
        },
      );

      test(
        'captureException under static tracing does not link the span',
        () async {
          final hub = fixture.getSut();
          final throwable = Exception('aborted');
          throwableSpanLinks.link(throwable, hub.startInactiveSpan('aborted'));
          fixture.options.traceLifecycle = SentryTraceLifecycle.static;

          await hub.captureException(throwable);

          expect(
            fixture.client.captureEventCalls.single.scope?.getActiveSpan(),
            isNull,
          );
        },
      );
    });

    test('should capture feedback with the default scope', () async {
      final hub = fixture.getSut();
      final feedback = SentryFeedback(message: 'message');
      await hub.captureFeedback(feedback);

      var scope = fixture.client.captureFeedbackCalls.first.scope;

      expect(fixture.client.captureFeedbackCalls.first.feedback, feedback);

      expect(scopeEquals(scope, Scope(fixture.options)), true);
    });

    test('should capture exception', () async {
      final hub = fixture.getSut();
      await hub.captureException(fakeException);

      expect(fixture.client.captureEventCalls.length, 1);
      expect(
        fixture.client.captureEventCalls.first.event.throwable,
        fakeException,
      );
      expect(fixture.client.captureEventCalls.first.scope, isNotNull);
    });

    test('should capture exception with message', () async {
      final hub = fixture.getSut();
      await hub.captureException(
        fakeException,
        message: SentryMessage('Sentry rocks'),
      );

      expect(
        fixture.client.captureEventCalls.first.event.message?.formatted,
        'Sentry rocks',
      );
    });

    test('should capture message', () async {
      final hub = fixture.getSut();
      final fakeMessage = getFakeMessage();

      await hub.captureMessage(
        fakeMessage.formatted,
        level: SentryLevel.warning,
      );

      expect(fixture.client.captureMessageCalls.length, 1);
      expect(
        fixture.client.captureMessageCalls.first.formatted,
        fakeMessage.formatted,
      );
      expect(
        fixture.client.captureMessageCalls.first.level,
        SentryLevel.warning,
      );
      expect(fixture.client.captureMessageCalls.first.scope, isNotNull);
    });

    test('should save the lastEventId', () async {
      final hub = fixture.getSut();
      final event = SentryEvent();
      final eventId = event.eventId;
      final returnedId = await hub.captureEvent(event);
      expect(eventId.toString(), returnedId.toString());
    });

    test('capture event should assign trace context', () async {
      final hub = fixture.getSut();

      final event = SentryEvent(throwable: fakeException);
      final span = NoOpSentrySpan();
      hub.setSpanContext(fakeException, span, 'test');

      await hub.captureEvent(event);
      final capturedEvent = fixture.client.captureEventCalls.first;

      expect(capturedEvent.event.transaction, 'test');
      expect(capturedEvent.event.contexts.trace, isNotNull);
    });

    test('capture exception should assign trace context', () async {
      final hub = fixture.getSut();

      final span = NoOpSentrySpan();
      hub.setSpanContext(fakeException, span, 'test');

      await hub.captureException(fakeException);
      final capturedEvent = fixture.client.captureEventCalls.first;

      expect(capturedEvent.event.transaction, 'test');
      expect(capturedEvent.event.contexts.trace, isNotNull);
    });

    test('capture exception should assign sampled trace context', () async {
      final hub = fixture.getSut();

      final span = SentrySpan(
        fixture.tracer,
        fixture._context,
        hub,
        samplingDecision: fixture._context.samplingDecision,
      );
      hub.setSpanContext(fakeException, span, 'test');

      await hub.captureException(fakeException);
      final capturedEvent = fixture.client.captureEventCalls.first;

      expect(capturedEvent.event.contexts.trace, isNotNull);
      expect(capturedEvent.event.contexts.trace!.sampled, isTrue);
    });

    test('capture exception trace context status defaults to ok', () async {
      final hub = fixture.getSut();

      final span = SentrySpan(
        fixture.tracer,
        fixture._context,
        hub,
        samplingDecision: fixture._context.samplingDecision,
      );
      hub.setSpanContext(fakeException, span, 'test');

      await hub.captureException(fakeException);
      final capturedEvent = fixture.client.captureEventCalls.first;

      expect(capturedEvent.event.contexts.trace!.status, SpanStatus.ok());
    });

    test(
      'capture exception trace context keeps span status when set',
      () async {
        final hub = fixture.getSut();

        final span = SentrySpan(
          fixture.tracer,
          fixture._context,
          hub,
          samplingDecision: fixture._context.samplingDecision,
        )..status = SpanStatus.internalError();
        hub.setSpanContext(fakeException, span, 'test');

        await hub.captureException(fakeException);
        final capturedEvent = fixture.client.captureEventCalls.first;

        expect(
          capturedEvent.event.contexts.trace!.status,
          SpanStatus.internalError(),
        );
      },
    );

    test(
      'Expando does not throw when exception type is not supported',
      () async {
        final hub = fixture.getSut();

        try {
          throw 'string error';
        } catch (exception) {
          final event = SentryEvent(throwable: exception);
          final span = NoOpSentrySpan();
          hub.setSpanContext(exception, span, 'test');

          await hub.captureEvent(event);
        }

        final capturedEvent = fixture.client.captureEventCalls.first;

        expect(capturedEvent.event.transaction, 'test');
        expect(capturedEvent.event.contexts.trace, isNotNull);
      },
    );
  });

  group('Hub transactions', () {
    late Fixture fixture;

    setUp(() {
      fixture = Fixture();
      fixture.options.traceLifecycle = SentryTraceLifecycle.static;
    });

    test(
      'start transaction with given name, op, desc and start time',
      () async {
        final hub = fixture.getSut();
        final startTime = DateTime.now();

        final tr = hub.startTransaction(
          'name',
          'op',
          startTimestamp: startTime,
          description: 'desc',
        );

        expect(tr.context.operation, 'op');
        expect(tr.context.description, 'desc');
        expect(tr.startTimestamp.isAtSameMomentAs(startTime), true);
        expect((tr as SentryTracer).name, 'name');
        expect(tr.origin, SentryTraceOrigins.manual);
      },
    );

    test('start transaction binds span to the scope', () async {
      final hub = fixture.getSut();

      final tr = hub.startTransaction(
        'name',
        'op',
        description: 'desc',
        bindToScope: true,
      );

      await hub.configureScope((Scope scope) {
        expect(scope.span, tr);
      });
    });

    test('start transaction does not bind span to the scope', () async {
      final hub = fixture.getSut();

      hub.startTransaction('name', 'op', description: 'desc');

      await hub.configureScope((Scope scope) {
        expect(scope.span, isNull);
      });
    });

    test('start transaction samples the transaction', () async {
      final hub = fixture.getSut();

      final tr = hub.startTransaction('name', 'op', description: 'desc');

      expect(tr.samplingDecision?.sampled, true);
    });

    test('start transaction does not sample the transaction', () async {
      final hub = fixture.getSut(tracesSampleRate: 0.0);

      final tr = hub.startTransaction('name', 'op', description: 'desc');

      expect(tr.samplingDecision?.sampled, false);
    });

    test(
      'start transaction runs callback with customSamplingContext',
      () async {
        double? mySampling(SentrySamplingContext samplingContext) {
          expect(samplingContext.customSamplingContext['test'], '1');
          return 0.0;
        }

        final hub = fixture.getSut(
          tracesSampleRate: null,
          tracesSampler: mySampling,
        );
        final map = {'test': '1'};

        final tr = hub.startTransaction(
          'name',
          'op',
          description: 'desc',
          customSamplingContext: map,
        );

        expect(tr.samplingDecision?.sampled, false);
      },
    );

    test('start transaction respects given sampled', () async {
      final hub = fixture.getSut();

      final tr = hub.startTransactionWithContext(
        SentryTransactionContext(
          'name',
          'op',
          samplingDecision: SentryTracesSamplingDecision(false),
        ),
      );

      expect(tr.samplingDecision?.sampled, false);
    });

    test('start transaction with context sets trace origin fallback', () async {
      final hub = fixture.getSut();
      final tr = hub.startTransactionWithContext(
        SentryTransactionContext('name', 'op'),
      );
      expect(tr.origin, SentryTraceOrigins.manual);
    });

    test('start transaction with context keeps origin', () async {
      final hub = fixture.getSut();
      final tr = hub.startTransactionWithContext(
        SentryTransactionContext('name', 'op', origin: 'auto.navigation.test'),
      );
      expect(tr.origin, 'auto.navigation.test');
    });

    test('start transaction return NoOp if performance is disabled', () async {
      final hub = fixture.getSut(tracesSampleRate: null);

      final tr = hub.startTransaction('name', 'op', description: 'desc');

      expect(tr, NoOpSentrySpan());
    });

    test('get span returns span bound to the scope', () async {
      final hub = fixture.getSut();

      final tr = hub.startTransaction(
        'name',
        'op',
        description: 'desc',
        bindToScope: true,
      );

      expect(hub.getSpan(), tr);
    });

    test('get span does not return span if not bound to the scope', () async {
      final hub = fixture.getSut();

      hub.startTransaction('name', 'op', description: 'desc');

      expect(hub.getSpan(), isNull);
    });

    test('get span does not return span if tracing is disabled', () async {
      final hub = fixture.getSut(tracesSampleRate: null);

      hub.startTransaction('name', 'op', description: 'desc');

      expect(hub.getSpan(), isNull);
    });

    test('transaction isnt captured if not sampled', () async {
      final hub = fixture.getSut(sampled: false);

      var tr = SentryTransaction(fixture.tracer);
      final id = await hub.captureTransaction(tr);

      expect(id, SentryId.empty());
    });

    test('transaction isnt captured if tracing is disabled', () async {
      final hub = fixture.getSut(tracesSampleRate: null);

      var tr = SentryTransaction(fixture.tracer);
      final id = await hub.captureTransaction(tr);

      expect(id, SentryId.empty());
    });

    test('transaction is captured', () async {
      final hub = fixture.getSut();

      var tr = SentryTransaction(fixture.tracer);
      final id = await hub.captureTransaction(tr);

      expect(id, tr.eventId);
      expect(fixture.client.captureTransactionCalls.length, 1);
    });

    test('transaction is captured with traceContext', () async {
      final hub = fixture.getSut();

      var tr = SentryTransaction(fixture.tracer);
      final context = SentryTraceContextHeader.fromJson(<String, dynamic>{
        'trace_id': '${tr.eventId}',
        'public_key': '123',
      });
      final id = await hub.captureTransaction(tr, traceContext: context);

      expect(id, tr.eventId);
      expect(fixture.client.captureTransactionCalls.length, 1);
      expect(
        fixture.client.captureTransactionCalls.first.traceContext,
        context,
      );
    });

    test('captureTransaction hint is passed to client', () async {
      final hub = fixture.getSut();

      var hint = Hint();
      var tr = SentryTransaction(fixture.tracer);
      await hub.captureTransaction(tr, hint: hint);

      expect(fixture.client.captureTransactionCalls.first.hint, hint);
    });

    test(
      'startTransactionWithContext sets traceId from scope propagationContext',
      () async {
        final hub = fixture.getSut();

        hub.scope.propagationContext = PropagationContext();
        final tr1 = hub.startTransactionWithContext(fixture._context);
        expect(
          tr1.traceContext()?.traceId,
          hub.scope.propagationContext.traceId,
        );

        hub.scope.propagationContext = PropagationContext();
        final tr2 = hub.startTransactionWithContext(fixture._context);
        expect(
          tr2.traceContext()?.traceId,
          hub.scope.propagationContext.traceId,
        );

        expect(tr1.traceContext()?.traceId, isNot(tr2.traceContext()?.traceId));
      },
    );
  });

  group('Hub traceLifecycle guards', () {
    late Fixture fixture;

    setUp(() {
      fixture = Fixture();
    });

    group('when traceLifecycle is streaming', () {
      test('startTransaction returns NoOpSentrySpan', () {
        final hub = fixture.getSut(
          traceLifecycle: SentryTraceLifecycle.stream,
          debug: true,
        );

        final tr = hub.startTransaction('name', 'op');

        expect(tr, isA<NoOpSentrySpan>());
      });

      test('startTransactionWithContext returns NoOpSentrySpan', () {
        final hub = fixture.getSut(
          traceLifecycle: SentryTraceLifecycle.stream,
          debug: true,
        );

        final tr = hub.startTransactionWithContext(
          SentryTransactionContext('name', 'op'),
        );

        expect(tr, isA<NoOpSentrySpan>());
      });
    });

    group('when traceLifecycle is static', () {
      test('startInactiveSpan returns NoOpSentrySpanV2', () {
        final hub = fixture.getSut(
          traceLifecycle: SentryTraceLifecycle.static,
          debug: true,
        );

        final span = hub.startInactiveSpan('test-span');

        expect(span, isA<NoOpSentrySpanV2>());
      });
    });
  });

  group('Hub continuous profiling', () {
    const id = '1a35c624a19946b4ae9884eae090110b';
    late Fixture fixture;
    late FakeProfiler profiler;

    setUp(() {
      fixture = Fixture();
      profiler = FakeProfiler()..currentProfilerId = id;
    });

    test('shares the profiler with hubs cloned before setup', () {
      final hub = fixture.getSut(traceLifecycle: SentryTraceLifecycle.stream);
      final clone = hub.clone();
      final profiler = FakeProfiler();
      hub.options.profiler = profiler;
      final first = hub.startInactiveSpan('first');
      final second = clone.startInactiveSpan('second');
      expect(profiler.activeRoots, {first.spanId, second.spanId});
      first.end();
      expect(profiler.activeRoots, {second.spanId});
      second.end();
      expect(profiler.activeRoots, isEmpty);
    });

    test('profiles synchronous work before lookup and releases on throw', () {
      final hub = fixture.getSut(traceLifecycle: SentryTraceLifecycle.stream);
      profiler.currentProfilerId = null;
      profiler.startId = id;
      hub.options.profiler = profiler;
      expect(
        () => hub.startSpanSync<void>('root', (root) {
          expect(root.attributes['sentry.profiler_id']?.value, id);
          hub.startSpanSync('child', (child) {
            expect(child.attributes['sentry.profiler_id']?.value, id);
            profiler.events.add('work');
          });
          throw StateError('work failed');
        }),
        throwsStateError,
      );
      expect(profiler.events, ['start', 'work', 'end']);
    });

    test('ignores a root that started before setup', () {
      final hub = fixture.getSut(traceLifecycle: SentryTraceLifecycle.stream);
      final early = hub.startInactiveSpan('during setup');
      hub.options.profiler = profiler;
      final later = hub.startInactiveSpan('after setup');
      early.end();
      expect(early.attributes, isNot(contains('sentry.profiler_id')));
      expect(later.attributes['sentry.profiler_id']?.value, id);
      expect(profiler.activeRoots, {later.spanId});
      later.end();
      expect(profiler.activeRoots, isEmpty);
    });

    test('pairs idle and inactive roots once each', () {
      final hub = fixture.getSut(traceLifecycle: SentryTraceLifecycle.stream);
      hub.options.profiler = profiler;
      final first = hub.startInactiveSpan('first');
      final second = hub.startIdleSpan('second');
      expect(profiler.activeRoots, hasLength(2));
      first.end();
      first.end();
      expect(profiler.activeRoots, hasLength(1));
      second.end();
      expect(profiler.activeRoots, hasLength(0));
    });

    test('links the initiating transaction and waits for children', () async {
      final hub = fixture.getSut(traceLifecycle: SentryTraceLifecycle.static);
      profiler.currentProfilerId = null;
      profiler.startId = id;
      hub.options.profiler = profiler;
      final root = hub.startTransaction('work', 'task', waitForChildren: true);
      final child = root.startChild('child');
      await root.finish();
      expect(profiler.activeRoots, hasLength(1));
      await child.finish();
      await pumpEventQueue();
      expect(profiler.activeRoots, isEmpty);
      expect(
        fixture.client.captureTransactionCalls.single.transaction
            .toJson()['contexts']['profile'],
        {'profiler_id': id},
      );
    });

    for (final lifecycle in SentryTraceLifecycle.values) {
      test('ignores unsampled and backdated roots in $lifecycle', () async {
        final hub = fixture.getSut(
          traceLifecycle: lifecycle,
          tracesSampleRate: 0,
        );
        hub.options.profiler = profiler;
        Future<void> record([DateTime? start]) async {
          if (lifecycle == SentryTraceLifecycle.stream) {
            hub.startInactiveSpan('work', startTimestamp: start).end();
          } else {
            await hub
                .startTransaction('work', 'task', startTimestamp: start)
                .finish();
          }
        }

        await record();
        fixture.options.tracesSampleRate = 1;
        await record(DateTime.utc(2020));
        expect(profiler.events, isEmpty);
      });
    }

    test('keeps the profile context from transaction start', () async {
      final hub = fixture.getSut(traceLifecycle: SentryTraceLifecycle.static);
      hub.options.profiler = profiler;
      final transaction = hub.startTransaction('recorded', 'task');
      profiler.currentProfilerId = null;
      await transaction.finish();
      await hub.startTransaction('outside recording', 'task').finish();

      final calls = fixture.client.captureTransactionCalls;
      expect(calls.first.transaction.toJson()['contexts']['profile'], {
        'profiler_id': id,
      });
      expect(calls.last.transaction.contexts, isNot(contains('profile')));
    });

    test('omits the live profile from backdated transactions', () async {
      final hub = fixture.getSut(traceLifecycle: SentryTraceLifecycle.static);
      hub.options.profiler = profiler;
      final transaction = hub.startTransaction(
        'previous work',
        'task',
        startTimestamp: DateTime.utc(2020),
      );
      await transaction.finish();
      expect(
        fixture.client.captureTransactionCalls.single.transaction.contexts,
        isNot(contains('profile')),
      );
    });

    test('omits the live profile from backdated streamed spans', () {
      final hub = fixture.getSut(traceLifecycle: SentryTraceLifecycle.stream);
      hub.options.profiler = profiler;
      final start = DateTime.utc(2020);
      final root = hub.startIdleSpan('previous root', startTimestamp: start);
      final child = hub.startInactiveSpan(
        'previous child',
        parentSpan: root,
        startTimestamp: start,
      );
      child.end();
      root.end();
      for (final span in [root, child]) {
        expect(span.attributes, isNot(contains('sentry.profiler_id')));
      }
    });

    test('links streamed spans independently at creation', () {
      final hub = fixture.getSut(traceLifecycle: SentryTraceLifecycle.stream);
      hub.options.profiler = profiler;
      final root = hub.startIdleSpan('recorded');
      final child = hub.startInactiveSpan('recorded child', parentSpan: root);
      profiler.currentProfilerId = null;
      final outside = hub.startInactiveSpan(
        'outside recording',
        parentSpan: root,
      );
      outside.end();
      child.end();
      root.end();

      final spans = fixture.client.captureSpanCalls;
      expect(spans, hasLength(3));
      expect(
        spans.first.span.attributes,
        isNot(contains('sentry.profiler_id')),
      );
      for (final call in spans.skip(1)) {
        expect(call.span.attributes['sentry.profiler_id']?.toJson(), {
          'type': 'string',
          'value': id,
        });
      }
    });
  });

  group('Hub scope', () {
    var hub = Hub(defaultTestOptions());
    var client = MockSentryClient();
    late SentryEvent fakeEvent;
    late SentryUser fakeUser;

    setUp(() {
      hub = Hub(defaultTestOptions());
      client = MockSentryClient();
      hub.bindClient(client);
      fakeEvent = getFakeEvent();
      fakeUser = getFakeUser();
    });

    test('returns scope', () async {
      final scope = hub.scope;
      expect(scope, isNotNull);
    });

    test('should configure its scope', () async {
      await hub.configureScope((Scope scope) {
        scope
          ..level = SentryLevel.debug
          ..fingerprint = ['1', '2'];

        scope.setUser(fakeUser);
      });
      await hub.captureEvent(fakeEvent);

      expect(client.captureEventCalls.isNotEmpty, true);
      expect(client.captureEventCalls.first.event, fakeEvent);
      expect(client.captureEventCalls.first.scope, isNotNull);
      final scope = client.captureEventCalls.first.scope;

      final otherScope = Scope(defaultTestOptions())
        ..level = SentryLevel.debug
        ..fingerprint = ['1', '2'];

      await otherScope.setUser(fakeUser);

      expect(scopeEquals(scope, otherScope), true);
    });

    test('setAttributes sets attributes on scope', () {
      hub.setAttributes({
        'attr1': SentryAttribute.string('value'),
        'attr2': SentryAttribute.int(42),
        'attr3': SentryAttribute.bool(true),
        'attr4': SentryAttribute.double(3.14),
      });
      hub.setAttributes({'merged': SentryAttribute.double(12)});

      final attributes = hub.scope.attributes;
      expect(attributes, isNotEmpty);
      expect(attributes['attr1']?.value, SentryAttribute.string('value').value);
      expect(attributes['attr2']?.value, SentryAttribute.int(42).value);
      expect(attributes['attr3']?.value, SentryAttribute.bool(true).value);
      expect(attributes['attr4']?.value, SentryAttribute.double(3.14).value);
      expect(attributes['merged']?.value, SentryAttribute.double(12).value);
    });

    test('removeAttribute removes attribute on scope', () {
      hub.setAttributes({
        'attr1': SentryAttribute.string('value'),
        'attr2': SentryAttribute.int(42),
        'attr3': SentryAttribute.bool(true),
        'attr4': SentryAttribute.double(3.14),
      });
      hub.setAttributes({'merged': SentryAttribute.double(12)});

      hub.removeAttribute('attr3');
      hub.removeAttribute('merged');

      final attributes = hub.scope.attributes;
      expect(attributes, isNotEmpty);
      expect(attributes['attr1']?.value, SentryAttribute.string('value').value);
      expect(attributes['attr2']?.value, SentryAttribute.int(42).value);
      expect(attributes['attr4']?.value, SentryAttribute.double(3.14).value);
      expect(attributes['attr3']?.value, isNull);
      expect(attributes['merged']?.value, isNull);
    });

    test('should configure scope async', () async {
      await hub.configureScope((Scope scope) async {
        await Future.delayed(Duration(milliseconds: 10));
        return scope.setUser(fakeUser);
      });

      await hub.captureEvent(fakeEvent);

      final scope = client.captureEventCalls.first.scope;
      final otherScope = Scope(defaultTestOptions());
      await otherScope.setUser(fakeUser);

      expect(scopeEquals(scope, otherScope), true);
    });

    test('should add breadcrumb to current Scope', () async {
      await hub.configureScope((Scope scope) {
        expect(0, scope.breadcrumbs.length);
      });
      await hub.addBreadcrumb(Breadcrumb(message: 'test'));
      await hub.configureScope((Scope scope) {
        expect(1, scope.breadcrumbs.length);
        expect('test', scope.breadcrumbs.first.message);
      });
    });

    test('adds feature flag to current Scope', () async {
      await hub.addFeatureFlag('foo', true);

      final flags =
          hub.scope.contexts[SentryFeatureFlags.type] as SentryFeatureFlags;
      expect(flags.values.first.flag, 'foo');
      expect(flags.values.first.result, true);
    });

    test('does not add feature flag when disabled', () async {
      await hub.close();

      await hub.addFeatureFlag('foo', true);

      expect(hub.scope.contexts[SentryFeatureFlags.type], isNull);
    });

    test('generateNewTrace creates new trace id in propagation context', () {
      final oldTraceId = hub.scope.propagationContext.traceId;

      hub.generateNewTrace();

      final newTraceId = hub.scope.propagationContext.traceId;
      expect(oldTraceId, isNot(newTraceId));
    });

    test('generateNewTrace resets sampleRand in propagation context', () {
      hub.scope.propagationContext.sampleRand = 1.0;

      hub.generateNewTrace();

      final newSampleRand = hub.scope.propagationContext.sampleRand;
      expect(newSampleRand, isNull);
    });

    test('generateNewTrace dispatches OnTraceReset with traceId', () {
      SentryId? receivedTraceId;
      hub.options.lifecycleRegistry.registerCallback<OnGenerateNewTrace>((
        event,
      ) {
        receivedTraceId = event.traceId;
      });

      hub.generateNewTrace();

      expect(receivedTraceId, isNotNull);
      expect(receivedTraceId, hub.scope.propagationContext.traceId);
    });

    test(
      'generateNewTrace dispatches OnTraceReset with spanId from active span',
      () {
        SpanId? receivedSpanId;
        hub.options.traceLifecycle = SentryTraceLifecycle.static;
        hub.options.tracesSampleRate = 1.0;
        hub.options.lifecycleRegistry.registerCallback<OnGenerateNewTrace>((
          event,
        ) {
          receivedSpanId = event.spanId;
        });

        hub.startTransaction('name', 'op', bindToScope: true);
        hub.generateNewTrace();

        expect(receivedSpanId, isNotNull);
        expect(receivedSpanId, hub.getSpan()?.context.spanId);
      },
    );

    test(
      'generateNewTrace dispatches OnTraceReset with new spanId if no active span',
      () {
        SpanId? receivedSpanId;
        hub.options.tracesSampleRate = 1.0;
        hub.options.lifecycleRegistry.registerCallback<OnGenerateNewTrace>((
          event,
        ) {
          receivedSpanId = event.spanId;
        });

        hub.generateNewTrace();

        expect(hub.getSpan(), isNull);
        expect(receivedSpanId, isNotNull);
      },
    );

    test(
      'generateNewTrace dispatches OnTraceReset with new spanId if tracing is disabled',
      () {
        SpanId? receivedSpanId;
        hub.options.tracesSampleRate = null;
        hub.options.lifecycleRegistry.registerCallback<OnGenerateNewTrace>((
          event,
        ) {
          receivedSpanId = event.spanId;
        });

        hub.generateNewTrace();

        expect(hub.getSpan(), isNull);
        expect(receivedSpanId, isNotNull);
      },
    );
  });

  group('Hub addFeatureFlag active spans', () {
    late Fixture fixture;

    setUp(() {
      fixture = Fixture();
    });

    Map<String, Map<String, dynamic>> featureFlagAttributes(SentrySpanV2 span) {
      return Map.fromEntries(
        span.attributes.entries
            .where((entry) => entry.key.startsWith('flag.evaluation.'))
            .map((entry) => MapEntry(entry.key, entry.value.toJson())),
      );
    }

    Map<String, dynamic> featureFlagData(SentryTracer span) {
      return Map.fromEntries(
        span.data.entries.where(
          (entry) => entry.key.startsWith('flag.evaluation.'),
        ),
      );
    }

    test('adds feature flag to active span', () async {
      final hub = fixture.getSut(traceLifecycle: SentryTraceLifecycle.stream);

      await hub.startSpan('checkout', (span) async {
        await hub.addFeatureFlag('checkout', true);

        expect(
          span.attributes['flag.evaluation.checkout']?.toJson(),
          equals({'value': true, 'type': 'boolean'}),
        );
      });
    });

    test(
      'does not add feature flag to static span when span v2 is active',
      () async {
        final hub = fixture.getSut(traceLifecycle: SentryTraceLifecycle.stream);
        final staticSpan = SentryTracer(
          SentryTransactionContext('root', 'operation'),
          hub,
        );
        hub.scope.span = staticSpan;

        await hub.startSpan('checkout', (span) async {
          await hub.addFeatureFlag('checkout', true);

          expect(
            span.attributes['flag.evaluation.checkout']?.toJson(),
            equals({'value': true, 'type': 'boolean'}),
          );
        });
        expect(staticSpan.data, isNot(contains('flag.evaluation.checkout')));
      },
    );

    test('updates active span feature flag in place', () async {
      final hub = fixture.getSut(traceLifecycle: SentryTraceLifecycle.stream);

      await hub.startSpan('checkout', (span) async {
        await hub.addFeatureFlag('checkout', true);
        await hub.addFeatureFlag('checkout', false);

        expect(
          featureFlagAttributes(span),
          equals({
            'flag.evaluation.checkout': {'value': false, 'type': 'boolean'},
          }),
        );
      });
    });

    test('adds at most 10 unique feature flags to active span', () async {
      final hub = fixture.getSut(traceLifecycle: SentryTraceLifecycle.stream);

      await hub.startSpan('checkout', (span) async {
        for (var i = 0; i < 11; i++) {
          await hub.addFeatureFlag('foo_$i', i.isEven);
        }

        expect(featureFlagAttributes(span).keys, hasLength(10));
        expect(span.attributes, isNot(contains('flag.evaluation.foo_10')));
      });
    });

    test(
      'updates existing active span feature flag after limit is reached',
      () async {
        final hub = fixture.getSut(traceLifecycle: SentryTraceLifecycle.stream);

        await hub.startSpan('checkout', (span) async {
          for (var i = 0; i < 10; i++) {
            await hub.addFeatureFlag('foo_$i', i.isEven);
          }
          await hub.addFeatureFlag('foo_5', true);

          expect(featureFlagAttributes(span).keys, hasLength(10));
          expect(
            span.attributes['flag.evaluation.foo_5']?.toJson(),
            equals({'value': true, 'type': 'boolean'}),
          );
        });
      },
    );

    test('does not add feature flag to ended active span', () async {
      final hub = fixture.getSut(traceLifecycle: SentryTraceLifecycle.stream);

      await hub.startSpan('checkout', (span) async {
        span.end();

        await hub.addFeatureFlag('foo', true);

        expect(span.attributes, isNot(contains('flag.evaluation.foo')));
      });
    });

    test('does not backfill existing scope flags into active span', () async {
      final hub = fixture.getSut(traceLifecycle: SentryTraceLifecycle.stream);

      await hub.addFeatureFlag('old', true);
      await hub.startSpan('checkout', (span) async {
        await hub.addFeatureFlag('new', true);

        expect(span.attributes, isNot(contains('flag.evaluation.old')));
        expect(
          span.attributes['flag.evaluation.new']?.toJson(),
          equals({'value': true, 'type': 'boolean'}),
        );
      });
    });

    test('does not propagate active span feature flags to children', () async {
      final hub = fixture.getSut(traceLifecycle: SentryTraceLifecycle.stream);

      await hub.startSpan('parent', (parent) async {
        await hub.addFeatureFlag('parent', true);

        await hub.startSpan('child', (child) async {
          await hub.addFeatureFlag('child', true);

          expect(child.attributes, isNot(contains('flag.evaluation.parent')));
        });

        expect(parent.attributes, isNot(contains('flag.evaluation.child')));
      });
    });

    test('adds feature flag to active static span', () async {
      final hub = fixture.getSut();
      final span = SentryTracer(
        SentryTransactionContext('root', 'operation'),
        hub,
      );
      hub.scope.span = span;

      await hub.addFeatureFlag('checkout', true);

      expect(span.data['flag.evaluation.checkout'], isTrue);
    });

    test('updates active static span feature flag in place', () async {
      final hub = fixture.getSut();
      final span = SentryTracer(
        SentryTransactionContext('root', 'operation'),
        hub,
      );
      hub.scope.span = span;

      await hub.addFeatureFlag('checkout', true);
      await hub.addFeatureFlag('checkout', false);

      expect(
        featureFlagData(span),
        equals({'flag.evaluation.checkout': false}),
      );
    });

    test(
      'adds at most 10 unique feature flags to active static span',
      () async {
        final hub = fixture.getSut();
        final span = SentryTracer(
          SentryTransactionContext('root', 'operation'),
          hub,
        );
        hub.scope.span = span;

        for (var i = 0; i < 11; i++) {
          await hub.addFeatureFlag('foo_$i', i.isEven);
        }

        expect(featureFlagData(span).keys, hasLength(10));
        expect(span.data, isNot(contains('flag.evaluation.foo_10')));
      },
    );

    test(
      'updates existing active static span feature flag after limit is reached',
      () async {
        final hub = fixture.getSut();
        final span = SentryTracer(
          SentryTransactionContext('root', 'operation'),
          hub,
        );
        hub.scope.span = span;

        for (var i = 0; i < 10; i++) {
          await hub.addFeatureFlag('foo_$i', i.isEven);
        }
        await hub.addFeatureFlag('foo_5', true);

        expect(featureFlagData(span).keys, hasLength(10));
        expect(span.data['flag.evaluation.foo_5'], isTrue);
      },
    );

    test('does not add feature flag to ended active static span', () async {
      final hub = fixture.getSut();
      final span = SentryTracer(
        SentryTransactionContext('root', 'operation'),
        hub,
      );
      await span.finish();
      hub.scope.span = span;

      await hub.addFeatureFlag('foo', true);

      expect(span.data, isNot(contains('flag.evaluation.foo')));
    });
  });

  group('Hub scope callback', () {
    late Fixture fixture;
    late SentryEvent fakeEvent;

    setUp(() {
      fixture = Fixture();
      fakeEvent = getFakeEvent();
    });

    test('captureEvent should handle thrown error in scope callback', () async {
      fixture.options.automatedTestMode = false;
      final hub = fixture.getSut(debug: true);
      final scopeCallbackException = Exception('error in scope callback');

      ScopeCallback scopeCallback = (Scope scope) {
        throw scopeCallbackException;
      };

      await hub.captureEvent(fakeEvent, withScope: scopeCallback);

      expect(fixture.loggedException, scopeCallbackException);
      expect(fixture.loggedLevel, SentryLevel.error);
    });

    test(
      'captureFeedback should handle thrown error in scope callback',
      () async {
        fixture.options.automatedTestMode = false;
        final hub = fixture.getSut(debug: true);
        final scopeCallbackException = Exception('error in scope callback');

        ScopeCallback scopeCallback = (Scope scope) {
          throw scopeCallbackException;
        };

        final feedback = SentryFeedback(message: 'message');
        await hub.captureFeedback(feedback, withScope: scopeCallback);

        expect(fixture.loggedException, scopeCallbackException);
        expect(fixture.loggedLevel, SentryLevel.error);
      },
    );

    test(
      'captureException should handle thrown error in scope callback',
      () async {
        fixture.options.automatedTestMode = false;
        final hub = fixture.getSut(debug: true);
        final scopeCallbackException = Exception('error in scope callback');

        ScopeCallback scopeCallback = (Scope scope) {
          throw scopeCallbackException;
        };

        final exception = Exception("captured exception");
        await hub.captureException(exception, withScope: scopeCallback);

        expect(fixture.loggedException, scopeCallbackException);
        expect(fixture.loggedLevel, SentryLevel.error);
      },
    );

    test(
      'captureMessage should handle thrown error in scope callback',
      () async {
        fixture.options.automatedTestMode = false;
        final hub = fixture.getSut(debug: true);
        final scopeCallbackException = Exception('error in scope callback');

        ScopeCallback scopeCallback = (Scope scope) {
          throw scopeCallbackException;
        };

        await hub.captureMessage("captured message", withScope: scopeCallback);

        expect(fixture.loggedException, scopeCallbackException);
        expect(fixture.loggedLevel, SentryLevel.error);
      },
    );
  });

  group('Hub Client', () {
    late Hub hub;
    late SentryClient client;
    SentryOptions options;
    late SentryEvent fakeEvent;

    setUp(() {
      options = defaultTestOptions();
      fakeEvent = getFakeEvent();
      hub = Hub(options);
      client = MockSentryClient();
      hub.bindClient(client);
    });

    test('should bind a new client', () async {
      final client2 = MockSentryClient();
      hub.bindClient(client2);
      await hub.captureEvent(fakeEvent);
      expect(client2.captureEventCalls.length, 1);
      expect(client2.captureEventCalls.first.event, fakeEvent);
      expect(client2.captureEventCalls.first.scope, isNotNull);
    });

    test('should close its client', () async {
      await hub.close();

      expect(hub.isEnabled, false);
      expect((client as MockSentryClient).closeCalls, 1);
    });
  });

  group('clone', () {
    late Fixture fixture;
    late Hub hub;
    late SentryEvent event;

    setUp(() {
      fixture = Fixture();
      hub = fixture.getSut();
      event = getFakeEvent();
    });

    tearDown(() async {
      await hub.close();
    });

    test('preserves scope tags, user and breadcrumbs', () async {
      await hub.scope.setTag('k', 'v');
      await hub.scope.setUser(SentryUser(id: 'user-1'));
      await hub.scope.addBreadcrumb(Breadcrumb(message: 'crumb'));

      final clone = hub.clone();

      expect(clone.scope.tags, {'k': 'v'});
      expect(clone.scope.user?.id, 'user-1');
      expect(clone.scope.breadcrumbs.map((breadcrumb) => breadcrumb.message), [
        'crumb',
      ]);
    });

    test('keeps the same client', () async {
      final clone = hub.clone();

      await clone.captureEvent(event);

      expect(fixture.client.captureEventCalls.single.event, event);
    });

    test('preserves the last event id', () async {
      await hub.captureEvent(event);

      final clone = hub.clone();

      expect(hub.lastEventId, event.eventId);
      expect(clone.lastEventId, hub.lastEventId);
    });

    test('keeps an enabled hub enabled', () {
      expect(hub.clone().isEnabled, isTrue);
    });

    test('keeps a disabled hub disabled', () async {
      final closedHub = fixture.getSut();
      await closedHub.close();

      expect(closedHub.clone().isEnabled, isFalse);
    });

    test('does not share scope mutations with the original', () async {
      final clone = hub.clone();

      await clone.scope.setTag('clone', 'tag');

      expect(hub.scope.tags, isNot(contains('clone')));
    });
  });

  group('Hub withScope', () {
    late Fixture fixture;

    setUp(() {
      fixture = Fixture();
    });

    test(
      'withScope can override scope attributes for that call only',
      () async {
        final hub = fixture.getSut();
        hub.setAttributes({
          'overridden': SentryAttribute.string('global'),
          'kept': SentryAttribute.bool(true),
        });

        await hub.captureMessage(
          'msg',
          withScope: (scope) async {
            // cloned scope starts with global attributes
            expect(scope.attributes['overridden']?.value, 'global');
            expect(scope.attributes['kept']?.value, true);

            // override and add one more
            scope.setAttributes({
              'overridden': SentryAttribute.string('local'),
              'extra': SentryAttribute.int(1),
            });

            expect(scope.attributes['overridden']?.value, 'local');
            expect(scope.attributes['kept']?.value, true);
            expect(scope.attributes['extra']?.value, 1);
          },
        );

        // The scope passed to the client should reflect overridden attributes
        final capturedScope = fixture.client.captureMessageCalls.last.scope!;
        expect(capturedScope.attributes['overridden']?.value, 'local');
        expect(capturedScope.attributes['kept']?.value, true);
        expect(capturedScope.attributes['extra']?.value, 1);

        // Global scope remains unchanged
        expect(hub.scope.attributes['overridden']?.value, 'global');
        expect(hub.scope.attributes['kept']?.value, true);
        expect(hub.scope.attributes.containsKey('extra'), false);
      },
    );

    test('captureEvent should create a new scope', () async {
      final hub = fixture.getSut();
      await hub.captureEvent(SentryEvent());
      await hub.captureEvent(
        SentryEvent(),
        withScope: (scope) async {
          await scope.setUser(SentryUser(id: 'foo bar'));
        },
      );
      await hub.captureEvent(SentryEvent());

      var calls = fixture.client.captureEventCalls;
      expect(calls.length, 3);
      expect(calls[0].scope?.user, isNull);
      expect(calls[1].scope?.user?.id, 'foo bar');
      expect(calls[2].scope?.user, isNull);
    });

    test('captureFeedback should create a new scope', () async {
      final hub = fixture.getSut();
      await hub.captureFeedback(SentryFeedback(message: 'message'));
      await hub.captureFeedback(
        SentryFeedback(message: 'message'),
        withScope: (scope) async {
          await scope.setUser(SentryUser(id: 'foo bar'));
        },
      );
      await hub.captureFeedback(SentryFeedback(message: 'message'));

      var calls = fixture.client.captureFeedbackCalls;
      expect(calls.length, 3);
      expect(calls[0].scope?.user, isNull);
      expect(calls[1].scope?.user?.id, 'foo bar');
      expect(calls[2].scope?.user, isNull);
    });

    test('captureException should create a new scope', () async {
      final hub = fixture.getSut();
      await hub.captureException(Exception('0'));
      await hub.captureException(
        Exception('1'),
        withScope: (scope) async {
          await scope.setUser(SentryUser(id: 'foo bar'));
        },
      );
      await hub.captureException(Exception('2'));

      var calls = fixture.client.captureEventCalls;
      expect(calls.length, 3);
      expect(calls[0].scope?.user, isNull);
      expect(calls[0].event.throwable?.toString(), 'Exception: 0');

      expect(calls[1].scope?.user?.id, 'foo bar');
      expect(calls[1].event.throwable?.toString(), 'Exception: 1');

      expect(calls[2].scope?.user, isNull);
      expect(calls[2].event.throwable?.toString(), 'Exception: 2');
    });

    test('captureMessage should create a new scope', () async {
      final hub = fixture.getSut();
      await hub.captureMessage('foo bar 0');
      await hub.captureMessage(
        'foo bar 1',
        withScope: (scope) async {
          await scope.setUser(SentryUser(id: 'foo bar'));
        },
      );
      await hub.captureMessage('foo bar 2');

      var calls = fixture.client.captureMessageCalls;
      expect(calls.length, 3);
      expect(calls[0].scope?.user, isNull);
      expect(calls[0].formatted, 'foo bar 0');

      expect(calls[1].scope?.user?.id, 'foo bar');
      expect(calls[1].formatted, 'foo bar 1');

      expect(calls[2].scope?.user, isNull);
      expect(calls[2].formatted, 'foo bar 2');
    });

    test(
      'withScope should use the same propagation context as the current scope',
      () async {
        final hub = fixture.getSut();
        late Scope clonedScope;
        final currentScope = hub.scope;
        await hub.captureEvent(
          SentryEvent(),
          withScope: (scope) async {
            clonedScope = scope;
          },
        );

        // Verify the propagation context is shared (same instance)
        expect(
          identical(
            clonedScope.propagationContext,
            currentScope.propagationContext,
          ),
          true,
          reason: 'Propagation context should be the same instance',
        );
        expect(
          clonedScope.propagationContext.traceId,
          currentScope.propagationContext.traceId,
        );
      },
    );
  });

  group('ClientReportRecorder', () {
    late Fixture fixture;

    setUp(() {
      fixture = Fixture();
    });

    test('record sample rate dropping transaction', () async {
      final hub = fixture.getSut(sampled: false);
      var transaction = SentryTransaction(fixture.tracer);
      fixture.tracer.startChild('child1');
      fixture.tracer.startChild('child2');
      fixture.tracer.startChild('child3');

      await hub.captureTransaction(transaction);

      expect(fixture.recorder.discardedEvents.length, 2);

      // we dropped the whole tracer and it has 3 span children so the span count should be 4
      // 3 children + 1 root span
      final spanCount = fixture.recorder.discardedEvents
          .firstWhere(
            (element) =>
                element.category == DataCategory.span &&
                element.reason == DiscardReason.sampleRate,
          )
          .quantity;
      expect(spanCount, 4);
    });
  });

  group('Hub Logs', () {
    late Fixture fixture;

    setUp(() {
      fixture = Fixture();
    });

    SentryLog givenLog() {
      return SentryLog(
        timestamp: DateTime.now(),
        traceId: SentryId.newId(),
        level: SentryLogLevel.info,
        body: 'test',
        attributes: {'attribute': SentryAttribute.string('value')},
      );
    }

    test('captures logs', () async {
      final hub = fixture.getSut();

      final log = givenLog();
      await hub.captureLog(log);

      expect(fixture.client.captureLogCalls.length, 1);
      expect(fixture.client.captureLogCalls.first.log, log);
    });
  });

  group('Hub Metrics', () {
    late Fixture fixture;

    setUp(() {
      fixture = Fixture();
    });

    SentryMetric givenMetric() {
      return SentryCounterMetric(
        timestamp: DateTime.now().toUtc(),
        name: 'test-metric',
        value: 1,
        traceId: SentryId.newId(),
        attributes: {'attribute': SentryAttribute.string('value')},
      );
    }

    test('captures metrics', () async {
      final hub = fixture.getSut();

      final metric = givenMetric();
      await hub.captureMetric(metric);

      expect(fixture.client.captureMetricCalls.length, 1);
      expect(fixture.client.captureMetricCalls.first.metric, metric);
    });

    test('does not capture metric when hub is disabled', () async {
      final hub = fixture.getSut();
      await hub.close();

      final metric = givenMetric();
      await hub.captureMetric(metric);

      expect(fixture.client.captureMetricCalls, isEmpty);
    });

    test('passes scope to client', () async {
      final hub = fixture.getSut();
      hub.configureScope((scope) {
        scope.setTag('test-tag', 'test-value');
      });

      final metric = givenMetric();
      await hub.captureMetric(metric);

      expect(fixture.client.captureMetricCalls.length, 1);
      final capturedScope = fixture.client.captureMetricCalls.first.scope;
      expect(capturedScope, isNotNull);
      expect(capturedScope!.tags['test-tag'], 'test-value');
    });
  });
}

class FakeProfiler implements SentryProfiler {
  String? startId;
  final activeRoots = <SpanId>{};
  final events = <String>[];
  @override
  String? currentProfilerId;

  @override
  String? onRootSpanStart(SpanId id) {
    events.add('start');
    activeRoots.add(id);
    return currentProfilerId ??= startId;
  }

  @override
  void onRootSpanEnd(SpanId id) {
    if (activeRoots.remove(id)) events.add('end');
  }
}

class Fixture {
  final client = MockSentryClient();
  final recorder = MockClientReportRecorder();

  final options = defaultTestOptions();
  late SentryTransactionContext _context;
  late SentryTracer tracer;

  SentryLevel? loggedLevel;
  String? loggedMessage;
  Object? loggedException;

  Hub getSut({
    double? tracesSampleRate = 1.0,
    TracesSamplerCallback? tracesSampler,
    bool? sampled = true,
    bool debug = false,
    SentryTraceLifecycle? traceLifecycle,
  }) {
    options.tracesSampleRate = tracesSampleRate;
    options.tracesSampler = tracesSampler;
    options.debug = debug;
    if (debug) {
      configureDiagnosticTestLogger(onLog: mockLogger);
    }
    if (traceLifecycle != null) {
      options.traceLifecycle = traceLifecycle;
    }

    final hub = Hub(options);

    // A fully configured context - won't trigger a copy in startTransaction().
    _context = SentryTransactionContext(
      'name',
      'op',
      samplingDecision: SentryTracesSamplingDecision(sampled!),
      origin: SentryTraceOrigins.manual,
    );

    tracer = SentryTracer(_context, hub);

    hub.bindClient(client);
    options.recorder = recorder;

    return hub;
  }

  void mockLogger(
    SentryLevel level,
    String message, {
    Object? error,
    StackTrace? stackTrace,
  }) {
    loggedLevel = level;
    loggedMessage = message;
    loggedException = error;
  }
}
