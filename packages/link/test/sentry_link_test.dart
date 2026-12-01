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

    tearDown(() async {
      await fixture.tearDown();
    });

    test(
      'emits GraphQL error response before event capture completes',
      () async {
        final response = Response(
          errors: const [GraphQLError(message: 'boom')],
          response: const {},
        );
        final emitted = <Response>[];

        fixture.listen((_) => Stream.value(response), onData: emitted.add);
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

      fixture.listen((_) => Stream.error(exception), onError: errors.add);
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

  final _subscriptions = <StreamSubscription<Response>>[];

  Link getSut() => SentryLink.link(hub: hub);

  /// Listens and records events instead of using `expectLater`, so a result
  /// held back by a pending capture fails the test right away instead of
  /// timing out.
  void listen(
    NextLink forward, {
    void Function(Response)? onData,
    Function? onError,
  }) {
    _subscriptions.add(
      getSut().request(request, forward).listen(onData, onError: onError),
    );
  }

  Future<void> tearDown() async {
    await Future.wait(_subscriptions.map((s) => s.cancel()));
    hub.releaseCaptures();
  }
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
