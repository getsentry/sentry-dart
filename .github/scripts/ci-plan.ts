import { existsSync, readdirSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { parse } from 'yaml';

import { fullSelection, type Selection } from './ci-platforms.ts';

type Dependency = string | { path?: string } | null;
interface Pubspec {
  name: string;
  publish_to?: string;
  environment?: { flutter?: string };
  dependencies?: Record<string, Dependency>;
  dev_dependencies?: Record<string, Dependency>;
  dependency_overrides?: Record<string, Dependency>;
}

function readPubspec(directory: string): Pubspec {
  const spec = parse(readFileSync(join(directory, 'pubspec.yaml'), 'utf8'));
  if (!spec || typeof spec.name !== 'string' || !spec.name) {
    throw new Error(`Missing package name in ${directory}/pubspec.yaml`);
  }
  return spec;
}

function localAppDependencies(directory: string): string[] {
  const spec = readPubspec(directory);
  return Object.entries({ ...spec.dependencies, ...spec.dev_dependencies }).map(([name, declared]) => {
    const source = spec.dependency_overrides?.[name] ?? declared;
    return source && typeof source === 'object' && source.path
      ? readPubspec(join(directory, source.path)).name
      : name;
  });
}

export function buildPlan(
  files: string[],
  code: string[],
  affected: Set<string>,
  pathSelection: Selection,
  { push = false, removedManifest = false, coreImplementation = false, allPana = false } = {},
) {
  const packages = new Map<string, Pubspec>();
  for (const dir of readdirSync('packages').sort()) {
    const path = join('packages', dir);
    if (!existsSync(join(path, 'pubspec.yaml'))) continue;
    const spec = readPubspec(path);
    if (spec.publish_to !== 'none') packages.set(dir, spec);
  }

  const fullFallback = push || removedManifest || code.some(path => {
    if (path.startsWith('min_version_test/') || path.startsWith('e2e_test/') || path === 'metrics/flutter.properties') {
      return false;
    }
    const [root, dir] = path.split('/');
    const owner = packages.get(dir);
    // Unknown paths and package moves missing from the current graph need full coverage.
    return root !== 'packages' || !owner || !affected.has(owner.name);
  });

  const all = fullFallback || code.some(path => path.startsWith('packages/dart/'));
  const flutterLinuxOnly = coreImplementation && !push && !removedManifest && affected.has('sentry');
  const selected = new Set<string>();
  for (const [dir, spec] of packages) {
    if (flutterLinuxOnly && dir !== 'dart' && dir !== 'flutter') continue;
    if (all || (code.length > 0 && affected.has(spec.name))) selected.add(dir);
  }
  if (code.includes('metrics/flutter.properties') || (code.length > 0 && affected.has('sentry_flutter_example'))) {
    selected.add('flutter');
  }

  const selection = all ? fullSelection() : pathSelection;
  const { platforms, shared } = selection;
  const android = platforms.has('android');
  const cocoa = platforms.has('cocoa');
  const blocking = ['changes', 'validation', 'analyze'];
  for (const dir of selected) {
    if (dir === 'flutter') {
      if (platforms.size > 0) blocking.push(dir);
    } else if (dir === 'sentry_webview_flutter') {
      if (android) blocking.push('webview');
    } else if (shared) {
      blocking.push(dir);
    }
  }

  function appSelected(dir: string): boolean {
    if (all || code.some(path => path.startsWith(dir + '/'))) return true;
    return code.length > 0 && localAppDependencies(dir).some(name => affected.has(name));
  }
  if ((android || cocoa || platforms.has('web')) && appSelected('min_version_test')) blocking.push('minimum');
  const androidPlugin = code.some(path =>
    path.startsWith('packages/flutter/android/') || path.startsWith('packages/flutter/example/android/'));
  if (android && ((all && !flutterLinuxOnly) || androidPlugin)) blocking.push('kotlin');
  const nativeFetch = code.some(path =>
    path.startsWith('packages/flutter/sentry-native/') || path === 'packages/flutter/scripts/update-native.sh');
  const coreDartOnly = !push && !removedManifest && code.every(path => path.startsWith('packages/dart/'));
  if ((all && !coreDartOnly) || nativeFetch) blocking.push('native_fetch');

  const changedPaths = new Set(files);
  const pana = [];
  for (const [dir, spec] of packages) {
    const path = 'packages/' + dir;
    const docs = changedPaths.has('CHANGELOG.md') || changedPaths.has(path + '/README.md') || changedPaths.has(path + '/CHANGELOG.md');
    // Pana scores the package in this directory, independent of which packages need tests.
    if (docs || allPana || fullFallback || (shared && code.some(file => file.startsWith(path + '/')))) {
      // Supabase's existing pana job uses Flutter even though its package is Dart-only.
      const sdk = dir === 'supabase' || Object.hasOwn(spec.environment ?? {}, 'flutter') ? 'flutter' : 'dart';
      pana.push({ package: path, sdk });
    }
  }
  const plan = {
    flutter_linux_only: flutterLinuxOnly,
    blocking,
    pana,
    integration: selected.has('flutter') && (android || cocoa),
    dart_e2e: appSelected('e2e_test'),
  };
  return { selection, plan, all };
}
