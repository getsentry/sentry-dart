// A hand-written miniature of jnigen's output (lib/src/native/java/binding.dart)
// for reached_jni_members_test.dart: it only keeps the shapes the tool reads,
// and is never run.
// ignore_for_file: library_prefixes, non_constant_identifier_names, unused_field, invalid_use_of_internal_member

import 'dart:ffi' as ffi;
import 'dart:isolate';

import 'package:jni/jni.dart' as jni$_;

T _use<T>(Object? id) => throw UnimplementedError();

extension type Options._(jni$_.JObject _$this) implements jni$_.JObject {
  static final _class = jni$_.JClass.forName(r'io/sentry/Options');

  static const jni$_.JType<Options> type = $Options$Type$();

  static final _id_new$ = _class.constructorId(r'()V');

  factory Options() => _use(_id_new$);

  static final _id_LEVEL = _class.staticFieldId(r'LEVEL', r'Lio/sentry/Level;');

  static Object get LEVEL => _use(_id_LEVEL);

  static final _id_unused = _class.staticMethodId(r'unused', r'()V');

  static void unused() => _use<void>(_id_unused);
}

extension Options$$Methods on Options {
  static final _id_getLogs = Options._class.instanceMethodId(
    r'getLogs',
    r'()Lio/sentry/Options$Logs;',
  );

  Options$Logs get logs => _use(_id_getLogs);

  static final _id_unusedGetter = Options._class.instanceMethodId(
    r'getUnused',
    r'()Z',
  );

  bool get unusedGetter => _use(_id_unusedGetter);

  static final _id_getDsn = Options._class.instanceMethodId(
    r'getDsn',
    r'()Ljava/lang/String;',
  );

  Object get dsn => _use(_id_getDsn);
}

final class $Options$Type$ extends jni$_.JType<Options> {
  const $Options$Type$();

  @override
  String get signature => r'Lio/sentry/Options;';
}

extension type Options$Logs._(jni$_.JObject _$this) implements jni$_.JObject {
  static final _class = jni$_.JClass.forName(r'io/sentry/Options$Logs');
}

extension Options$Logs$$Methods on Options$Logs {
  static final _id_set$enabled = Options$Logs._class.instanceMethodId(
    r'setEnabled',
    r'(Z)V',
  );

  set enabled(bool value) => _use<void>(_id_set$enabled);
}

extension type Callback._(jni$_.JObject _$this) implements jni$_.JObject {
  static final _class = jni$_.JClass.forName(r'io/sentry/Callback');

  static Object? _$invokeMethod(String $d) {
    if ($d == r'execute(Lio/sentry/Options;)V') {
      return null;
    }
    return null;
  }

  static void implementIn(jni$_.JImplementer implementer, Object $impl) {
    _$invokeMethod('');
    implementer.add(
      r'io.sentry.Callback',
      RawReceivePort(),
      ffi.Pointer.fromAddress(0),
      [],
    );
  }

  factory Callback.implement(Object $impl) {
    final $i = jni$_.JImplementer();
    implementIn($i, $impl);
    return $i.implement<Callback>();
  }
}

extension type Unreached._(jni$_.JObject _$this) implements jni$_.JObject {
  static final _class = jni$_.JClass.forName(r'io/sentry/Unreached');

  static final _id_call = _class.staticMethodId(r'call', r'()V');

  static void call() => _use<void>(_id_call);
}
