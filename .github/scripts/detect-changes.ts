import { appendFileSync, readFileSync, statSync } from 'node:fs';
import { join } from 'node:path';
import { Minimatch } from 'minimatch';
import { parse } from 'yaml';

import { buildPlan } from './ci-plan.ts';
import { platformOutputs, selectJobs } from './ci-platforms.ts';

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
    const affected = JSON.parse(readFileSync(join(RUNNER_TEMP, 'affected.json'), 'utf8')).map((pkg: { name: string }) => {
      if (typeof pkg.name !== 'string') throw new Error('Expected a package name from Melos');
      return pkg.name;
    });
    const removedManifest = !push && statSync(join(RUNNER_TEMP, 'removed-manifests')).size > 0;
    const { plan, selection } = buildPlan(filters.ci_changed ?? [], filters.ci_ignored ?? [], affected, pathSelection, { push, removedManifest });
    outputs = { ...platformOutputs(selection), plan: JSON.stringify(plan) };
    appendFileSync(GITHUB_STEP_SUMMARY, ['### CI preview selection', '', '```json', JSON.stringify(plan, null, 2), '```', ''].join('\n'));
  } else {
    outputs = platformOutputs(pathSelection);
  }
  for (const [key, value] of Object.entries(outputs)) appendFileSync(GITHUB_OUTPUT, `${key}=${value}\n`);
}
