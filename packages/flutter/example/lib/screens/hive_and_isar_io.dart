// ignore_for_file: invalid_use_of_internal_member, experimental_member_use

import 'package:path_provider/path_provider.dart';
import 'package:sentry_flutter/sentry_flutter.dart';
import 'package:sentry_hive/sentry_hive.dart';
import 'package:sentry_isar/sentry_isar.dart';

import '../isar/user.dart';
import '../widgets.dart';

const hiveAndIsarButtons = <TooltipButton>[
  TooltipButton(
    onPressed: _hiveTest,
    text:
        'Executes CRUD operations on an in-memory with Hive and sends the created transaction to Sentry.',
    buttonTitle: 'hive',
  ),
  TooltipButton(
    onPressed: _isarTest,
    text:
        'Executes CRUD operations on an in-memory with Isar and sends the created transaction to Sentry.',
    buttonTitle: 'isar',
  ),
];

Future<void> _isarTest() async {
  if (Sentry.currentHub.options.traceLifecycle == SentryTraceLifecycle.stream) {
    await Sentry.startSpan('isarTest', (span) async {
      await _runIsarOperations();
    });
  } else {
    final tr = Sentry.startTransaction('isarTest', 'db', bindToScope: true);
    await _runIsarOperations();
    await tr.finish(status: const SpanStatus.ok());
  }
}

Future<void> _runIsarOperations() async {
  final dir = await getApplicationDocumentsDirectory();
  final isar = await SentryIsar.open([UserSchema], directory: dir.path);
  final newUser = User()
    ..name = 'Joe Dirt'
    ..age = 36;
  await isar.writeTxn(() async {
    await isar.users.put(newUser);
  });
  final existingUser = await isar.users.get(newUser.id);
  await isar.writeTxn(() async {
    await isar.users.delete(existingUser!.id);
  });
}

Future<void> _hiveTest() async {
  if (Sentry.currentHub.options.traceLifecycle == SentryTraceLifecycle.stream) {
    await Sentry.startSpan('hiveTest', (span) async {
      await _runHiveOperations();
    });
  } else {
    final tr = Sentry.startTransaction('hiveTest', 'db', bindToScope: true);
    await _runHiveOperations();
    await tr.finish(status: const SpanStatus.ok());
  }
}

Future<void> _runHiveOperations() async {
  final appDir = await getApplicationDocumentsDirectory();
  SentryHive.init(appDir.path);
  final catsBox = await SentryHive.openBox<Map>('cats');
  await catsBox.put('fluffy', {'name': 'Fluffy', 'age': 4});
  await catsBox.put('loki', {'name': 'Loki', 'age': 2});
  await catsBox.clear();
  await catsBox.close();
  SentryHive.close();
}
