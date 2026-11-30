import 'package:collection/collection.dart';
import 'package:sentry/sentry.dart';
import 'package:test/test.dart';

import '../mocks.dart';

void main() {
  final sentryMessage = SentryMessage(
    'message 1',
    template: 'message %d',
    params: ['1'],
    unknown: testUnknown,
  );

  final sentryMessageJson = <String, dynamic>{
    'formatted': 'message 1',
    'message': 'message %d',
    'params': ['1'],
  };
  sentryMessageJson.addAll(testUnknown);

  group('json', () {
    test('toJson', () {
      final json = sentryMessage.toJson();

      expect(DeepCollectionEquality().equals(sentryMessageJson, json), true);
    });
    test('fromJson', () {
      final sentryMessage = SentryMessage.fromJson(sentryMessageJson);
      final json = sentryMessage.toJson();

      expect(DeepCollectionEquality().equals(sentryMessageJson, json), true);
    });
    test('fromJson without formatted falls back to message', () {
      final sentryMessage = SentryMessage.fromJson({'message': 'message %d'});

      expect(sentryMessage.formatted, 'message %d');
      expect(sentryMessage.template, 'message %d');
    });
    test('fromJson without formatted and message uses empty string', () {
      final sentryMessage = SentryMessage.fromJson({});

      expect(sentryMessage.formatted, '');
      expect(sentryMessage.template, isNull);
    });
    test('fromJson with non-string formatted falls back to message', () {
      final sentryMessage = SentryMessage.fromJson({
        'formatted': 1,
        'message': 'message %d',
      });

      expect(sentryMessage.formatted, 'message %d');
      expect(sentryMessage.unknown, isNull);
    });
    test('fromJson with non-string message ignores message', () {
      final sentryMessage = SentryMessage.fromJson({
        'formatted': 'message 1',
        'message': 1,
      });

      expect(sentryMessage.formatted, 'message 1');
      expect(sentryMessage.template, isNull);
    });
    test('fromJson with non-list params ignores params', () {
      final sentryMessage = SentryMessage.fromJson({
        'formatted': 'message 1',
        'params': '1',
      });

      expect(sentryMessage.formatted, 'message 1');
      expect(sentryMessage.params, isNull);
    });
  });
}
