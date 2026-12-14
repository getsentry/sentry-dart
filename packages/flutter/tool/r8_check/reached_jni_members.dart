import 'dart:io';

import 'package:analyzer/dart/analysis/analysis_context_collection.dart';
import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/type.dart';
import 'package:path/path.dart' as p;

import 'jni_member.dart';

/// Thrown when the bindings or the code using them take a shape this tool
/// can't trace. Failing is safer than silently under-reporting what R8 must
/// keep.
class UntraceableJniUsage implements Exception {
  UntraceableJniUsage(this.message);

  final String message;

  @override
  String toString() => 'UntraceableJniUsage: $message';
}

const _idMethods = {
  'instanceMethodId',
  'staticMethodId',
  'instanceFieldId',
  'staticFieldId',
  'constructorId',
};

final _classSignature = RegExp(r'^L(io/sentry/[^;]+);$');

/// Finds the Java classes and members that the Dart files in [sourceDir]
/// reach through the jnigen bindings in [bindingFile].
///
/// Every Dart file under [sourceDir] except [bindingFile] is treated as a
/// root. Each binding declaration those files resolve to is followed through
/// the bindings (a getter to its `_id_*` field, `implement` to the interface
/// dispatcher, ...), and the JNI lookups found on the way are returned.
///
/// Throws [UntraceableJniUsage] when a root file that imports the bindings
/// makes a dynamic call, or when a JNI lookup in the bindings doesn't have the
/// shape jnigen generates.
///
/// [sdkPath] is the Dart SDK to resolve against; the default, derived from
/// the running executable, is wrong under `flutter test`.
Future<ReachedJni> findReachedJniMembers({
  required String sourceDir,
  required String bindingFile,
  String? sdkPath,
}) async {
  sourceDir = p.normalize(p.absolute(sourceDir));
  bindingFile = p.normalize(p.absolute(bindingFile));
  // The analyzer rejects paths with mixed separators, e.g. on Windows.
  sdkPath = sdkPath == null ? null : p.normalize(p.absolute(sdkPath));

  final collection = AnalysisContextCollection(
    includedPaths: [sourceDir],
    sdkPath: sdkPath,
  );
  try {
    return await _findReached(
      collection,
      sourceDir: sourceDir,
      bindingFile: bindingFile,
    );
  } finally {
    await collection.dispose();
  }
}

Future<ReachedJni> _findReached(
  AnalysisContextCollection collection, {
  required String sourceDir,
  required String bindingFile,
}) async {
  // The package's analysis_options.yaml excludes the generated bindings, so
  // there is no context for them: resolve them through the session of the
  // code that imports them.
  final session = collection.contextFor(sourceDir).currentSession;

  final bindingResult = await session.getResolvedUnit(bindingFile);
  if (bindingResult is! ResolvedUnitResult) {
    throw UntraceableJniUsage('could not resolve $bindingFile');
  }
  final bindings = _BindingIndex(bindingResult.unit, bindingFile);

  final roots = <AstNode>{};
  final dynamicCalls = <String>[];
  final rootFiles =
      Directory(sourceDir)
          .listSync(recursive: true)
          .whereType<File>()
          .map((f) => p.normalize(f.path))
          .where((path) => path.endsWith('.dart') && path != bindingFile)
          .toList()
        ..sort();
  for (final path in rootFiles) {
    final result = await session.getResolvedUnit(path);
    if (result is! ResolvedUnitResult) {
      throw UntraceableJniUsage('could not resolve $path');
    }
    final importsBindings = result.libraryElement.firstFragment.libraryImports
        .any(
          (import) =>
              import.importedLibrary?.firstFragment.source.fullName ==
              bindingFile,
        );
    final collector = _ReferenceCollector(
      onElement: (element) {
        final declaration = bindings.declarationOf(element);
        if (declaration != null) roots.add(declaration);
      },
      onDynamicCall: importsBindings
          ? (node) => dynamicCalls.add('$path: `${node.toSource()}`')
          : null,
    );
    result.unit.accept(collector);
  }

  if (dynamicCalls.isNotEmpty) {
    throw UntraceableJniUsage(
      "dynamic calls in code that uses the JNI bindings; static analysis can't "
      'tell whether they reach a binding, so give the receivers a static '
      'type:\n  ${dynamicCalls.join('\n  ')}',
    );
  }

  return bindings.reachFrom(roots);
}

/// The declarations of the generated bindings, and how to walk them.
class _BindingIndex {
  _BindingIndex(this._unit, this._path) {
    for (final declaration in _unit.declarations) {
      final members = switch (declaration) {
        ClassDeclaration() => declaration.body.members,
        ExtensionTypeDeclaration() => declaration.body.members,
        ExtensionDeclaration() => declaration.body.members,
        _ => const <ClassMember>[],
      };
      for (final member in members) {
        switch (member) {
          case FieldDeclaration():
            for (final variable in member.fields.variables) {
              _add(variable.declaredFragment, variable);
            }
          case MethodDeclaration():
            _add(member.declaredFragment, member);
          case ConstructorDeclaration():
            _add(member.declaredFragment, member);
          case _:
            break;
        }
      }
    }
  }

