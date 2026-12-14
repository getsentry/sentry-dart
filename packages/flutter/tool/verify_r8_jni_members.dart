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

  // R8 only processes classes in the APK: framework classes the bindings also
  // reach (android.graphics.Bitmap, java.net.Proxy$Type) can't be renamed and
  // need no keep rules.
  bool inApp(String className) => className.startsWith('io/sentry/');
  final classes = reached.classes.where(inApp).toList()..sort();
  final members = reached.members.where((m) => inApp(m.className)).toList()
    ..sort();

  if (args.single == '--list') {
    for (final className in classes) {
      stdout.writeln(className);
    }
    for (final member in members) {
      stdout.writeln('${member.className} $member');
    }
    return;
  }

  // dexdump prints string constants raw, which need not be valid UTF-8.
  final dex = DexIndex.parse(
    File(args.single).readAsStringSync(encoding: latin1),
  );
  final missingClasses = classes.where((c) => !dex.hasClass(c)).toList();
  final missingMembers = dex.missing(members);

  if (missingClasses.isEmpty && missingMembers.isEmpty) {
    stdout.writeln(
      'R8 kept all ${classes.length} classes and '
      '${members.length} members that the Dart code reaches through '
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
