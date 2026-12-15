import { appendFileSync, readFileSync, statSync } from 'node:fs';
import { join } from 'node:path';
import { Minimatch } from 'minimatch';
import { parse } from 'yaml';

import { buildPlan } from './ci-plan.ts';
import { platformOutputs, sdkChannels, selectJobs } from './ci-platforms.ts';

interface MelosPackage {
  name: string;
  location: string;
  dependents: string[];
}

function affectedPackageNames(code: string[], packages: MelosPackage[]): Set<string> {
  const dependents = new Map(packages.map(pkg => [pkg.name, pkg.dependents]));
  const affected = new Set<string>();
  for (const pkg of packages) {
    // A nested package change also affects the containing workspace package.
    if (code.some(path => path.startsWith(pkg.location + '/'))) affected.add(pkg.name);
  }
  // Set iteration also visits newly added transitive dependents.
  for (const name of affected) {
    for (const dependent of dependents.get(name)!) affected.add(dependent);
  }
  return affected;
}

export function classifyPaths(paths: string[]): Record<string, string[]> {
  const rules: Record<string, string[]> = parse(readFileSync('.github/file-filters.yml', 'utf8'));
  const filters: Record<string, string[]> = {};
  for (const [name, patterns] of Object.entries(rules)) {
    if (!name.startsWith('ci_')) continue;
    const globs = patterns.map(pattern => new Minimatch(pattern, { dot: true }));
    filters[name] = paths.filter(path => globs.some(glob => glob.match(path)));
  }
  return filters;
}

if (import.meta.main) {
  const { EVENT, RUNNER_TEMP, GITHUB_OUTPUT, GITHUB_STEP_SUMMARY, PACKAGE_PLAN } = process.env;
  if (!EVENT || !RUNNER_TEMP || !GITHUB_OUTPUT || !GITHUB_STEP_SUMMARY) throw new Error('Missing CI environment');
  const push = EVENT !== 'pull_request';
  const filters = push ? {} : classifyPaths(readFileSync(join(RUNNER_TEMP, 'ci-paths'), 'utf8').split('\0').filter(Boolean));
  const pathSelection = selectJobs(EVENT, filters);
  let outputs: Record<string, string>;

  if (PACKAGE_PLAN === 'true') {
    const files = filters.ci_changed ?? [];
    const ignored = new Set(filters.ci_ignored);
    const code = files.filter(path => !ignored.has(path));
    const packages = JSON.parse(readFileSync(join(RUNNER_TEMP, 'packages.json'), 'utf8'));
    const affected = affectedPackageNames(code, packages);
    const removedManifest = !push && statSync(join(RUNNER_TEMP, 'removed-manifests')).size > 0;
    const { plan, selection } = buildPlan(files, code, affected, pathSelection, { push, removedManifest });
    outputs = { ...platformOutputs(selection), plan: JSON.stringify(plan) };
    appendFileSync(GITHUB_STEP_SUMMARY, ['### CI preview selection', '', '```json', JSON.stringify(plan, null, 2), '```', ''].join('\n'));
  } else {
    outputs = platformOutputs(pathSelection);
  }
  outputs.channels = JSON.stringify(sdkChannels(EVENT));
  for (const [key, value] of Object.entries(outputs)) appendFileSync(GITHUB_OUTPUT, `${key}=${value}\n`);
}
