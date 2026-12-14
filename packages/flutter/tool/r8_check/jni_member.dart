/// A Java class member that the `package:jni` bindings look up by name and
/// descriptor at runtime, so R8 must neither strip nor rename it.
///
/// [className] uses the JNI internal form, e.g. `io/sentry/SentryOptions$Logs`.
class JniMember implements Comparable<JniMember> {
  const JniMember({
    required this.className,
    required this.name,
    required this.descriptor,
    required this.isField,
    required this.isStatic,
  });

  final String className;
  final String name;
  final String descriptor;
  final bool isField;
  final bool isStatic;

  String get _key =>
      '$className ${isStatic ? 'static ' : ''}${isField ? 'field' : 'method'} '
      '$name $descriptor';

  @override
  bool operator ==(Object other) => other is JniMember && other._key == _key;

  @override
  int get hashCode => _key.hashCode;

  @override
  int compareTo(JniMember other) => _key.compareTo(other._key);

  @override
  String toString() =>
      '${isStatic ? 'static ' : ''}${isField ? '$name: $descriptor' : '$name$descriptor'}';
}

/// What the hand-written Dart code reaches through the JNI bindings.
class ReachedJni {
  const ReachedJni({required this.classes, required this.members});

  /// Java classes (JNI internal form) looked up by name.
  final Set<String> classes;

  /// Members looked up by name and descriptor, or implemented by Dart.
  final Set<JniMember> members;
}
