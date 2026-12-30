import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

import 'utils.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('uses the event installation ID before login and after logout', (
    tester,
  ) async {
    addTearDown(Sentry.close);
    String? installationId;
    final signals = <String, Completer<Object?>>{};
    await restoreFlutterOnErrorAfter(() async {
      await SentryFlutter.init((options) {
        options.dsn = 'https://abc@127.0.0.1:1/1';
        options.tracesSampleRate = 1;
        options.beforeSend = (event, hint) {
          installationId = event.user?.id;
          return null;
        };
        options.beforeSendLog = (log, hint) {
          signals[log.body]?.complete(log.attributes['user.id']?.value);
          return null;
        };
        options.beforeSendMetric = (metric, hint) {
          signals[metric.name]?.complete(metric.attributes['user.id']?.value);
          return null;
        };
        options.beforeSendSpan = (span, hint) {
          signals[span.name]?.complete(span.attributes['user.id']?.value);
        };
      });
    });

    await Sentry.captureException(StateError('installation ID'));
    expect(installationId, isNotEmpty);

    Future<void> checkSignals(String expectedId) async {
      for (final name in [
        'test.log',
        'test.metric',
        'test.root',
        'test.child',
      ]) {
        signals[name] = Completer<Object?>();
      }
      Sentry.logger.info('test.log');
      Sentry.metrics.count('test.metric', 1);
      Sentry.startSpanSync('test.root', (_) {
        Sentry.startSpanSync('test.child', (_) {});
      });
      for (final signal in signals.entries) {
        final id = await signal.value.future.timeout(
          const Duration(seconds: 10),
        );
        expect(id, expectedId, reason: signal.key);
      }
    }

    // Change the scope while the previous signals are still being enriched.
    final beforeLogin = checkSignals(installationId!);
    await Sentry.configureScope(
      (scope) => scope.setUser(SentryUser(id: 'account')),
    );
    await beforeLogin;
    final beforeLogout = checkSignals('account');
    await Sentry.configureScope((scope) => scope.setUser(null));
    await beforeLogout;
    await checkSignals(installationId!);
  }, skip: !Platform.isAndroid && !Platform.isIOS && !Platform.isMacOS);
}