  final CompilationUnit _unit;
  final String _path;
  final _byOffset = <int, AstNode>{};

  void _add(Fragment? fragment, AstNode node) {
    if (fragment == null) {
      throw UntraceableJniUsage('unresolved declaration in $_path: $node');
    }
    _byOffset[fragment.offset] = node;
  }

  /// The binding declaration [element] refers to, or null if it isn't one.
  AstNode? declarationOf(Element element) {
    final resolved = element.baseElement;
    final declaration = _declarationOf(resolved);
    if (declaration != null) return declaration;
    // A field's implicit getter or setter has no declaration of its own.
    return resolved is PropertyAccessorElement
        ? _declarationOf(resolved.variable.baseElement)
        : null;
  }

  AstNode? _declarationOf(Element element) {
    final fragment = element.firstFragment;
    if (fragment.libraryFragment?.source.fullName != _path) return null;
    return _byOffset[fragment.offset];
  }

  ReachedJni reachFrom(Iterable<AstNode> roots) {
    final classes = <String>{};
    final members = <JniMember>{};
    final visited = <AstNode>{};
    final queue = [...roots];

    while (queue.isNotEmpty) {
      final node = queue.removeLast();
      if (!visited.add(node)) continue;

      // Reaching a class constructor makes its instance members reachable
      // through virtual dispatch: package:jni calls `signature` on the
      // `$Foo$Type$` objects that `Foo.type` builds.
      if (node is ConstructorDeclaration) {
        final owner = node.parent?.parent;
        if (owner is ClassDeclaration) {
          for (final member in owner.body.members) {
            if (member is MethodDeclaration && !member.isStatic) {
              queue.add(member);
            }
          }
        }
      }

      node.accept(
        _ReferenceCollector(
          onElement: (element) {
            final declaration = declarationOf(element);
            if (declaration != null) queue.add(declaration);
          },
        ),
      );
      node.accept(_JniLookupCollector(this, classes, members));
    }

    for (final member in members) {
      classes.add(member.className);
    }
    return ReachedJni(classes: classes, members: members);
  }

  /// The Java class named by the `_class` field of the binding declaring
  /// [target] (e.g. `_class` or `SentryOptions._class`).
  String classOf(Expression target) {
    final element = switch (target) {
      SimpleIdentifier() => target.element,
      PrefixedIdentifier() => target.identifier.element,
      PropertyAccess() => target.propertyName.element,
      _ => null,
    };
    final declaration = element == null ? null : declarationOf(element);
    final className = declaration is VariableDeclaration
        ? _forNameArgument(declaration.initializer)
        : null;
    if (className != null) return className;
    throw UntraceableJniUsage(
      'expected a `_class = JClass.forName(...)` field, got `$target` in $_path',
    );
  }

  /// The Java class of the binding declaration enclosing [node].
  String classEnclosing(AstNode node) {
    final owner = node.thisOrAncestorOfType<ExtensionTypeDeclaration>();
    final body = owner?.body.members ?? const <ClassMember>[];
    for (final member in body) {
      if (member is! FieldDeclaration) continue;
      for (final variable in member.fields.variables) {
        if (variable.name.lexeme != '_class') continue;
        final className = _forNameArgument(variable.initializer);
        if (className != null) return className;
      }
    }
    throw UntraceableJniUsage(
      'no `_class` field encloses `${node.toSource()}` in $_path',
    );
  }
}

/// The class name `r'io/sentry/...'` passed to `JClass.forName`, if
/// [expression] is that constructor call.
String? _forNameArgument(Expression? expression) {
  final ArgumentList arguments;
  if (expression is InstanceCreationExpression &&
      expression.constructorName.name?.name == 'forName') {
    arguments = expression.argumentList;
  } else if (expression is MethodInvocation &&
      expression.methodName.name == 'forName') {
    arguments = expression.argumentList;
  } else {
    return null;
  }
  final argument = arguments.arguments.firstOrNull;
  return argument is SimpleStringLiteral ? argument.value : null;
}

/// Reports every element [onElement] that a node refers to, including
/// setters written through assignments, and (optionally) dynamic calls.
class _ReferenceCollector extends RecursiveAstVisitor<void> {
  _ReferenceCollector({required this.onElement, this.onDynamicCall});

  final void Function(Element element) onElement;
  final void Function(AstNode node)? onDynamicCall;

