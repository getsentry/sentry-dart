import { isSizeInput } from './ci-routes.ts';

export interface MelosPackage {
  name: string;
  location: string;
  dependents: string[];
}

function reachable(names: Set<string>, edges: Map<string, string[]>) {
  // Set iteration also visits newly added packages, including through cycles.
  for (const name of names) for (const next of edges.get(name) ?? []) names.add(next);
  return names;
}

export function affectedPackageNames(code: string[], packages: MelosPackage[], { includeParents = true } = {}) {
  const owners = packages.toSorted((a, b) => b.location.length - a.location.length);
  const affected = new Set<string>();
  for (const file of code) {
    for (const pkg of owners) {
      if (!file.startsWith(pkg.location + '/')) continue;
      affected.add(pkg.name);
      // Package test workflows also build their examples. Analysis maps nested
      // packages back to their containing row after following dependents.
      if (!includeParents) break;
    }
  }
  return reachable(affected, new Map(packages.map(pkg => [pkg.name, pkg.dependents])));
}

// PRs measure SDK and benchmark changes. Main measures all package changes,
// including integrations used by the example.
export function exampleSizeTargets(files: string[], packages: MelosPackage[], removedManifest: boolean) {
  const both = ['android', 'ios'];
  const targets = new Set<string>();
  for (const file of files) {
    if (isSizeInput(file)) return both;
    if (!file.startsWith('packages/')) continue;
    if (removedManifest) return both;
    const [, dir] = file.split('/');
    if (dir !== 'dart' && dir !== 'flutter') {
      // Preserve the conservative fallback for packages unknown to Melos.
      if (!packages.some(pkg => pkg.location === 'packages/' + dir)) return both;
      continue;
    }
    const path = file.replace(/^packages\/(?:dart|flutter(?:\/example)?)\//, '');
    if (/^(lib|assets|hook|src)\//.test(path) || /^(pubspec(_overrides)?\.yaml|pubspec\.lock|build\.yaml)$/.test(path)) return both;
    if (path.startsWith('android/')) targets.add('android');
    if (path.startsWith('ios/') || path.startsWith('darwin/')) targets.add('ios');
  }
  return both.filter(target => targets.has(target));
}
