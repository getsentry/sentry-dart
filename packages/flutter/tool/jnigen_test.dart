// Programmatic JNIgen runner for the example app's test-only Android bindings.
//
// The SDK's bindings (tool/jnigen.dart) only bind the classes the SDK itself
// calls, because each one becomes a consumer keep rule shipped to every app
// (see android/proguard-rules.pro). The example app's integration tests reach
// a few more sentry-java classes to inspect native state; they are bound here,
// into the example app, so they never reach the SDK's keep rules.
//
// Both files declare a class bound only in the other one as a member-less stub
// (an extension type over `JObject`). Convert between the two with a plain Dart
// cast (`x as test_native.Breadcrumb`): unlike `JObject.as`, it creates no new
// JNI reference.
//
// Run via `scripts/generate-jni-bindings.sh` (or `dart run tool/jnigen_test.dart`).
import 'dart:io';

import 'package:jnigen/jnigen.dart';

Future<void> main() async {
  final packageRoot = Platform.script.resolve('../');
  await JniGenerator(
    input: Input(
      androidSdk: AndroidSdk(
        addGradleDeps: true,
        androidExample: packageRoot.resolve('example/'),
      ),
      classes: const [
        'io.sentry.ScopesAdapter',
        'io.sentry.Scope',
        'io.sentry.ScopeCallback',
        'io.sentry.Breadcrumb',
        'io.sentry.ReplayBreadcrumbConverter',
        'io.sentry.rrweb.RRWebSpanEvent',
        'io.sentry.SentryTraceHeader',
        'io.sentry.protocol.SentryPackage',
      ],
    ),
    output: Output(
      dart: DartOutput(
        path: packageRoot.resolve(
          'example/integration_test/android_test_binding.dart',
        ),
        structure: OutputStructure.singleFile,
      ),
    ),
  ).generate();
}
