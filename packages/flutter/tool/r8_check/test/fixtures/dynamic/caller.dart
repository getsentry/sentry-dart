// Code using the fixture bindings through a dynamic receiver, for
// reached_jni_members_test.dart.
// ignore_for_file: avoid_dynamic_calls

import '../reached/binding.dart' as native;

void configure() {
  final dynamic options = native.Options();
  options.logs.enabled = true;
}
