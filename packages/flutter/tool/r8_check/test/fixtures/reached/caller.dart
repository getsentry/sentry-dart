// Hand-written code using the fixture bindings, for
// reached_jni_members_test.dart.
import 'binding.dart' as native;

void configure() {
  final options = native.Options();
  options.logs.enabled = true;
  native.Options.LEVEL;
  native.Callback.implement(Object());
}

Object readDsn(native.Options options) {
  final native.Options(:dsn) = options;
  return dsn;
}
