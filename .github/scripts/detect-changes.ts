import { appendFileSync, existsSync, readdirSync, readFileSync, statSync } from 'node:fs';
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

interface Step {
  uses?: string;
}
interface Job extends Step {
  steps?: Step[];
}

interface Workflow {
  jobs?: Record<string, Job>;
  runs?: Job;
}

const YAML = /\.ya?ml$/;

// Local workflow and action files that run in a workflow consuming this change detection, such as
// ci.yml and size-analysis.yml, directly or through another local workflow or action.
// Workflows are listed by file and actions by directory, since an action runs any file next to it.
export function ciWorkflowFiles(): Set<string> {
  const read = (file: string): Workflow => parse(readFileSync(file, 'utf8'));
  const used = new Set(readdirSync('.github/workflows')
    .filter(name => YAML.test(name))
    .map(name => `.github/workflows/${name}`)
    .filter(path => Object.values(read(path).jobs ?? {}).some(job => job.uses === './.github/workflows/detect-changes.yml')));
  for (const path of used) {
    const file = path.startsWith('.github/workflows/')
      ? path
      : [`${path}/action.yml`, `${path}/action.yaml`].find(existsSync) ?? `${path}/action.yml`;
    const spec = read(file);
    const jobs = Object.values(spec.jobs ?? {});
    const steps = [...jobs, ...jobs.flatMap(job => job.steps ?? []), ...(spec.runs?.steps ?? [])];
    for (const { uses } of steps) {
      if (uses?.startsWith('./')) used.add(uses.slice(2).replace(/\/+$/, ''));
    }
  }
  return used;
}

export function classifyPaths(paths: string[]): Record<string, string[]> {
  const rules: Record<string, string[]> = parse(readFileSync('.github/file-filters.yml', 'utf8'));
  const filters: Record<string, string[]> = {};
  for (const [name, patterns] of Object.entries(rules)) {
    if (!name.startsWith('ci_')) continue;
    const globs = patterns.map(pattern => new Minimatch(pattern, { dot: true }));
    filters[name] = paths.filter(path => globs.some(glob => glob.match(path)));
  }
  // Workflows and actions that no change-detecting workflow runs, such as release.yml, cannot affect its jobs.
  const used = ciWorkflowFiles();
  const unused = paths.filter(path => {
    if (path.startsWith('.github/actions/')) return ![...used].some(dir => path.startsWith(dir + '/'));
    return /^\.github\/workflows\/[^/]+$/.test(path) && YAML.test(path) && !used.has(path);
  });
  if (filters.ci_ignored) filters.ci_ignored = [...new Set([...filters.ci_ignored, ...unused])];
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
