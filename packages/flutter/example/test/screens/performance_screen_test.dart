import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sentry_flutter_example/screens/performance_screen.dart';

void main() {
  group('$PerformanceScreen', () {
    testWidgets('shows Hive and Isar only on native platforms', (tester) async {
      await tester.pumpWidget(const MaterialApp(home: PerformanceScreen()));

      expect(find.text('hive'), kIsWeb ? findsNothing : findsOneWidget);
      expect(find.text('isar'), kIsWeb ? findsNothing : findsOneWidget);
      expect(find.text('sqflite'), findsOneWidget);
    });
  });
}
