import 'package:gql/language.dart';
import 'package:gql_exec/gql_exec.dart';
import 'package:gql_link/gql_link.dart';
import 'package:sentry/sentry.dart';
import 'package:sentry_link/sentry_link.dart';
import 'package:test/test.dart';

void main() {
  group('$SentryGql', () {
    late Fixture fixture;

    setUp(() {
      fixture = Fixture();
    });

    tearDown(() async {
      await Sentry.close();
    });

    group('with only reportGraphQlErrorsAsBreadcrumbs enabled', () {
      test('reports GraphQL errors as breadcrumbs', () async {
        final sut = await fixture.getSut(
          reportGraphQlErrorsAsBreadcrumbs: true,
        );

        await fixture.executeWithGraphQlError(sut);

        expect(fixture.breadcrumbsOf('GraphQLError'), hasLength(1));
        expect(fixture.events, isEmpty);
      });

      test('reports exceptions as events', () async {
        final sut = await fixture.getSut(
          reportGraphQlErrorsAsBreadcrumbs: true,
        );

        await fixture.executeWithException(sut);

        expect(fixture.breadcrumbsOf('LinkException'), isEmpty);
        expect(fixture.events, hasLength(1));
      });

      test('adds operation name and type to breadcrumb message', () async {
        final sut = await fixture.getSut(
          reportGraphQlErrorsAsBreadcrumbs: true,
        );

        await fixture.executeWithGraphQlError(sut);

        final breadcrumb = fixture.breadcrumbsOf('GraphQLError').single;
        expect(breadcrumb.message, 'GraphQL: "GetUser" query');
      });

      test('omits breadcrumb data without sendDefaultPii', () async {
        final sut = await fixture.getSut(
          reportGraphQlErrorsAsBreadcrumbs: true,
        );

        await fixture.executeWithGraphQlError(sut);

        final breadcrumb = fixture.breadcrumbsOf('GraphQLError').single;
        expect(breadcrumb.data, isNull);
      });

      test('includes breadcrumb data with sendDefaultPii', () async {
        final sut = await fixture.getSut(
          reportGraphQlErrorsAsBreadcrumbs: true,
          sendDefaultPii: true,
        );

        await fixture.executeWithGraphQlError(sut);

        final data = fixture.breadcrumbsOf('GraphQLError').single.data;
        expect(data?['request'], containsPair('variables', {'id': '42'}));
        expect(data?['response'], containsPair('data', {'user': 'Jane'}));
      });
    });

    group('with only reportExceptionsAsBreadcrumbs enabled', () {
      test('reports exceptions as breadcrumbs', () async {
        final sut = await fixture.getSut(reportExceptionsAsBreadcrumbs: true);

        await fixture.executeWithException(sut);

        expect(fixture.breadcrumbsOf('LinkException'), hasLength(1));
        expect(fixture.events, isEmpty);
      });

      test('reports GraphQL errors as events', () async {
        final sut = await fixture.getSut(reportExceptionsAsBreadcrumbs: true);

        await fixture.executeWithGraphQlError(sut);

        expect(fixture.breadcrumbsOf('GraphQLError'), isEmpty);
        expect(fixture.events, hasLength(1));
      });

      test('omits event payload without sendDefaultPii', () async {
        final sut = await fixture.getSut(reportExceptionsAsBreadcrumbs: true);

        await fixture.executeWithGraphQlError(sut);

        final event = fixture.events.single;
        expect(event.message?.formatted, 'Error during GetUser');
        expect(event.request, isNull);
        expect(event.contexts.response, isNull);
      });

      test('includes event payload with sendDefaultPii', () async {
        final sut = await fixture.getSut(
          reportExceptionsAsBreadcrumbs: true,
          sendDefaultPii: true,
        );

        await fixture.executeWithGraphQlError(sut);

        final event = fixture.events.single;
        expect(event.request?.data, contains('query'));
        expect(event.request?.data, containsPair('variables', {'id': '42'}));
        expect(
          event.contexts.response?.data,
          containsPair('data', {'user': 'Jane'}),
        );
      });
    });
  });
}

class Fixture {
  /// Events that reached `beforeSend`, which drops them before the transport.
  final events = <SentryEvent>[];

  final _request = Request(
    operation: Operation(
      document: parseString(
        r'query GetUser($id: ID!) { user(id: $id) { name } }',
      ),
      operationName: 'GetUser',
    ),
    variables: const {'id': '42'},
  );

  /// [SentryGql.link] has no hub parameter, so the SDK is initialized globally.
  Future<Link> getSut({
    bool reportExceptionsAsBreadcrumbs = false,
    bool reportGraphQlErrorsAsBreadcrumbs = false,
    bool sendDefaultPii = false,
  }) async {
    await Sentry.init((options) {
      options
        ..dsn = 'https://abc@def.ingest.sentry.io/1234567'
        // ignore: invalid_use_of_internal_member
        ..automatedTestMode = true
        ..sendDefaultPii = sendDefaultPii
        ..beforeSend = (event, hint) {
          events.add(event);
          return null;
        };
    });

    return SentryGql.link(
      shouldStartTransaction: false,
      graphQlErrorsMarkTransactionAsFailed: false,
      reportExceptionsAsBreadcrumbs: reportExceptionsAsBreadcrumbs,
      reportGraphQlErrorsAsBreadcrumbs: reportGraphQlErrorsAsBreadcrumbs,
    );
  }

  Future<void> executeWithGraphQlError(Link sut) async {
    const response = Response(
      errors: [GraphQLError(message: 'boom')],
      data: {'user': 'Jane'},
      response: {},
    );

    await sut.request(_request, (_) => Stream.value(response)).drain<void>();
    await pumpEventQueue();
  }

  Future<void> executeWithException(Link sut) async {
    final exception = ServerException(
      originalException: Exception('boom'),
      parsedResponse: null,
    );

    await expectLater(
      sut.request(_request, (_) => Stream.error(exception)),
      emitsError(same(exception)),
    );
    await pumpEventQueue();
  }

  List<Breadcrumb> breadcrumbsOf(String category) => [
    // ignore: invalid_use_of_internal_member
    for (final breadcrumb in Sentry.currentHub.scope.breadcrumbs)
      if (breadcrumb.category == category) breadcrumb,
  ];
}
