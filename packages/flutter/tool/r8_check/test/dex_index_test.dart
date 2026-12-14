@TestOn('vm')
library;

import 'package:flutter_test/flutter_test.dart';

import '../dex_index.dart';
import '../jni_member.dart';

void main() {
  group('$DexIndex', () {
    late Fixture fixture;

    setUp(() {
      fixture = Fixture();
    });

    test('finds a declared method', () {
      expect(
        fixture.getSut().missing([
          Fixture.method(
            'io/sentry/Options',
            'setDsn',
            '(Ljava/lang/String;)V',
          ),
        ]),
        isEmpty,
      );
    });

    test('finds a method inherited from the superclass', () {
      expect(
        fixture.getSut().missing([
          Fixture.method(
            'io/sentry/AndroidOptions',
            'setDsn',
            '(Ljava/lang/String;)V',
          ),
        ]),
        isEmpty,
      );
    });

    test('finds a method declared on an interface', () {
      expect(
        fixture.getSut().missing([
          Fixture.method(
            'io/sentry/AndroidOptions',
            'configure',
            '(Lio/sentry/Options;)V',
          ),
        ]),
        isEmpty,
      );
    });

    test('finds a static field', () {
      expect(
        fixture.getSut().missing([
          Fixture.field('io/sentry/Quality', 'LOW', 'Lio/sentry/Quality;'),
        ]),
        isEmpty,
      );
    });

    test('finds a java.lang.Object method through a framework superclass', () {
      expect(
        fixture.getSut().missing([
          Fixture.method(
            'io/sentry/Options',
            'toString',
            '()Ljava/lang/String;',
          ),
        ]),
        isEmpty,
      );
    });

    test('reports a renamed method', () {
      final member = Fixture.method(
        'io/sentry/Options',
        'setRelease',
        '(Ljava/lang/String;)V',
      );
      expect(fixture.getSut().missing([member]), [member]);
    });

    test('reports a method whose descriptor names a renamed class', () {
      final member = Fixture.method(
        'io/sentry/Options',
        'setProxy',
        r'(Lio/sentry/Options$Proxy;)V',
      );
      expect(fixture.getSut().missing([member]), [member]);
    });

    test('reports a field looked up as a method', () {
      final member = Fixture.method('io/sentry/Quality', 'LOW', '()V');
      expect(fixture.getSut().missing([member]), [member]);
    });

    test('finds a static method', () {
      expect(
        fixture.getSut().missing([
          Fixture.method('io/sentry/Options', 'isDebug', '()Z', isStatic: true),
        ]),
        isEmpty,
      );
    });

    test('reports an instance method that R8 made static', () {
      final member = Fixture.method('io/sentry/Options', 'isDebug', '()Z');
      expect(fixture.getSut().missing([member]), [member]);
    });

    test('reports a constructor only the superclass declares', () {
      final member = Fixture.method(
        'io/sentry/AndroidOptions',
        '<init>',
        '()V',
      );
      expect(fixture.getSut().missing([member]), [member]);
    });

    test('reports a member of a class missing from the dex', () {
      final member = Fixture.method('io/sentry/Gone', 'call', '()V');
      expect(fixture.getSut().missing([member]), [member]);
    });

    test('hasClass reports a renamed class as missing', () {
      expect(fixture.getSut().hasClass('io/sentry/Options'), isTrue);
      expect(fixture.getSut().hasClass(r'io/sentry/Options$Proxy'), isFalse);
    });
  });
}

class Fixture {
  DexIndex getSut() => DexIndex.parse(dexdump);

  static JniMember method(
    String className,
    String name,
    String descriptor, {
    bool isStatic = false,
  }) => JniMember(
    className: className,
    name: name,
    descriptor: descriptor,
    isField: false,
    isStatic: isStatic,
  );

  static JniMember field(String className, String name, String descriptor) =>
      JniMember(
        className: className,
        name: name,
        descriptor: descriptor,
        isField: true,
        isStatic: true,
      );

