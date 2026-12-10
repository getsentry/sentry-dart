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

// Use the most specific package for size builds: the example is a consumer of
// sentry_flutter, but a sibling package such as microbenchmarks is not a build input.
export function exampleSizeTargets(files: string[], packages: MelosPackage[], removedManifest: boolean) {
  const example = packages.find(pkg => pkg.location === 'packages/flutter/example');
  const deps = new Map<string, string[]>();
  for (const pkg of packages) {
    for (const consumer of pkg.dependents) {
      if (!deps.has(consumer)) deps.set(consumer, []);
      deps.get(consumer)!.push(pkg.name);
    }
  }
  const inputs = reachable(new Set(example ? [example.name] : []), deps);
  const owners = packages.toSorted((a, b) => b.location.length - a.location.length);
  const targets = new Set<string>();
  for (const file of files) {
    if (isSizeInput(file) || file === 'metrics/flutter.properties') return ['android', 'ios'];
    if (!file.startsWith('packages/')) continue;
    // The head graph cannot tell us who used a removed package.
    if (removedManifest || !example) return ['android', 'ios'];
    const owner = owners.find(pkg => file.startsWith(pkg.location + '/'));
    if (!owner) return ['android', 'ios'];
    if (!inputs.has(owner.name)) continue;
    const relative = file.slice(owner.location.length + 1);
    const dir = relative.split('/')[0];
    if (['macos', 'windows', 'linux', 'web', 'example', 'test', 'integration_test', 'test_driver', 'api'].includes(dir)
      || file.startsWith('packages/flutter/sentry-native/')) continue;
    if (dir === 'android') targets.add('android');
    else if (dir === 'ios' || dir === 'darwin') targets.add('ios');
    else return ['android', 'ios'];
  }
  return ['android', 'ios'].filter(target => targets.has(target));
}