  void _report(Element? element) {
    if (element != null) onElement(element);
  }

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    _report(node.element);
    super.visitSimpleIdentifier(node);
  }

  @override
  void visitAssignmentExpression(AssignmentExpression node) {
    _report(node.writeElement);
    _report(node.readElement);
    super.visitAssignmentExpression(node);
  }

  @override
  void visitPrefixExpression(PrefixExpression node) {
    _report(node.writeElement);
    _report(node.readElement);
    super.visitPrefixExpression(node);
  }

  @override
  void visitPostfixExpression(PostfixExpression node) {
    _report(node.writeElement);
    _report(node.readElement);
    super.visitPostfixExpression(node);
  }

  @override
  void visitConstructorName(ConstructorName node) {
    _report(node.element);
    super.visitConstructorName(node);
  }

  // The getter in `Foo(:bar)` is a bare token, not an identifier node.
  @override
  void visitPatternField(PatternField node) {
    _report(node.element);
    super.visitPatternField(node);
  }

  @override
  void visitMethodInvocation(MethodInvocation node) {
    if (_isDynamic(node.realTarget?.staticType, node.methodName)) {
      onDynamicCall?.call(node);
    }
    super.visitMethodInvocation(node);
  }

  @override
  void visitPropertyAccess(PropertyAccess node) {
    if (_isDynamic(node.realTarget.staticType, node.propertyName)) {
      onDynamicCall?.call(node);
    }
    super.visitPropertyAccess(node);
  }

  @override
  void visitPrefixedIdentifier(PrefixedIdentifier node) {
    if (_isDynamic(node.prefix.staticType, node.identifier)) {
      onDynamicCall?.call(node);
    }
    super.visitPrefixedIdentifier(node);
  }

  // Members of Object resolve statically even on a dynamic receiver.
  static const _objectMembers = {
    'runtimeType',
    'hashCode',
    'toString',
    'noSuchMethod',
  };

  static bool _isDynamic(DartType? type, SimpleIdentifier member) =>
      type is DynamicType && !_objectMembers.contains(member.name);
}

/// Collects the JNI lookups a binding declaration makes.
class _JniLookupCollector extends RecursiveAstVisitor<void> {
  _JniLookupCollector(this._bindings, this._classes, this._members);

  final _BindingIndex _bindings;
  final Set<String> _classes;
  final Set<JniMember> _members;

  @override
  void visitMethodInvocation(MethodInvocation node) {
    final method = node.methodName.name;
    final target = node.realTarget;
    if (_idMethods.contains(method) && target != null) {
      final className = _bindings.classOf(target);
      final arguments = node.argumentList.arguments;
      final strings = arguments.whereType<SimpleStringLiteral>().toList();
      if (strings.length != arguments.length) {
        throw UntraceableJniUsage(
          'expected string literal arguments in `${node.toSource()}`',
        );
      }
      _members.add(
        method == 'constructorId'
            ? JniMember(
                className: className,
                name: '<init>',
                descriptor: strings.single.value,
                isField: false,
                isStatic: false,
              )
            : JniMember(
                className: className,
                name: strings[0].value,
                descriptor: strings[1].value,
                isField: method.endsWith('FieldId'),
                isStatic: method.startsWith('static'),
              ),
      );
    } else if (method == 'add') {
      // `implementer.add(r'io.sentry....', ...)` for implemented interfaces.
      final first = node.argumentList.arguments.firstOrNull;
      if (first is SimpleStringLiteral && first.value.startsWith('io.')) {
        _classes.add(first.value.replaceAll('.', '/'));
      }
    } else {
      _addForName(node);
    }
    super.visitMethodInvocation(node);
  }

  @override
  void visitInstanceCreationExpression(InstanceCreationExpression node) {
    _addForName(node);
    super.visitInstanceCreationExpression(node);
  }

  void _addForName(Expression node) {
    final className = _forNameArgument(node);
    if (className != null) _classes.add(className);
  }

  @override
  void visitBinaryExpression(BinaryExpression node) {
    // An interface dispatcher: `if ($d == r'configure(Lio/...;)V')`. The Java
    // caller invokes this method by name on the Dart-backed proxy.
    final left = node.leftOperand;
    final right = node.rightOperand;
    if (left is SimpleIdentifier &&
        left.name == r'$d' &&
        right is SimpleStringLiteral) {
      final descriptor = right.value;
      final paren = descriptor.indexOf('(');
      _members.add(
        JniMember(
          className: _bindings.classEnclosing(node),
          name: descriptor.substring(0, paren),
          descriptor: descriptor.substring(paren),
          isField: false,
          isStatic: false,
        ),
      );
    }
    super.visitBinaryExpression(node);
  }

  @override
  void visitSimpleStringLiteral(SimpleStringLiteral node) {
    // `JType.signature`, and the type of a field ID.
    final match = _classSignature.firstMatch(node.value);
    if (match != null) _classes.add(match.group(1)!);
    super.visitSimpleStringLiteral(node);
  }
}
