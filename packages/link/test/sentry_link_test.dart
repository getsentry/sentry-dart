import 'dart:async';

import 'package:_sentry_testing/_sentry_testing.dart';
import 'package:gql/language.dart';
import 'package:gql_exec/gql_exec.dart';
import 'package:gql_link/gql_link.dart';
import 'package:sentry/sentry.dart';
import 'package:sentry_link/src/sentry_link.dart';
import 'package:test/test.dart';

void main() {
  group('$SentryLink', () {
    late Fixture fixture;

    setUp(() {
      fixture = Fixture();
    });

    tearDown(() {
      fixture.hub.releaseCaptures();
    });

    test(
      'emits GraphQL error response before event capture completes',
      () async {
        final response = Response(
          errors: const [GraphQLError(message: 'boom')],
          response: const {},
        );
        final emitted = <Response>[];

        fixture
            .getSut()
            .request(fixture.request, (_) => Stream.value(response))
            .listen(emitted.add);
        await pumpEventQueue();

        expect(fixture.hub.captureEventCalls, hasLength(1));
        expect(emitted, [response]);
      },
    );

    test('emits link exception before event capture completes', () async {
      final exception = ServerException(
        originalException: Exception('boom'),
        parsedResponse: null,
      );
      final errors = <Object>[];

      fixture
          .getSut()
          .request(fixture.request, (_) => Stream.error(exception))
          .listen(null, onError: errors.add);
      await pumpEventQueue();

      expect(fixture.hub.captureEventCalls, hasLength(1));
      expect(errors, [exception]);
    });
  });
}

class Fixture {
  final hub = _PendingCaptureHub();

  final request = Request(
    operation: Operation(
      document: parseString('query GetUser { user { name } }'),
      operationName: 'GetUser',
    ),
  );

  Link getSut() => SentryLink.link(hub: hub);
}

/// A [MockHub] whose `captureEvent` stays pending until [releaseCaptures].
class _PendingCaptureHub extends MockHub {
  final _pending = Completer<void>();

  void releaseCaptures() {
    if (!_pending.isCompleted) {
      _pending.complete();
    }
  }

  @override
  Future<SentryId> captureEvent(
    SentryEvent event, {
    dynamic stackTrace,
    Hint? hint,
    ScopeCallback? withScope,
  }) async {
    final id = await super.captureEvent(
      event,
      stackTrace: stackTrace,
      hint: hint,
      withScope: withScope,
    );
    await _pending.future;
    return id;
  }
}
