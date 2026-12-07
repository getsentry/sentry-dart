import 'dart:async';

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

    group('with GraphQL errors', () {
      final response = Response(
        errors: const [GraphQLError(message: 'boom')],
        response: const {},
      );

      test('emits response before event capture completes', () async {
        final emitted = <Response>[];

        fixture.listen((_) => Stream.value(response), onData: emitted.add);
        await pumpEventQueue();

        expect(fixture.pendingEvents, hasLength(1));
        expect(emitted, [response]);
      });

      test('ignores attachments added after the response', () async {
        fixture.listen(
          (_) => Stream.value(response),
          onData: (_) => fixture.addLateAttachment(),
        );
        await fixture.completeCaptures();

        expect(fixture.sentAttachmentNames, [<String>[]]);
      });
    });

    group('with link exception', () {
      final exception = ServerException(
        originalException: Exception('boom'),
        parsedResponse: null,
      );

      test('emits exception before event capture completes', () async {
        final errors = <Object>[];

        fixture.listen((_) => Stream.error(exception), onError: errors.add);
        await pumpEventQueue();

        expect(fixture.pendingEvents, hasLength(1));
        expect(errors, [exception]);
      });

      test('ignores attachments added after the exception', () async {
        fixture.listen(
          (_) => Stream.error(exception),
          onError: (_) => fixture.addLateAttachment(),
        );
        await fixture.completeCaptures();

        expect(fixture.sentAttachmentNames, [<String>[]]);
      });
    });
  });
}

class Fixture {
  /// Events that reached `beforeSend`, whose capture stays pending until
  /// [completeCaptures] or [tearDown].
  final pendingEvents = <SentryEvent>[];

  final _transport = _RecordingTransport();
  final _releaseCaptures = Completer<void>();
  final _subscriptions = <StreamSubscription<Response>>[];

  late final Hub hub;

  final request = Request(
    operation: Operation(
      document: parseString('query GetUser { user { name } }'),
      operationName: 'GetUser',
    ),
  );

  Fixture() {
    final options =
        SentryOptions(dsn: 'https://abc@def.ingest.sentry.io/1234567')
          // ignore: invalid_use_of_internal_member
          ..automatedTestMode = true
          ..transport = _transport
          ..beforeSend = (event, hint) async {
            pendingEvents.add(event);
            await _releaseCaptures.future;
            return event;
          };
    hub = Hub(options);
  }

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

  /// Attachment file names of each sent envelope.
  List<List<String?>> get sentAttachmentNames => [
    for (final envelope in _transport.envelopes)
      [
        for (final item in envelope.items)
          if (item.header.type == 'attachment') item.header.fileName,
      ],
  ];

  /// Changes the scope the way an app might in reaction to a result.
  void addLateAttachment() {
    hub.configureScope(
      (scope) =>
          scope.addAttachment(SentryAttachment.fromIntList([1], 'late.txt')),
    );
  }

  Future<void> completeCaptures() async {
    await pumpEventQueue();
    if (!_releaseCaptures.isCompleted) {
      _releaseCaptures.complete();
    }
    await pumpEventQueue();
  }

  Future<void> tearDown() async {
    // Release pending captures first: cancelling waits for a generator that is
    // still suspended in a capture.
    await completeCaptures();
    await Future.wait(_subscriptions.map((s) => s.cancel()));
    await hub.close();
  }
}

class _RecordingTransport implements Transport {
  final envelopes = <SentryEnvelope>[];

  @override
  Future<SentryId?> send(SentryEnvelope envelope) async {
    envelopes.add(envelope);
    return envelope.header.eventId;
  }
}
