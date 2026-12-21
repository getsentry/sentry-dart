// ignore_for_file: deprecated_member_use_from_same_package

import 'package:_sentry_testing/_sentry_testing.dart';
import 'package:collection/collection.dart';
import 'package:sentry/sentry.dart';
import 'package:sentry/src/telemetry/span/transaction/sentry_tracer.dart';
import 'package:test/test.dart';

import 'mocks.dart';
import 'mocks/mock_scope_observer.dart';
import 'test_utils.dart';

void main() {
  late Fixture fixture;

  setUp(() {
    fixture = Fixture();
  });

  test('sets $SentryLevel', () {
    final sut = fixture.getSut();

    sut.level = SentryLevel.debug;

    expect(sut.level, SentryLevel.debug);
  });

  test('sets transaction', () {
    final sut = fixture.getSut();

    sut.transaction = 'test';

    expect(sut.transaction, 'test');
  });

  test('sets transaction overwrites span name', () {
    final sut = fixture.getSut();

    sut.span = fixture.sentryTracer;
    sut.transaction = 'test';

    expect(sut.transaction, 'test');
    expect((sut.span as SentryTracer).name, 'test');
  });

  test('sets span overwrites transaction name', () {
    final sut = fixture.getSut();

    sut.span = fixture.sentryTracer;

    expect(sut.transaction, 'name');
    expect((sut.span as SentryTracer).name, 'name');
  });

  test('removing span resets transaction if not set separately', () {
    final sut = fixture.getSut();

    sut.span = fixture.sentryTracer;
    sut.span = null;

    expect(sut.transaction, isNull);
  });

  test('removing span does not reset transaction if set separately', () {
    final sut = fixture.getSut();

    sut.transaction = 'test';
    sut.span = fixture.sentryTracer;
    sut.span = null;

    expect(sut.transaction, 'test');
  });

  test('sets $SentryUser', () {
    final sut = fixture.getSut();

    final user = SentryUser(id: 'test');
    sut.setUser(user);

    expect(sut.user, user);
  });

  test('sets fingerprint', () {
    final sut = fixture.getSut();

    final fingerprints = ['test'];
    sut.fingerprint = fingerprints;

    expect(sut.fingerprint, fingerprints);
  });

  test('sets replay ID', () {
    final sut = fixture.getSut();

    sut.replayId = SentryId.fromId('1');

    expect(sut.replayId, SentryId.fromId('1'));
  });

  test('adds $Breadcrumb', () {
    final sut = fixture.getSut();

    final breadcrumb = Breadcrumb(
      message: 'test log',
      timestamp: DateTime.utc(2019),
    );
    sut.addBreadcrumb(breadcrumb);

    expect(sut.breadcrumbs.last, breadcrumb);
  });

  test('beforeBreadcrumb called with user provided hint', () {
    Hint? actual;
    BeforeBreadcrumbCallback bb = (_, hint) {
      actual = hint;
      return null;
    };
    final sut = fixture.getSut(beforeBreadcrumbCallback: bb);

    final breadcrumb = Breadcrumb(
      message: 'test log',
      timestamp: DateTime.utc(2019),
    );
    final hint = Hint.withMap({'user-name': 'joe dirt'});
    sut.addBreadcrumb(breadcrumb, hint: hint);

    expect(actual?.get('user-name'), 'joe dirt');
  });

  test('Executes and drops $Breadcrumb', () {
    final sut = fixture.getSut(
      beforeBreadcrumbCallback: fixture.beforeBreadcrumbCallback,
    );

    final breadcrumb = Breadcrumb(
      message: 'test log',
      timestamp: DateTime.utc(2019),
    );
    sut.addBreadcrumb(breadcrumb);

    expect(sut.breadcrumbs.length, 0);
  });

  test('Executes and mutates $Breadcrumb', () {
    final sut = fixture.getSut(
      beforeBreadcrumbCallback: fixture.beforeBreadcrumbMutateCallback,
    );

    final breadcrumb = Breadcrumb(
      message: 'message',
      timestamp: DateTime.utc(2019),
    );
    sut.addBreadcrumb(breadcrumb);

    expect(sut.breadcrumbs.first.message, 'new message');
  });

  test('adds $EventProcessor', () {
    final sut = fixture.getSut();

    sut.addEventProcessor(fixture.processor);

    expect(sut.eventProcessors.last, isA<DropAllEventProcessor>());
  });

  test('respects max $Breadcrumb', () {
    final maxBreadcrumbs = 2;
    final sut = fixture.getSut(maxBreadcrumbs: maxBreadcrumbs);

    final breadcrumb1 = Breadcrumb(
      message: 'test log',
      timestamp: DateTime.utc(2019),
    );
    final breadcrumb2 = Breadcrumb(
      message: 'test log',
      timestamp: DateTime.utc(2019),
    );
    final breadcrumb3 = Breadcrumb(
      message: 'test log',
      timestamp: DateTime.utc(2019),
    );
    sut.addBreadcrumb(breadcrumb1);
    sut.addBreadcrumb(breadcrumb2);
    sut.addBreadcrumb(breadcrumb3);

    expect(sut.breadcrumbs.length, maxBreadcrumbs);
  });

  test('rotates $Breadcrumb', () {
    final sut = fixture.getSut(maxBreadcrumbs: 2);

    final breadcrumb1 = Breadcrumb(
      message: 'test log',
      timestamp: DateTime.utc(2019),
    );
    final breadcrumb2 = Breadcrumb(
      message: 'test log',
      timestamp: DateTime.utc(2019),
    );
    final breadcrumb3 = Breadcrumb(
      message: 'test log',
      timestamp: DateTime.utc(2019),
    );
    sut.addBreadcrumb(breadcrumb1);
    sut.addBreadcrumb(breadcrumb2);
    sut.addBreadcrumb(breadcrumb3);

    expect(sut.breadcrumbs.first, breadcrumb2);

    expect(sut.breadcrumbs.last, breadcrumb3);
  });

  test('empty $Breadcrumb list', () {
    final maxBreadcrumbs = 0;
    final sut = fixture.getSut(maxBreadcrumbs: maxBreadcrumbs);

    final breadcrumb1 = Breadcrumb(
      message: 'test log',
      timestamp: DateTime.utc(2019),
    );
    sut.addBreadcrumb(breadcrumb1);

    expect(sut.breadcrumbs.length, maxBreadcrumbs);
  });

  test('clears $Breadcrumb list', () {
    final sut = fixture.getSut();

    final breadcrumb1 = Breadcrumb(
      message: 'test log',
      timestamp: DateTime.utc(2019),
    );
    sut.addBreadcrumb(breadcrumb1);
    sut.clear();

    expect(sut.breadcrumbs.length, 0);
  });

  test('adds $SentryAttachment', () {
    final sut = fixture.getSut();

    final attachment = SentryAttachment.fromIntList([0, 0, 0, 0], 'test.txt');
    sut.addAttachment(attachment);

    expect(sut.attachments.last, attachment);
    expect(sut.attachments.length, 1);
  });

  test('clear() removes all $SentryAttachment', () {
    final sut = fixture.getSut();

    final attachment = SentryAttachment.fromIntList([0, 0, 0, 0], 'test.txt');
    sut.addAttachment(attachment);
    expect(sut.attachments.length, 1);
    sut.clear();

    expect(sut.attachments.length, 0);
  });

  test('clearAttachments() removes all $SentryAttachment', () {
    final sut = fixture.getSut();

    final attachment = SentryAttachment.fromIntList([0, 0, 0, 0], 'test.txt');
    sut.addAttachment(attachment);
    expect(sut.attachments.length, 1);
    sut.clearAttachments();

    expect(sut.attachments.length, 0);
  });

  test('setAttribute adds attributes to scope', () {
    final sut = fixture.getSut();

    final initial = <String, SentryAttribute>{
      'str': SentryAttribute.string('foo'),
      'num': SentryAttribute.int(42),
    };
    sut.setAttributes(initial);

    expect(sut.attributes['str']?.type, 'string');
    expect(sut.attributes['str']?.value, 'foo');
    expect(sut.attributes['num']?.type, 'integer');
    expect(sut.attributes['num']?.value, 42);

    // override existing key and add a new one
    final update = <String, SentryAttribute>{
      'str': SentryAttribute.string('bar'),
      'bool': SentryAttribute.bool(true),
    };
    sut.setAttributes(update);

    expect(sut.attributes['str']?.value, 'bar');
    expect(sut.attributes['bool']?.type, 'boolean');
    expect(sut.attributes['bool']?.value, true);
    // previous non-overridden key remains
    expect(sut.attributes['num']?.value, 42);
  });

  test('removeAttribute removes attributes from scope', () {
    final sut = fixture.getSut();

    sut.setAttributes({
      'a': SentryAttribute.string('x'),
      'b': SentryAttribute.int(1),
    });
    expect(sut.attributes.length, 2);

    sut.removeAttribute('a');
    expect(sut.attributes.containsKey('a'), false);
    expect(sut.attributes['b']?.value, 1);
    expect(sut.attributes.length, 1);

    // removing a non-existent key is a no-op
    sut.removeAttribute('does-not-exist');
    expect(sut.attributes.length, 1);
    expect(sut.attributes.containsKey('b'), true);
  });

  test('sets tag', () {
    final sut = fixture.getSut();

    sut.setTag('test', 'test');

    expect(sut.tags['test'], 'test');
  });

  test('removes tag', () {
    final sut = fixture.getSut();

    sut.setTag('test', 'test');
    sut.removeTag('test');

    expect(sut.tags['test'], null);
  });

  test('sets extra', () {
    final sut = fixture.getSut();

    sut.setExtra('test', 'test');

    expect(sut.extra['test'], 'test');
  });

  test('removes extra', () {
    final sut = fixture.getSut();

    sut.setExtra('test', 'test');
    sut.removeExtra('test');

    expect(sut.extra['test'], null);
  });

  test('setActiveSpan sets the active span on scope', () {
    final sut = fixture.getSut();

    final span = fixture.createSpan(name: 'span1');
    sut.setActiveSpan(span);

    expect(sut.activeSpan, span);
    expect(sut.getActiveSpan(), span);
  });

  test('setActiveSpan overwrites the previous active span', () {
    final sut = fixture.getSut();

    final span = fixture.createSpan(name: 'span1');
    final span2 = fixture.createSpan(name: 'span2');
    sut.setActiveSpan(span);
    sut.setActiveSpan(span2);

    expect(sut.getActiveSpan(), span2);
  });

  test('clears $Scope', () {
    final sut = fixture.getSut();

    final breadcrumb1 = Breadcrumb(
      message: 'test log',
      timestamp: DateTime.utc(2019),
    );
    sut.addBreadcrumb(breadcrumb1);

    sut.level = SentryLevel.debug;
    sut.transaction = 'test';
    sut.span = null;
    sut.replayId = SentryId.newId();

    final user = SentryUser(id: 'test');
    sut.setUser(user);

    final fingerprints = ['test'];
    sut.fingerprint = fingerprints;

    sut.setTag('test', 'test');
    sut.setExtra('test', 'test');

    sut.addEventProcessor(fixture.processor);

    sut.clear();

    expect(sut.breadcrumbs.length, 0);
    expect(sut.level, null);
    expect(sut.transaction, null);
    expect(sut.span, null);
    expect(sut.user, null);
    expect(sut.fingerprint.length, 0);
    expect(sut.tags.length, 0);
    expect(sut.extra.length, 0);
    expect(sut.eventProcessors.length, 0);
    expect(sut.replayId, isNull);
    expect(sut.attributes, isEmpty);
    expect(sut.activeSpan, isNull);
  });

  test('clones', () async {
    final sut = fixture.getSut();

    await sut.addBreadcrumb(
      Breadcrumb(message: 'test log', timestamp: DateTime.utc(2019)),
    );
    sut.addAttachment(SentryAttachment.fromIntList([0, 0, 0, 0], 'test.txt'));
    sut.span = NoOpSentrySpan();
    sut.level = SentryLevel.warning;
    sut.replayId = SentryId.newId();
    await sut.setUser(SentryUser(id: 'id'));
    await sut.setTag('key', 'vakye');
    await sut.setExtra('key', 'vakye');
    sut.transaction = 'transaction';
    sut.setActiveSpan(fixture.createSpan(name: 'random-span'));

    final clone = sut.clone();
    expect(sut.user, clone.user);
    expect(sut.transaction, clone.transaction);
    expect(sut.extra, clone.extra);
    expect(sut.tags, clone.tags);
    expect(sut.breadcrumbs, clone.breadcrumbs);
    expect(sut.contexts, clone.contexts);
    expect(sut.attachments, clone.attachments);
    expect(sut.level, clone.level);
    expect(ListEquality().equals(sut.fingerprint, clone.fingerprint), true);
    expect(
      ListEquality().equals(sut.eventProcessors, clone.eventProcessors),
      true,
    );
    expect(sut.span, clone.span);
    expect(sut.replayId, clone.replayId);
    expect(sut.activeSpan, clone.activeSpan);
  });

  test('clone copies feature flags and keeps them independent', () async {
    final sut = fixture.getSut();
    await sut.setContexts(
      SentryFeatureFlags.type,
      SentryFeatureFlags(
        values: [SentryFeatureFlag(flag: 'foo', result: true)],
      ),
    );

    final clone = sut.clone();

    final originalFlags =
        sut.contexts[SentryFeatureFlags.type] as SentryFeatureFlags;
    final cloneFlags =
        clone.contexts[SentryFeatureFlags.type] as SentryFeatureFlags;

    cloneFlags.values = [SentryFeatureFlag(flag: 'bar', result: false)];

    expect(identical(originalFlags, cloneFlags), isFalse);
    expect(originalFlags.values.map((e) => e.flag), equals(['foo']));
    expect(cloneFlags.values.map((e) => e.flag), equals(['bar']));
  });

  test('clone copies attributes and keeps them independent', () {
    final sut = fixture.getSut();
    sut.setAttributes({
      'a': SentryAttribute.string('x'),
      'b': SentryAttribute.int(1),
    });

    final clone = sut.clone();

    // clone has same attributes
    expect(clone.attributes['a']?.type, 'string');
    expect(clone.attributes['a']?.value, 'x');
    expect(clone.attributes['b']?.type, 'integer');
    expect(clone.attributes['b']?.value, 1);

    // mutate clone only
    clone.setAttributes({
      'a': SentryAttribute.string('y'),
      'c': SentryAttribute.bool(true),
    });

    // original unchanged
    expect(sut.attributes['a']?.value, 'x');
    expect(sut.attributes.containsKey('c'), false);

    // clone reflects changes
    expect(clone.attributes['a']?.value, 'y');
    expect(clone.attributes['c']?.type, 'boolean');
    expect(clone.attributes['c']?.value, true);
  });

  test('clone does not additionally call observers', () async {
    final sut = fixture.getSut(scopeObserver: fixture.mockScopeObserver);

    await sut.setContexts("fixture-contexts-key", "fixture-contexts-value");
    await sut.removeContexts("fixture-contexts-key");
    await sut.setUser(SentryUser(username: "fixture-username"));
    await sut.addBreadcrumb(Breadcrumb());
    await sut.clearBreadcrumbs();
    await sut.setExtra("fixture-extra-key", "fixture-extra-value");
    await sut.removeExtra("fixture-extra-key");
    await sut.setTag("fixture-tag-key", "fixture-tag-value");
    await sut.removeTag("fixture-tag-key");

    sut.clone();

    expect(1, fixture.mockScopeObserver.numberOfSetContextsCalls);
    expect(1, fixture.mockScopeObserver.numberOfRemoveContextsCalls);
    expect(1, fixture.mockScopeObserver.numberOfSetUserCalls);
    expect(1, fixture.mockScopeObserver.numberOfAddBreadcrumbCalls);
    expect(1, fixture.mockScopeObserver.numberOfClearBreadcrumbsCalls);
    expect(1, fixture.mockScopeObserver.numberOfSetExtraCalls);
    expect(1, fixture.mockScopeObserver.numberOfRemoveExtraCalls);
    expect(1, fixture.mockScopeObserver.numberOfSetTagCalls);
    expect(1, fixture.mockScopeObserver.numberOfRemoveTagCalls);
  });

  test('clone has disabled scope sync', () async {
    final sut = fixture.getSut(scopeObserver: fixture.mockScopeObserver);
    final clone = sut.clone();

    await clone.setContexts("fixture-contexts-key", "fixture-contexts-value");
    expect(0, fixture.mockScopeObserver.numberOfSetContextsCalls);
  });

  test('clone shares propagation context to maintain trace continuity', () {
    final sut = fixture.getSut();

    // Clone the scope
    final clone = sut.clone();

    // Verify the propagation context is shared (same instance)
    expect(
      identical(sut.propagationContext, clone.propagationContext),
      true,
      reason: 'Propagation context should be the same instance',
    );
    expect(clone.propagationContext.traceId, sut.propagationContext.traceId);
  });

  group('addFeatureFlag', () {
    test('adds feature flag to contexts', () async {
      final sut = fixture.getSut();

      await sut.addFeatureFlag('foo', true);

      final flags = sut.contexts[SentryFeatureFlags.type] as SentryFeatureFlags;
      expect(flags.values.first.flag, equals('foo'));
      expect(flags.values.first.result, equals(true));
    });

    test('replaces existing feature flag as newest', () async {
      final sut = fixture.getSut();

      await sut.addFeatureFlag('foo', true);
      await sut.addFeatureFlag('bar', true);
      await sut.addFeatureFlag('foo', false);

      final flags = sut.contexts[SentryFeatureFlags.type] as SentryFeatureFlags;
      expect(flags.values.map((e) => e.flag), equals(['bar', 'foo']));
      expect(flags.values.last.result, equals(false));
    });

    test(
      'updates existing feature flag without dropping oldest in full buffer',
      () async {
        final sut = fixture.getSut();

        for (var i = 0; i < 100; i++) {
          await sut.addFeatureFlag('foo_$i', i.isEven);
        }

        await sut.addFeatureFlag('foo_50', true);

        final flags =
            sut.contexts[SentryFeatureFlags.type] as SentryFeatureFlags;
        expect(flags.values.length, equals(100));
        expect(flags.values.first.flag, equals('foo_0'));
        expect(flags.values.last.flag, equals('foo_50'));
        expect(flags.values.last.result, equals(true));
      },
    );

    test(
      'removes oldest feature flag only when adding over the limit',
      () async {
        final sut = fixture.getSut();

        for (var i = 0; i < 100; i++) {
          await sut.addFeatureFlag('foo_$i', i.isEven);
        }

        final flags =
            sut.contexts[SentryFeatureFlags.type] as SentryFeatureFlags;
        expect(flags.values.length, equals(100));
        expect(flags.values.first.flag, equals('foo_0'));

        await sut.addFeatureFlag('foo_100', true);

        final updated =
            sut.contexts[SentryFeatureFlags.type] as SentryFeatureFlags;
        expect(updated.values.length, equals(100));
        expect(updated.values.first.flag, equals('foo_1'));
        expect(updated.values.last.flag, equals('foo_100'));
        expect(updated.values.last.result, equals(true));
      },
    );

    test('keeps only the 100 most recent unique feature flags', () async {
      final sut = fixture.getSut();

      for (var i = 0; i < 105; i++) {
        await sut.addFeatureFlag('foo_$i', i.isEven);
      }

      final flags = sut.contexts[SentryFeatureFlags.type] as SentryFeatureFlags;
      expect(flags.values.length, equals(100));
      expect(flags.values.first.flag, equals('foo_5'));
      expect(flags.values.last.flag, equals('foo_104'));
    });

    test('notifies scope observers', () async {
      final sut = fixture.getSut(scopeObserver: fixture.mockScopeObserver);

      await sut.addFeatureFlag('foo', true);

      expect(fixture.mockScopeObserver.numberOfSetContextsCalls, equals(1));
    });

    test('does not change flags of already captured events', () async {
      final sut = fixture.getSut();
      await sut.addFeatureFlag('foo', true);
      final event = await sut.applyToEvent(SentryEvent(), Hint());

      await sut.addFeatureFlag('bar', true);

      final eventFlags =
          event!.contexts[SentryFeatureFlags.type] as SentryFeatureFlags;
      expect(eventFlags.values.map((e) => e.flag), equals(['foo']));
    });

    test('records feature flags usage', () async {
      final sut = fixture.getSut();

      await sut.addFeatureFlag('foo', true);

      expect(fixture.options.sdk.features, contains('featureFlags'));
    });
  });

  group('Scope apply', () {
    final scopeUser = SentryUser(
      id: '800',
      username: 'first-user',
      email: 'first@user.lan',
      ipAddress: '127.0.0.1',
      data: const <String, String>{'first-sign-in': '2020-01-01'},
    );

    final breadcrumb = Breadcrumb(message: 'Authenticated');

    test('keeps different users separate across events', () async {
      final sut = fixture.getSut();
      await sut.setUser(SentryUser(id: 'a', email: 'a@example.com'));

      final event = await sut.applyToEvent(
        SentryEvent(user: SentryUser(id: 'b')),
        Hint(),
      );
      final next = await sut.applyToEvent(SentryEvent(), Hint());

      expect(event?.user?.toJson(), {'id': 'b'});
      expect(next?.user?.toJson(), {'id': 'a', 'email': 'a@example.com'});
    });

    for (final (scopeId, eventId) in [
      ('a', null),
      (null, 'b'),
      (null, null),
      ('', ''),
    ]) {
      test(
        'keeps users separate without matching nonempty IDs ($scopeId, $eventId)',
        () async {
          final sut = fixture.getSut();
          await sut.setUser(SentryUser(id: scopeId, email: 'a@example.com'));
          final user = SentryUser(id: eventId, username: 'other');

          final event = await sut.applyToEvent(SentryEvent(user: user), Hint());

          expect(event?.user?.username, 'other');
          expect(event?.user?.id, eventId);
          expect(event?.user?.email, isNull);
        },
      );
    }

    test(
      'preserves unknown fields for the same user with event precedence',
      () async {
        final sut = fixture.getSut();
        await sut.setUser(
          SentryUser.fromJson({'id': 'a', 'scopeOnly': 1, 'shared': 'scope'}),
        );
        final user = SentryUser.fromJson({
          'id': 'a',
          'eventOnly': 2,
          'shared': 'event',
        });

        final event = await sut.applyToEvent(SentryEvent(user: user), Hint());

        expect(event?.user?.toJson(), {
          'id': 'a',
          'scopeOnly': 1,
          'eventOnly': 2,
          'shared': 'event',
        });
      },
    );

    test(
      'fills missing fields for the same user without changing the scope',
      () async {
        final sut = fixture.getSut();
        await sut.setUser(
          SentryUser(id: 'a', email: 'a@example.com', username: 'old'),
        );

        final event = await sut.applyToEvent(
          SentryEvent(
            user: SentryUser(id: 'a', username: 'new'),
          ),
          Hint(),
        );

        expect(event?.user?.email, 'a@example.com');
        expect(event?.user?.username, 'new');
        expect(sut.user?.username, 'old');
      },
    );

    test('apply context to event', () async {
      final event = SentryEvent(
        tags: const {'etag': '987'},
        extra: const {'e-infos': 'abc'},
      );
      final scope = Scope(defaultTestOptions())
        ..fingerprint = ['example-dart']
        ..transaction = '/example/app'
        ..level = SentryLevel.warning
        ..addEventProcessor(AddTagsEventProcessor({'page-locale': 'en-us'}));

      await scope.addBreadcrumb(breadcrumb);
      await scope.setTag('build', '579');
      await scope.setExtra('company-name', 'Dart Inc');
      await scope.setContexts('theme', 'material');
      await scope.setContexts(
        SentryFeatureFlags.type,
        SentryFeatureFlags(
          values: [SentryFeatureFlag(flag: 'foo', result: true)],
        ),
      );
      await scope.setUser(scopeUser);

      final updatedEvent = await scope.applyToEvent(event, Hint());

      expect(updatedEvent?.user, scopeUser);
      expect(updatedEvent?.transaction, '/example/app');
      expect(updatedEvent?.fingerprint, ['example-dart']);
      expect(updatedEvent?.breadcrumbs, [breadcrumb]);
      expect(updatedEvent?.level, SentryLevel.warning);
      expect(updatedEvent?.tags, {
        'etag': '987',
        'build': '579',
        'page-locale': 'en-us',
      });
      expect(updatedEvent?.extra, {
        'e-infos': 'abc',
        'company-name': 'Dart Inc',
      });
      expect(updatedEvent?.contexts['theme'], {'value': 'material'});
      expect(
        updatedEvent?.contexts[SentryFeatureFlags.type]?.values.first.flag,
        'foo',
      );
      expect(
        updatedEvent?.contexts[SentryFeatureFlags.type]?.values.first.result,
        true,
      );
    });

    test('apply trace context to event with active span', () async {
      final event = SentryEvent();
      final scope = Scope(defaultTestOptions())..span = fixture.sentryTracer;

      final updatedEvent = await scope.applyToEvent(event, Hint());

      expect(updatedEvent?.contexts['trace'] is SentryTraceContext, isTrue);
    });

    test('apply trace context to event with active streaming span', () async {
      final event = SentryEvent();
      final parent = fixture.createSpan(name: 'parent');
      final span = RecordingSentrySpanV2.child(
        parent: parent,
        name: 'child',
        onSpanEnd: (_) async {},
        clock: fixture.options.clock,
        dscCreator: (_) =>
            SentryTraceContextHeader(SentryId.newId(), 'publicKey'),
      );
      final scope = Scope(defaultTestOptions())..setActiveSpan(span);

      final updatedEvent = await scope.applyToEvent(event, Hint());

      final traceContext = updatedEvent?.contexts.trace;
      expect(traceContext?.traceId, span.traceId);
      expect(traceContext?.spanId, span.spanId);
      expect(traceContext?.parentSpanId, parent.spanId);
      expect(traceContext?.sampled, isTrue);
    });

    group('with active streaming child span', () {
      late RecordingSentrySpanV2 span;

      setUp(() {
        span = RecordingSentrySpanV2.child(
          parent: fixture.createSpan(name: 'segment'),
          name: 'child',
          onSpanEnd: (_) async {},
          clock: fixture.options.clock,
          dscCreator: (_) =>
              SentryTraceContextHeader(SentryId.newId(), 'publicKey'),
        );
      });

      test('applies the segment name as transaction', () async {
        final scope = Scope(defaultTestOptions())..setActiveSpan(span);

        final updatedEvent = await scope.applyToEvent(SentryEvent(), Hint());

        expect(updatedEvent?.transaction, 'segment');
      });

      test('keeps the event transaction', () async {
        final scope = Scope(defaultTestOptions())..setActiveSpan(span);

        final updatedEvent = await scope.applyToEvent(
          SentryEvent(transaction: 'event'),
          Hint(),
        );

        expect(updatedEvent?.transaction, 'event');
      });

      test('keeps the scope transaction', () async {
        final scope = Scope(defaultTestOptions())
          ..transaction = 'scope'
          ..setActiveSpan(span);

        final updatedEvent = await scope.applyToEvent(SentryEvent(), Hint());

        expect(updatedEvent?.transaction, 'scope');
      });

      test('keeps a trace context already on the event', () async {
        final scope = Scope(defaultTestOptions())..setActiveSpan(span);
        final event = SentryEvent()
          ..contexts.trace = SentryTraceContext(operation: 'existing');

        final updatedEvent = await scope.applyToEvent(event, Hint());

        expect(updatedEvent?.transaction, isNull);
      });
    });

    test(
      'apply trace context operation from active streaming span sentry.op',
      () async {
        final span = fixture.createSpan()
          ..setAttribute('sentry.op', SentryAttribute.string('http.client'));
        final scope = Scope(defaultTestOptions())..setActiveSpan(span);

        final updatedEvent = await scope.applyToEvent(SentryEvent(), Hint());

        expect(updatedEvent?.contexts.trace?.operation, 'http.client');
      },
    );

    test(
      'apply default trace context operation when active streaming span has no sentry.op',
      () async {
        final scope = Scope(defaultTestOptions())
          ..setActiveSpan(fixture.createSpan());

        final updatedEvent = await scope.applyToEvent(SentryEvent(), Hint());

        expect(updatedEvent?.contexts.trace?.operation, 'default');
      },
    );

    test(
      'trace context status defaults to ok when active span has no status',
      () async {
        final event = SentryEvent();
        final scope = Scope(defaultTestOptions())..span = fixture.sentryTracer;

        final updatedEvent = await scope.applyToEvent(event, Hint());

        expect(updatedEvent?.contexts.trace?.status, SpanStatus.ok());
      },
    );

    test('trace context keeps the active span status when set', () async {
      final event = SentryEvent();
      final tracer = fixture.sentryTracer..status = SpanStatus.aborted();
      final scope = Scope(defaultTestOptions())..span = tracer;

      final updatedEvent = await scope.applyToEvent(event, Hint());

      expect(updatedEvent?.contexts.trace?.status, SpanStatus.aborted());
    });

    test(
      'trace context status defaults to ok with active streaming span',
      () async {
        final scope = Scope(defaultTestOptions())
          ..setActiveSpan(fixture.createSpan());

        final updatedEvent = await scope.applyToEvent(SentryEvent(), Hint());

        expect(updatedEvent?.contexts.trace?.status, SpanStatus.ok());
      },
    );

    test(
      'trace context status is internal error when active streaming span errored',
      () async {
        final span = fixture.createSpan()..status = SentrySpanStatusV2.error;
        final scope = Scope(defaultTestOptions())..setActiveSpan(span);

        final updatedEvent = await scope.applyToEvent(SentryEvent(), Hint());

        expect(
          updatedEvent?.contexts.trace?.status,
          SpanStatus.internalError(),
        );
      },
    );

    test(
      'trace context status defaults to ok with propagation context',
      () async {
        final event = SentryEvent();
        final scope = Scope(defaultTestOptions());

        final updatedEvent = await scope.applyToEvent(event, Hint());

        expect(updatedEvent?.contexts.trace?.status, SpanStatus.ok());
      },
    );

    test('apply trace context to event with propagation context', () async {
      final event = SentryEvent();
      final event2 = SentryEvent();
      final scope = Scope(defaultTestOptions());

      final updatedEvent = await scope.applyToEvent(event, Hint());

      final traceContext =
          updatedEvent?.contexts['trace'] as SentryTraceContext;
      final spanId1 = traceContext.spanId;
      expect(traceContext.traceId, scope.propagationContext.traceId);

      final updatedEvent2 = await scope.applyToEvent(event2, Hint());
      final traceContext2 =
          updatedEvent2?.contexts['trace'] as SentryTraceContext;
      final spanId2 = traceContext2.spanId;

      // trace contexts from the scope should always re-generate span ids
      expect(spanId1, isNot(spanId2));
    });

    test(
      'should not apply the scope properties when event already has it ',
      () async {
        final eventUser = SentryUser(id: '123');
        final eventBreadcrumb = Breadcrumb(message: 'event-breadcrumb');

        final event = SentryEvent(
          transaction: '/event/transaction',
          user: eventUser,
          fingerprint: ['event-fingerprint'],
          breadcrumbs: [eventBreadcrumb],
        );
        final scope = Scope(defaultTestOptions())
          ..fingerprint = ['example-dart']
          ..transaction = '/example/app';

        await scope.addBreadcrumb(breadcrumb);
        await scope.setUser(scopeUser);

        final updatedEvent = await scope.applyToEvent(event, Hint());

        expect(updatedEvent?.user, isNotNull);
        expect(updatedEvent?.user?.id, eventUser.id);
        expect(updatedEvent?.transaction, '/event/transaction');
        expect(updatedEvent?.fingerprint, ['event-fingerprint']);
        expect(updatedEvent?.breadcrumbs, [eventBreadcrumb]);
      },
    );

    test(
      'should not apply the scope.contexts values if the event already has it',
      () async {
        final event = SentryEvent(
          contexts: Contexts(
            device: SentryDevice(name: 'event-device'),
            app: SentryApp(name: 'event-app'),
            gpu: SentryGpu(name: 'event-gpu'),
            runtimes: [SentryRuntime(name: 'event-runtime')],
            browser: SentryBrowser(name: 'event-browser'),
            operatingSystem: SentryOperatingSystem(name: 'event-os'),
          ),
        );
        final scope = Scope(defaultTestOptions());
        await scope.setContexts(
          SentryDevice.type,
          SentryDevice(name: 'context-device'),
        );
        await scope.setContexts(SentryApp.type, SentryApp(name: 'context-app'));
        await scope.setContexts(SentryGpu.type, SentryGpu(name: 'context-gpu'));
        await scope.setContexts(SentryRuntime.listType, [
          SentryRuntime(name: 'context-runtime'),
        ]);
        await scope.setContexts(
          SentryBrowser.type,
          SentryBrowser(name: 'context-browser'),
        );
        await scope.setContexts(
          SentryOperatingSystem.type,
          SentryOperatingSystem(name: 'context-os'),
        );

        final updatedEvent = await scope.applyToEvent(event, Hint());

        expect(updatedEvent?.contexts[SentryDevice.type].name, 'event-device');
        expect(updatedEvent?.contexts[SentryApp.type].name, 'event-app');
        expect(updatedEvent?.contexts[SentryGpu.type].name, 'event-gpu');
        expect(
          updatedEvent?.contexts[SentryRuntime.listType].first.name,
          'event-runtime',
        );
        expect(
          updatedEvent?.contexts[SentryBrowser.type].name,
          'event-browser',
        );
        expect(
          updatedEvent?.contexts[SentryOperatingSystem.type].name,
          'event-os',
        );
      },
    );

    test('should apply the scope.contexts values', () async {
      final event = SentryEvent();
      final scope = Scope(defaultTestOptions());
      await scope.setContexts(
        SentryDevice.type,
        SentryDevice(name: 'context-device'),
      );
      await scope.setContexts(SentryApp.type, SentryApp(name: 'context-app'));
      await scope.setContexts(SentryGpu.type, SentryGpu(name: 'context-gpu'));
      await scope.setContexts(SentryRuntime.listType, [
        SentryRuntime(name: 'context-runtime'),
      ]);
      await scope.setContexts(
        SentryBrowser.type,
        SentryBrowser(name: 'context-browser'),
      );
      await scope.setContexts(
        SentryOperatingSystem.type,
        SentryOperatingSystem(name: 'context-os'),
      );
      await scope.setContexts('theme', 'material');
      await scope.setContexts('version', 9);
      await scope.setContexts('location', {'city': 'London'});
      await scope.setContexts('items', [1, 2, 3]);

      final updatedEvent = await scope.applyToEvent(event, Hint());

      expect(updatedEvent?.contexts[SentryDevice.type].name, 'context-device');
      expect(updatedEvent?.contexts[SentryApp.type].name, 'context-app');
      expect(updatedEvent?.contexts[SentryGpu.type].name, 'context-gpu');
      expect(
        updatedEvent?.contexts[SentryRuntime.listType].first.name,
        'context-runtime',
      );
      expect(
        updatedEvent?.contexts[SentryBrowser.type].name,
        'context-browser',
      );
      expect(
        updatedEvent?.contexts[SentryOperatingSystem.type].name,
        'context-os',
      );
      expect(updatedEvent?.contexts['theme']['value'], 'material');
      expect(updatedEvent?.contexts['version']['value'], 9);
      expect(updatedEvent?.contexts['location'], {'city': 'London'});
      final items = updatedEvent?.contexts['items'];
      expect(items['value'], [1, 2, 3]);
    });

    test('should apply the scope level', () async {
      final event = SentryEvent(level: SentryLevel.warning);
      final scope = Scope(defaultTestOptions())..level = SentryLevel.error;

      final updatedEvent = await scope.applyToEvent(event, Hint());

      expect(updatedEvent?.level, SentryLevel.error);
    });

    test('should apply the scope transaction from the span', () async {
      final event = SentryEvent();
      final scope = Scope(defaultTestOptions())..span = fixture.sentryTracer;

      final updatedEvent = await scope.applyToEvent(event, Hint());

      expect(updatedEvent?.transaction, 'name');
    });

    test('should not apply breadcrumbs if feedback event', () async {
      final feedback = SentryFeedback(message: 'fixture-message');
      final feedbackEvent = SentryEvent(
        type: 'feedback',
        contexts: Contexts(feedback: feedback),
        level: SentryLevel.info,
      );
      final scope = Scope(defaultTestOptions());
      await scope.addBreadcrumb(Breadcrumb(message: 'fixture-breadcrumb'));

      final updatedEvent = await scope.applyToEvent(feedbackEvent, Hint());

      expect(updatedEvent?.breadcrumbs, isNull);
    });

    test('should not apply extras if feedback event', () async {
      final feedback = SentryFeedback(message: 'fixture-message');
      final feedbackEvent = SentryEvent(
        type: 'feedback',
        contexts: Contexts(feedback: feedback),
        level: SentryLevel.info,
      );
      final scope = Scope(defaultTestOptions());
      await scope.setExtra('fixture-extra-key', 'fixture-extra-value');

      final updatedEvent = await scope.applyToEvent(feedbackEvent, Hint());

      expect(updatedEvent?.extra, isNull);
    });
  });

  test('event processor drops the event', () async {
    final sut = fixture.getSut();

    sut.addEventProcessor(fixture.processor);

    final event = SentryEvent();
    var newEvent = await sut.applyToEvent(event, Hint());

    expect(newEvent, isNull);
  });

  test('should not apply fingerprint if transaction', () async {
    var tr = SentryTransaction(fixture.sentryTracer);
    final scope = Scope(defaultTestOptions())..fingerprint = ['test'];

    final updatedTr = await scope.applyToEvent(tr, Hint());

    expect(updatedTr?.fingerprint, isNull);
  });

  test('should not apply level if transaction', () async {
    var tr = SentryTransaction(fixture.sentryTracer);
    final scope = Scope(defaultTestOptions())..level = SentryLevel.error;

    final updatedTr = await scope.applyToEvent(tr, Hint());

    expect(updatedTr?.level, isNull);
  });

  test('apply sampled to trace', () async {
    var tr = SentryTransaction(fixture.sentryTracer);
    final scope = Scope(defaultTestOptions())..level = SentryLevel.error;

    final updatedTr = await scope.applyToEvent(tr, Hint());

    expect(updatedTr?.contexts.trace?.sampled, isTrue);
  });

  test('addBreadcrumb should call scope observers', () async {
    final sut = fixture.getSut(scopeObserver: fixture.mockScopeObserver);
    await sut.addBreadcrumb(Breadcrumb());

    expect(true, fixture.mockScopeObserver.calledAddBreadcrumb);
  });

  test(
    'addBreadcrumb passes processed breadcrumb to scope observers',
    () async {
      final sut = fixture.getSut(
        scopeObserver: fixture.mockScopeObserver,
        beforeBreadcrumbCallback: (Breadcrumb? breadcrumb, Hint hint) {
          breadcrumb?.message = "modified";
          return breadcrumb;
        },
      );
      await sut.addBreadcrumb(Breadcrumb());

      expect(fixture.mockScopeObserver.addedBreadcrumbs[0].message, "modified");
    },
  );

  test('clearBreadcrumbs should call scope observers', () async {
    final sut = fixture.getSut(scopeObserver: fixture.mockScopeObserver);
    await sut.clearBreadcrumbs();

    expect(true, fixture.mockScopeObserver.calledClearBreadcrumbs);
  });

  test('removeContexts should call scope observers', () async {
    final sut = fixture.getSut(scopeObserver: fixture.mockScopeObserver);
    await sut.removeContexts('fixture-key');

    expect(true, fixture.mockScopeObserver.calledRemoveContexts);
  });

  test('removeExtra should call scope observers', () async {
    final sut = fixture.getSut(scopeObserver: fixture.mockScopeObserver);
    await sut.removeExtra('fixture-key');

    expect(true, fixture.mockScopeObserver.calledRemoveExtra);
  });

  test('removeTag should call scope observers', () async {
    final sut = fixture.getSut(scopeObserver: fixture.mockScopeObserver);
    await sut.removeTag('fixture-key');

    expect(true, fixture.mockScopeObserver.calledRemoveTag);
  });

  test('setContexts should call scope observers', () async {
    final sut = fixture.getSut(scopeObserver: fixture.mockScopeObserver);
    await sut.setContexts('fixture-key', 'fixture-value');

    expect(true, fixture.mockScopeObserver.calledSetContexts);
  });

  test('setExtra should call scope observers', () async {
    final sut = fixture.getSut(scopeObserver: fixture.mockScopeObserver);
    await sut.setExtra('fixture-key', 'fixture-value');

    expect(true, fixture.mockScopeObserver.calledSetExtra);
  });

  test('setTag should call scope observers', () async {
    final sut = fixture.getSut(scopeObserver: fixture.mockScopeObserver);
    await sut.setTag('fixture-key', 'fixture-value');

    expect(true, fixture.mockScopeObserver.calledSetTag);
  });

  test('setUser should call scope observers', () async {
    final sut = fixture.getSut(scopeObserver: fixture.mockScopeObserver);
    await sut.setUser(null);

    expect(true, fixture.mockScopeObserver.calledSetUser);
  });

  group("Scope exceptions", () {
    test("addBreadcrumb with beforeBreadcrumb error handled ", () async {
      final exception = Exception("before breadcrumb exception");

      fixture.options.automatedTestMode = false;
      final sut = fixture.getSut(
        beforeBreadcrumbCallback: (Breadcrumb? breadcrumb, Hint hint) {
          throw exception;
        },
        debug: true,
      );

      final breadcrumb = Breadcrumb(
        message: 'test log',
        timestamp: DateTime.utc(2019),
      );

      await sut.addBreadcrumb(breadcrumb);

      expect(fixture.loggedException, exception);
      expect(fixture.loggedLevel, SentryLevel.error);
      expect(sut.breadcrumbs, isEmpty);
    });

    test("clone with beforeBreadcrumb error handled ", () async {
      var numberOfBeforeBreadcrumbCalls = 0;
      final exception = Exception("before breadcrumb exception");

      fixture.options.automatedTestMode = false;
      final sut = fixture.getSut(
        beforeBreadcrumbCallback: (Breadcrumb? breadcrumb, Hint hint) {
          if (numberOfBeforeBreadcrumbCalls > 0) {
            throw exception;
          }
          numberOfBeforeBreadcrumbCalls += 1;
          return breadcrumb;
        },
        debug: true,
      );

      final breadcrumb = Breadcrumb(
        message: 'test log',
        timestamp: DateTime.utc(2019),
      );
      await sut.addBreadcrumb(breadcrumb);
      sut.clone();

      expect(fixture.loggedException, exception);
      expect(fixture.loggedLevel, SentryLevel.error);
    });
  });

  // addBreadcrumb
  // clone
}