  // Trimmed `dexdump` output of an R8-minified APK, keeping its padding.
  // R8 renamed `Options.setRelease` to `a` and `Options$Proxy` to `a.b`.
  static const dexdump = r"""
Processing 'classes.dex'...
Opened 'classes.dex', DEX version '035'
Class #0            -
  Class descriptor  : 'Lio/sentry/Options;'
  Access flags      : 0x0001 (PUBLIC)
  Superclass        : 'Ljava/lang/Object;'
  Interfaces        -
  Static fields     -
  Instance fields   -
    #0              : (in Lio/sentry/Options;)
      name          : 'dsn'
      type          : 'Ljava/lang/String;'
      access        : 0x0002 (PRIVATE)
  Direct methods    -
    #0              : (in Lio/sentry/Options;)
      name          : '<init>'
      type          : '()V'
      access        : 0x10001 (PUBLIC CONSTRUCTOR)
      code          -
      registers     : 1
      positions     :
        0x0000 line=1
      locals        :
        0x0000 - 0x0004 reg=0 this Lio/sentry/Options;
    #1              : (in Lio/sentry/Options;)
      name          : 'isDebug'
      type          : '()Z'
      access        : 0x0009 (PUBLIC STATIC)
  Virtual methods   -
    #0              : (in Lio/sentry/Options;)
      name          : 'setDsn'
      type          : '(Ljava/lang/String;)V'
      access        : 0x0001 (PUBLIC)
    #1              : (in Lio/sentry/Options;)
      name          : 'a'
      type          : '(Ljava/lang/String;)V'
      access        : 0x0001 (PUBLIC)
    #2              : (in Lio/sentry/Options;)
      name          : 'setProxy'
      type          : '(La/b;)V'
      access        : 0x0001 (PUBLIC)
  source_file_idx   : 1 (Options.java)

Class #1            -
  Class descriptor  : 'Lio/sentry/Configurable;'
  Access flags      : 0x0601 (PUBLIC INTERFACE ABSTRACT)
  Superclass        : 'Ljava/lang/Object;'
  Interfaces        -
  Static fields     -
  Instance fields   -
  Direct methods    -
  Virtual methods   -
    #0              : (in Lio/sentry/Configurable;)
      name          : 'configure'
      type          : '(Lio/sentry/Options;)V'
      access        : 0x0401 (PUBLIC ABSTRACT)

Class #2            -
  Class descriptor  : 'Lio/sentry/AndroidOptions;'
  Access flags      : 0x0011 (PUBLIC FINAL)
  Superclass        : 'Lio/sentry/Options;'
  Interfaces        -
    #0              : 'Lio/sentry/Configurable;'
  Static fields     -
  Instance fields   -
  Direct methods    -
    #0              : (in Lio/sentry/AndroidOptions;)
      name          : '<init>'
      type          : '(Ljava/lang/String;)V'
      access        : 0x10001 (PUBLIC CONSTRUCTOR)
  Virtual methods   -

Class #3            -
  Class descriptor  : 'Lio/sentry/Quality;'
  Access flags      : 0x4011 (PUBLIC FINAL ENUM)
  Superclass        : 'Ljava/lang/Enum;'
  Interfaces        -
  Static fields     -
    #0              : (in Lio/sentry/Quality;)
      name          : 'LOW'
      type          : 'Lio/sentry/Quality;'
      access        : 0x4019 (PUBLIC STATIC FINAL ENUM)
      value         : "a 'quoted' value"
  Instance fields   -
  Direct methods    -
  Virtual methods   -

Class #4            -
  Class descriptor  : 'La/b;'
  Access flags      : 0x0011 (PUBLIC FINAL)
  Superclass        : 'Ljava/lang/Object;'
  Interfaces        -
  Static fields     -
  Instance fields   -
  Direct methods    -
  Virtual methods   -
""";
}
