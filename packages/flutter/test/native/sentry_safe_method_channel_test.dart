import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:sentry_flutter/src/native/sentry_safe_method_channel.dart';

import '../mocks.dart';

void main() {
  group('$SentrySafeMethodChannel', () {
    late Fixture fixture;

    setUp(() {
      fixture = Fixture();
    });

    group('invokeListMethod', () {
      test('returns a typed list', () async {
        fixture.reply([1, 2, 3]);

        final result = await fixture.getSut().invokeListMethod<int>(
          'method',
          'args',
        );

        expect(result, isA<List<int>>());
        expect(result, [1, 2, 3]);
      });

      test('returns null for a null reply', () async {
        fixture.reply(null);

        final result = await fixture.getSut().invokeListMethod<int>(
          'method',
          'args',
        );

        expect(result, isNull);
      });

      test('returns null when the platform throws', () async {
        fixture.replyWithError();

        final result = await fixture
            .getSut(automatedTestMode: false)
            .invokeListMethod<int>('method', 'args');

        expect(result, isNull);
      });
    });

    group('invokeMapMethod', () {
      test('returns a typed map', () async {
        fixture.reply({'a': 1, 'b': 2});

        final result = await fixture.getSut().invokeMapMethod<String, int>(
          'method',
          'args',
        );

        expect(result, isA<Map<String, int>>());
        expect(result, {'a': 1, 'b': 2});
      });

      test('returns null for a null reply', () async {
        fixture.reply(null);

        final result = await fixture.getSut().invokeMapMethod<String, int>(
          'method',
          'args',
        );

        expect(result, isNull);
      });

      test('returns null when the platform throws', () async {
        fixture.replyWithError();

        final result = await fixture
            .getSut(automatedTestMode: false)
            .invokeMapMethod<String, int>('method', 'args');

        expect(result, isNull);
      });
    });
  });
}

class Fixture {
  final native = NativeChannelFixture();

  // Automated test mode rethrows errors, production code logs them.
  SentrySafeMethodChannel getSut({bool automatedTestMode = true}) {
    final options = defaultTestOptions()
      ..automatedTestMode = automatedTestMode
      ..methodChannel = native.channel;
    return SentrySafeMethodChannel(options);
  }

  void reply(Object? value) {
    when(native.handler('method', 'args')).thenAnswer((_) async => value);
  }

  void replyWithError() {
    when(
      native.handler('method', 'args'),
    ).thenAnswer((_) async => throw PlatformException(code: 'error'));
  }
}
