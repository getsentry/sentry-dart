import 'dart:async';

import 'package:gql/language.dart';
import 'package:gql_exec/gql_exec.dart';
import 'package:gql_link/gql_link.dart';
import 'package:sentry/sentry.dart';
import 'package:sentry_link/sentry_link.dart';
import 'package:test/test.dart';

void main() {
  group('$SentryGql', () {
    final request = Request(
      operation: Operation(
        document: parseString(
          r'query GetUser($id: ID!) { user(id: $id) { name } }',
        ),
        operationName: 'GetUser',
      ),
      variables: const {'id': '42'},
    );

    final errorResponse = Response(
      errors: const [GraphQLError(message: 'User not found')],
      response: const {},
    );

    tearDown(() async {
      await Sentry.close();
    });

    Future<void> initSdk({bool sendDefaultPii = false}) async {
      await Sentry.init((options) {
        options
          ..dsn = 'https://abc@def.ingest.sentry.io/1234567'
          // ignore: invalid_use_of_internal_member
          ..automatedTestMode = true
          ..sendDefaultPii = sendDefaultPii
          // The event the GraphQL error test captures is not under test;
          // drop it before it reaches the transport.
          ..beforeSend = (event, hint) => null;
      });
    }

    List<Breadcrumb> breadcrumbsOf(String category) => Sentry
        // ignore: invalid_use_of_internal_member
        .currentHub
        // ignore: invalid_use_of_internal_member
        .scope
        .breadcrumbs
        .where((breadcrumb) => breadcrumb.category == category)
        .toList();

    Link linkWith({
      bool reportExceptionsAsBreadcrumbs = false,
      bool reportGraphQlErrorsAsBreadcrumbs = false,
    }) {
      return SentryGql.link(
        shouldStartTransaction: false,
        graphQlErrorsMarkTransactionAsFailed: false,
        reportExceptionsAsBreadcrumbs: reportExceptionsAsBreadcrumbs,
        reportGraphQlErrorsAsBreadcrumbs: reportGraphQlErrorsAsBreadcrumbs,
      );
    }

    test('reports GraphQL errors as breadcrumbs when only the GraphQL flag is '
        'enabled', () async {
      await initSdk();

      final link = linkWith(reportGraphQlErrorsAsBreadcrumbs: true);
      await link.request(request, (_) => Stream.value(errorResponse)).first;
      await pumpEventQueue();

      final breadcrumbs = breadcrumbsOf('GraphQLError');
      expect(breadcrumbs, hasLength(1));
      expect(breadcrumbs.single.level, SentryLevel.error);
    });

    test(
      'does not report GraphQL errors as breadcrumbs when only the exception '
      'flag is enabled',
      () async {
        await initSdk();

        final link = linkWith(reportExceptionsAsBreadcrumbs: true);
        await link.request(request, (_) => Stream.value(errorResponse)).first;
        await pumpEventQueue();

        expect(breadcrumbsOf('GraphQLError'), isEmpty);
      },
    );

    test('reports exceptions as breadcrumbs when enabled', () async {
      await initSdk();

      final link = linkWith(reportExceptionsAsBreadcrumbs: true);
      final exception = ServerException(
        originalException: Exception('boom'),
        parsedResponse: null,
      );

      await expectLater(
        link.request(request, (_) => Stream.error(exception)).first,
        throwsA(same(exception)),
      );
      await pumpEventQueue();

      expect(breadcrumbsOf('LinkException'), hasLength(1));
    });

    test('omits variables and response data from breadcrumbs without '
        'sendDefaultPii', () async {
      await initSdk();

      final link = linkWith(reportGraphQlErrorsAsBreadcrumbs: true);
      await link.request(request, (_) => Stream.value(errorResponse)).first;
      await pumpEventQueue();

      final breadcrumb = breadcrumbsOf('GraphQLError').single;
      expect(breadcrumb.data, isNot(contains('request')));
      expect(breadcrumb.data, isNot(contains('response')));
    });

    test(
      'includes request and response data in breadcrumbs with sendDefaultPii',
      () async {
        await initSdk(sendDefaultPii: true);

        final link = linkWith(reportGraphQlErrorsAsBreadcrumbs: true);
        await link.request(request, (_) => Stream.value(errorResponse)).first;
        await pumpEventQueue();

        final breadcrumb = breadcrumbsOf('GraphQLError').single;
        expect(
          breadcrumb.data?['request'],
          containsPair('variables', {'id': '42'}),
        );
        expect(
          breadcrumb.data?['response'],
          containsPair('errors', isNotEmpty),
        );
      },
    );
  });
}
