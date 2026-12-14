import 'jni_member.dart';

/// The classes and members of an APK's dex files, as `dexdump` prints them.
///
/// Answers which [JniMember]s JNI would fail to find, resolving members
/// through superclasses and interfaces the way `GetMethodID` and
/// `GetFieldID` do.
class DexIndex {
  DexIndex._(this._classes);

  /// Parses the concatenated `dexdump` output of every `classes*.dex`.
  factory DexIndex.parse(String dexdumpOutput) {
    final classes = <String, _DexClass>{};
    _DexClass? current;
    var section = '';
    String? pendingName;
    String? pendingType;

    for (final line in dexdumpOutput.split('\n')) {
      final trimmed = line.trim();
      final descriptor = _value(trimmed, 'Class descriptor');
      if (descriptor != null) {
        current = _DexClass(_internalName(descriptor));
        classes[current.name] = current;
        section = '';
        continue;
      }
      if (current == null) continue;

      final superclass = _value(trimmed, 'Superclass');
      if (superclass != null) {
        current.supertypes.add(_internalName(superclass));
        continue;
      }
      // Section headers are padded: `Static fields     -`.
      final header = trimmed.replaceAll(RegExp(r'\s+'), ' ');
      if (_sections.contains(header)) {
        section = header;
        continue;
      }
      if (section == 'Interfaces -') {
        final interface = RegExp(r"^#\d+\s*: '(.*)'$").firstMatch(trimmed);
        if (interface != null) {
          current.supertypes.add(_internalName(interface.group(1)!));
        }
        continue;
      }
      final name = _value(trimmed, 'name');
      if (name != null) {
        pendingName = name;
        pendingType = null;
        continue;
      }
      final type = _value(trimmed, 'type');
      if (type != null) {
        pendingType = type;
        continue;
      }
      final accessFlags = _accessFlags(trimmed);
      if (accessFlags != null && pendingName != null && pendingType != null) {
        final isField = section.endsWith('fields -');
        (isField ? current.fields : current.methods).add(
          _memberKey(
            pendingName,
            pendingType,
            isStatic: accessFlags & _accStatic != 0,
          ),
        );
        pendingName = null;
        pendingType = null;
      }
    }
    return DexIndex._(classes);
  }

  static const _sections = {
    'Interfaces -',
    'Static fields -',
    'Instance fields -',
    'Direct methods -',
    'Virtual methods -',
  };

  /// The `ACC_STATIC` access flag of the dex format.
  static const _accStatic = 0x8;

  static const _objectMethods = {
    'toString ()Ljava/lang/String;',
    'hashCode ()I',
    'equals (Ljava/lang/Object;)Z',
    'getClass ()Ljava/lang/Class;',
  };

  final Map<String, _DexClass> _classes;

  bool hasClass(String className) => _classes.containsKey(className);

  /// The members of [members] that JNI would not find in these dex files.
  List<JniMember> missing(Iterable<JniMember> members) =>
      members.where((member) => !_resolves(member)).toList()..sort();

  bool _resolves(JniMember member) {
    // JNI looks up static and instance members separately, so one that R8 made
    // static doesn't resolve as an instance member.
    final key = _memberKey(
      member.name,
      member.descriptor,
      isStatic: member.isStatic,
    );
    // Constructors are not inherited.
    if (member.name == '<init>') {
      return _classes[member.className]?.methods.contains(key) ?? false;
    }
    final seen = <String>{};
    final pending = [member.className];
    while (pending.isNotEmpty) {
      final name = pending.removeLast();
      if (!seen.add(name)) continue;
      final dexClass = _classes[name];
      if (dexClass == null) {
        // A framework supertype (java.*, android.*): not in the APK, so its
        // members are unknown here. Every class reaches java.lang.Object, so
        // accepting any member there would hide stripped app members; only
        // Object's own methods resolve.
        if (!member.isField && _objectMethods.contains(key)) return true;
        continue;
      }
      final members = member.isField ? dexClass.fields : dexClass.methods;
      if (members.contains(key)) return true;
      pending.addAll(dexClass.supertypes);
    }
    return false;
  }

  static String? _value(String line, String label) {
    final match = RegExp(
      '^${RegExp.escape(label)}\\s*: \'(.*)\'',
    ).firstMatch(line);
    return match?.group(1);
  }

  static int? _accessFlags(String line) {
    final match = RegExp(r'^access\s*: 0x([0-9a-fA-F]+)').firstMatch(line);
    return match == null ? null : int.parse(match.group(1)!, radix: 16);
  }

  static String _memberKey(
    String name,
    String descriptor, {
    required bool isStatic,
  }) => '${isStatic ? 'static ' : ''}$name $descriptor';

  static String _internalName(String descriptor) =>
      descriptor.startsWith('L') && descriptor.endsWith(';')
      ? descriptor.substring(1, descriptor.length - 1)
      : descriptor;
}

class _DexClass {
  _DexClass(this.name);

  final String name;
  final List<String> supertypes = [];
  final Set<String> fields = {};
  final Set<String> methods = {};
}
