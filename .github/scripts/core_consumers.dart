import 'dart:convert';
import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:yaml/yaml.dart';

// Report files that can see a changed library through an import or export.
// Imports use the library's namespace, but only exports pass it on to callers.
Future<void> main(List<String> changedPaths) async {
  final tracked = await Process.run('git', [
    'ls-files',
    '-z',
    '--',
    'packages',
    'e2e_test',
  ]);
  if (tracked.exitCode != 0) throw StateError(tracked.stderr.toString());
  final paths = (tracked.stdout as String).split('\x00');
  final libraries = <String, Uri>{};
  for (final path in paths.where((p) => p.endsWith('/pubspec.yaml'))) {
    final spec = loadYaml(File(path).readAsStringSync()) as YamlMap;
    final name = spec['name'] as String;
    if (libraries.containsKey(name)) {
      throw StateError('Ambiguous package $name');
    }
    libraries[name] = Uri(path: '/$path').resolve('lib/');
  }

  final exports = <Uri, Set<Uri>>{};
  final imports = <Uri, Set<Uri>>{};
  for (final path in paths.where((p) => p.endsWith('.dart'))) {
    final source = Uri(path: '/$path');
    final unit = parseString(
      content: File(path).readAsStringSync(),
      path: path,
    ).unit;
    for (final directive in unit.directives.whereType<UriBasedDirective>()) {
      final targets = [
        directive.uri,
        if (directive is NamespaceDirective)
          ...directive.configurations.map((c) => c.uri),
      ];
      for (final literal in targets) {
        final uri = Uri.parse(literal.stringValue!);
        final Uri target;
        if (uri.scheme == 'package') {
          final root = libraries[uri.pathSegments.first];
          if (root == null) continue; // An external dependency.
          target = root.resolveUri(Uri(pathSegments: uri.pathSegments.skip(1)));
        } else if (uri.scheme == 'dart') {
          continue;
        } else if (!uri.hasScheme && !uri.hasAbsolutePath) {
          target = source.resolveUri(uri);
        } else {
          throw FormatException('Unsupported directive URI in $path', uri);
        }
        final edges = directive is ImportDirective ? imports : exports;
        (edges[target] ??= {}).add(source);
      }
    }
  }

  // A removed or renamed file is still a seed: any surviving reference to its
  // old URI needs analysis even though that file is absent from the checkout.
  final visible = changedPaths.map((p) => Uri(path: '/$p')).toSet();
  final pending = visible.toList();
  while (pending.isNotEmpty) {
    for (final caller in exports[pending.removeLast()] ?? const <Uri>{}) {
      if (visible.add(caller)) pending.add(caller);
    }
  }
  final consumers = {...visible, for (final file in visible) ...?imports[file]};
  stdout.writeln(
    jsonEncode(consumers.map((uri) => uri.pathSegments.join('/')).toList()),
  );
}