class Fixture {
  final mockScopeObserver = MockScopeObserver();

  final options = defaultTestOptions();

  final sentryTracer = SentryTracer(
    SentryTransactionContext(
      'name',
      'op',
      samplingDecision: SentryTracesSamplingDecision(true),
    ),
    MockHub(),
  );

  SentryLevel? loggedLevel;
  Object? loggedException;

  RecordingSentrySpanV2 createSpan({String name = 'test-span'}) {
    return RecordingSentrySpanV2.root(
      name: name,
      traceId: SentryId.newId(),
      onSpanEnd: (_) async {},
      clock: options.clock,
      dscCreator: (_) =>
          SentryTraceContextHeader(SentryId.newId(), 'publicKey'),
      samplingDecision: SentryTracesSamplingDecision(true),
    );
  }

  Scope getSut({
    int maxBreadcrumbs = 100,
    BeforeBreadcrumbCallback? beforeBreadcrumbCallback,
    ScopeObserver? scopeObserver,
    bool debug = false,
  }) {
    options.maxBreadcrumbs = maxBreadcrumbs;
    options.beforeBreadcrumb = beforeBreadcrumbCallback;
    options.debug = debug;
    if (debug) {
      configureDiagnosticTestLogger(onLog: mockLogger);
    }

    if (scopeObserver != null) {
      options.addScopeObserver(scopeObserver);
    }
    return Scope(options);
  }

  EventProcessor get processor => DropAllEventProcessor();

  Breadcrumb? beforeBreadcrumbCallback(Breadcrumb? breadcrumb, Hint hint) =>
      null;

  Breadcrumb? beforeBreadcrumbMutateCallback(
    Breadcrumb? breadcrumb,
    Hint hint,
  ) {
    breadcrumb?.message = 'new message';
    return breadcrumb;
  }

  void mockLogger(
    SentryLevel level,
    String message, {
    Object? error,
    StackTrace? stackTrace,
  }) {
    loggedLevel = level;
    loggedException = error;
  }
}

class AddTagsEventProcessor implements EventProcessor {
  final Map<String, String> tags;

  AddTagsEventProcessor(this.tags);

  @override
  SentryEvent? apply(SentryEvent event, Hint hint) {
    return event..tags?.addAll(tags);
  }
}
