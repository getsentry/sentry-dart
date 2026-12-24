import 'dart:async';

import 'package:gql_error_link/gql_error_link.dart';
import 'package:gql_exec/gql_exec.dart';
import 'package:gql_link/gql_link.dart';
import 'package:sentry/sentry.dart';
import 'package:sentry_link/src/extension.dart';
import 'package:sentry_link/src/sentry_tracing_link.dart'
    show graphQlResponseSpanLinks;

/// Provides a [Link] which captures exceptions and GraphQL errors
class SentryLink {
  /// Provides a [Link] which captures exceptions and GraphQL errors.
  static ErrorLink link({
    Hub? hub,
    bool reportExceptions = true,
    bool reportExceptionsAsBreadcrumbs = false,
    bool reportGraphQlErrors = true,
    bool reportGraphQlErrorsAsBreadcrumbs = false,
  }) {
    hub = hub ?? HubAdapter();

    final handler = SentryLinkHandler(
      hub: hub,
      reportExceptions: reportExceptions,
      reportExceptionsAsBreadcrumbs: reportExceptionsAsBreadcrumbs,
      reportGraphQLErrors: reportGraphQlErrors,
      reportGraphQlErrorsAsBreadcrumbs: reportGraphQlErrorsAsBreadcrumbs,
    );

    return ErrorLink(
      onException: handler.onException,
      onGraphQLError: handler.onGraphQlError,
    );
  }
}

// See https://github.com/gql-dart/gql/blob/master/links/gql_error_link/lib/gql_error_link.dart
class SentryLinkHandler {
  const SentryLinkHandler({
    required this.hub,
    required this.reportExceptions,
    required this.reportExceptionsAsBreadcrumbs,
    required this.reportGraphQLErrors,
    required this.reportGraphQlErrorsAsBreadcrumbs,
  });

  final Hub hub;

  final bool reportExceptions;
  final bool reportExceptionsAsBreadcrumbs;

  final bool reportGraphQLErrors;
  final bool reportGraphQlErrorsAsBreadcrumbs;

  /// Links the captured event to the span the tracing link created for the
  /// execution that returned [response], if any.
  ScopeCallback? _withSpanOf(Response response) {
    final span = graphQlResponseSpanLinks.spanFor(response);
    // ignore: invalid_use_of_internal_member
    return span == null ? null : (scope) => scope.setActiveSpan(span);
  }

  /// A synchronous `withScope` callback makes the hub clone the scope when the
  /// capture starts, so scope changes the app makes after receiving the result
  /// don't end up on the event.
  static void _snapshotScope(Scope scope) {}

  Stream<Response>? onGraphQlError(
    Request request,
    NextLink forward,
    Response response,
  ) async* {
    final errors = response.errors;
    if (errors == null) {
      yield response;
      return;
    }
    // The query, variables and response data can contain PII.
    // ignore: invalid_use_of_internal_member
    final sendDefaultPii = hub.options.sendDefaultPii;
    if (reportGraphQlErrorsAsBreadcrumbs) {
      final operationName = request.operation.operationName ?? 'unnamed';
      final operationType = request.operation.getOperationType()?.sentryType;
      hub.addBreadcrumb(
        Breadcrumb(
          message: 'GraphQL: "$operationName" $operationType',
          level: SentryLevel.error,
          category: 'GraphQLError',
          type: 'error',
          data: sendDefaultPii
              ? {'request': request.toJson(), 'response': response.toJson()}
              : null,
        ),
      );
    } else if (reportGraphQLErrors) {
      final event = _eventFromRequestAndResponse(
        request: request,
        response: response,
        includePayload: sendDefaultPii,
      );

      // Don't hold back the response while the event is captured; a
      // downstream timeout would otherwise fire first.
      unawaited(
        hub.captureEvent(
          event,
          withScope: _withSpanOf(response) ?? _snapshotScope,
        ),
      );
    }

    yield response;
  }

  Stream<Response>? onException(
    Request request,
    NextLink forward,
    LinkException exception,
  ) async* {
    if (reportExceptionsAsBreadcrumbs) {
      hub.addBreadcrumb(
        Breadcrumb(
          message: exception.toString(),
          level: SentryLevel.error,
          category: 'LinkException',
          type: 'error',
          data: request.toJson(),
        ),
      );
    } else if (reportExceptions) {
      Response? response;
      int? statusCode;
      if (exception is ServerException) {
        response = exception.parsedResponse;
        statusCode = exception.statusCode;
      }

      final event = _eventFromRequestAndResponse(
        request: request,
        response: response,
        statusCode: statusCode,
        exception: exception,
        includePayload: true,
      );

      unawaited(hub.captureEvent(event, withScope: _snapshotScope));
    }
    yield* Stream.error(exception);
  }
}

SentryEvent _eventFromRequestAndResponse({
  required Request request,
  required Response? response,
  required bool includePayload,
  int? statusCode,
  Object? exception,
}) {
  final sentryRequest = includePayload ? request.toSentryRequest() : null;
  final operationName = request.operation.operationName ?? 'unnamed operation';
  final type = request.operation.getOperationType();

  final sentryResponse = includePayload
      ? response?.toSentryResponse(statusCode)
      : null;
  ThrowableMechanism? throwableMechanism;
  if (exception != null) {
    final mechanism = Mechanism(type: 'SentryLink', handled: true);
    throwableMechanism = ThrowableMechanism(mechanism, exception);
  }

  return SentryEvent(
    message: SentryMessage('Error during $operationName'),
    level: SentryLevel.error,
    request: sentryRequest,
    contexts: Contexts(response: sentryResponse),
    fingerprint: [
      operationName,
      type?.name,
      statusCode?.toString(),
    ].whereType<String>().toList(),
    throwable: throwableMechanism,
  );
}
