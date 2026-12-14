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
  { push = false, removedManifest = false, allPana = false,
    flutterPaths = pathSelection, otherAffected = new Set<string>() } = {},
) {
  const packages = new Map<string, Pubspec>();
  for (const dir of readdirSync('packages').sort()) {
    const path = join('packages', dir);
    if (!existsSync(join(path, 'pubspec.yaml'))) continue;
    const spec = readPubspec(path);
    if (spec.publish_to !== 'none') packages.set(dir, spec);
  }

  const fullFallback = push || removedManifest || code.some(path => {
    if (path.startsWith('min_version_test/') || path.startsWith('e2e_test/')) {
      return false;
    }
    const [root, dir] = path.split('/');
    const owner = packages.get(dir);
    // Unknown paths and package moves missing from the current graph need full coverage.
    return root !== 'packages' || !owner || !affected.has(owner.name);
  });

  const all = fullFallback || code.some(path => path.startsWith('packages/dart/'));
  // Unit tests have already been routed to their owner. Every internal Dart
  // change exercises both VM and browser targets, including conditional imports.
  const coreImplementation = all && !fullFallback && code.every(path =>
    /^packages\/dart\/lib\/src\/.+\.dart$/.test(path));
  const selected = new Set<string>();
  for (const [dir, spec] of packages) {
    if (coreImplementation && dir !== 'dart' && dir !== 'flutter') continue;
    if (all || (code.length > 0 && affected.has(spec.name))) selected.add(dir);
  }

  const selection = all ? fullSelection() : pathSelection;
  const { shared } = selection;
  const flutter = all ? selection : flutterPaths;
  const android = flutter.platforms.has('android');
  const webview = otherAffected.has('sentry_webview_flutter');
  const blocking = ['changes', 'validation', 'analyze'];
  for (const dir of selected) {
    if (dir === 'flutter') {
      if (flutter.platforms.size > 0) blocking.push(dir);
    } else if (dir === 'sentry_webview_flutter') {
      if (android || webview) blocking.push('webview');
    } else if (shared) {
      blocking.push(dir);
    }
  }

  function appSelected(dir: string): boolean {
    if (all || code.some(path => path.startsWith(dir + '/'))) return true;
    return code.length > 0 && localAppDependencies(dir).some(name => affected.has(name));
  }
  // Keep the minimum app platform-specific unless another input (e.g. Dio)
  // also changes a dependency of that app.
  const minimumDeps = all ? [] : localAppDependencies('min_version_test');
  const sharedMinimum = all || code.some(path => path.startsWith('min_version_test/'))
    || minimumDeps.some(name => otherAffected.has(name));
  const minimum = [...(sharedMinimum ? selection : flutter).platforms].filter(platform => platform !== 'desktop');
  if (minimum.length && (sharedMinimum || minimumDeps.some(name => affected.has(name)))) blocking.push('minimum');
  const androidPlugin = files.some(path => /^packages\/flutter\/(example\/)?android\//.test(path) && !path.endsWith('.md'));
  if ((all && !coreImplementation) || androidPlugin) blocking.push('kotlin');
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
    const packageChanged = (dir === 'flutter' ? flutter.shared : shared) && code.some(file => file.startsWith(path + '/'));
    if (docs || allPana || fullFallback || packageChanged) {
      // Supabase's existing pana job uses Flutter even though its package is Dart-only.
      const sdk = dir === 'supabase' || Object.hasOwn(spec.environment ?? {}, 'flutter') ? 'flutter' : 'dart';
      pana.push({ package: path, sdk });
    }
  }
  const integration = [...(webview ? selection : flutter).platforms].filter(p => p === 'android' || p === 'cocoa');
  const plan = {
    blocking,
    pana,
    // WebView's device tests live in the Flutter example.
    integration: (selected.has('flutter') || selected.has('sentry_webview_flutter')) && integration.length > 0,
    dart_e2e: appSelected('e2e_test'),
  };
  return { selection, flutter, minimum, integration, plan, all, coreImplementation };
}
