// Checks that R8 kept every Java class and member that the hand-written Dart
// code reaches through the jnigen bindings, under its original name and
// descriptor. Run by scripts/verify-proguard-mapping.sh after a minified
// release build.
//
// Usage (from packages/flutter):
//   dart run tool/verify_r8_jni_members.dart <dexdump-output-file>
//   dart run tool/verify_r8_jni_members.dart --list
import 'dart:convert';
import 'dart:io';

import 'r8_check/dex_index.dart';
import 'r8_check/jni_member.dart';
import 'r8_check/reached_jni_members.dart';

const _sourceDir = 'lib';
const _bindingFile = 'lib/src/native/java/binding.dart';

Future<void> main(List<String> args) async {
  if (args.length != 1) {
    stderr.writeln(
      'usage: dart run tool/verify_r8_jni_members.dart <dexdump-output>|--list',
    );
    exit(64);
  }

  final reached = await findReachedJniMembers(
    sourceDir: _sourceDir,
    bindingFile: _bindingFile,
  );

  if (args.single == '--list') {
    for (final className in reached.classes.toList()..sort()) {
      stdout.writeln(className);
    }
    for (final member in reached.members.toList()..sort()) {
      stdout.writeln('${member.className} $member');
    }
    return;
  }

  // R8 only processes classes in the APK: framework classes the bindings also
  // reach (android.graphics.Bitmap, java.net.Proxy$Type) can't be renamed.
  bool inApp(String className) => className.startsWith('io/sentry/');

  // dexdump prints string constants raw, which need not be valid UTF-8.
  final dex = DexIndex.parse(
    File(args.single).readAsStringSync(encoding: latin1),
  );
  final missingClasses =
      reached.classes.where((c) => inApp(c) && !dex.hasClass(c)).toList()
        ..sort();
  final missingMembers = dex.missing(
    reached.members.where((m) => inApp(m.className)),
  );

  if (missingClasses.isEmpty && missingMembers.isEmpty) {
    stdout.writeln(
      'R8 kept all ${reached.classes.length} classes and '
      '${reached.members.length} members that the Dart code reaches through '
      '$_bindingFile.',
    );
    return;
  }

  if (missingClasses.isNotEmpty) {
    stderr.writeln(
      'error: R8 renamed or stripped these classes the Dart code reaches:',
    );
    for (final className in missingClasses) {
      stderr.writeln('  - $className');
    }
  }
  if (missingMembers.isNotEmpty) {
    stderr.writeln(
      'error: R8 renamed or stripped these members the Dart code '
      'reaches through JNI:',
    );
    final byClass = <String, List<JniMember>>{};
    for (final member in missingMembers) {
      byClass.putIfAbsent(member.className, () => []).add(member);
    }
    for (final MapEntry(key: className, value: members) in byClass.entries) {
      stderr.writeln('  $className');
      for (final member in members) {
        stderr.writeln('    - $member');
      }
    }
  }
  stderr.writeln(
    '\nKeep them in android/proguard-rules.pro: JNI looks them up by name and '
    'descriptor at runtime.',
  );
  exit(1);
}
