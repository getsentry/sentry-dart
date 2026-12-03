import { appendFileSync, readFileSync, statSync } from 'node:fs';
import { join } from 'node:path';
import { Minimatch } from 'minimatch';
import { parse } from 'yaml';

import { buildPlan } from './ci-plan.ts';

const TARGETS_BY_PLATFORM = {
  android: { android: 'Android' },
  cocoa: { ios: 'iOS', macos: 'macOS' },
  desktop: { linux: 'Linux', windows: 'Windows' },
  web: { js: 'Web', wasm: 'Wasm' },
};
type Platform = keyof typeof TARGETS_BY_PLATFORM;
const PLATFORMS = Object.keys(TARGETS_BY_PLATFORM) as Platform[];

export interface Selection {
  shared: boolean;
  pana: boolean;
  platforms: Set<Platform>;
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

export function selectJobs(event: string, filters: Record<string, string[]>): Selection {
  const everything = { shared: true, pana: true, platforms: new Set(PLATFORMS) };
  if (event !== 'pull_request') return everything;
  function files(name: string) {
    if (!Array.isArray(filters[name])) throw new Error(`Missing path filter ${name}; check .github/file-filters.yml`);
    return new Set(filters[name]);
  }

  const ignored = files('ci_ignored');
  const pana = files('ci_package_docs').size > 0;
  const filesByPlatform = PLATFORMS.map(platform => [platform, files('ci_' + platform)] as const);
  const platforms = new Set<Platform>();
  for (const file of files('ci_changed')) {
    if (ignored.has(file)) continue;
    const matched = filesByPlatform.filter(([, paths]) => paths.has(file));
    if (matched.length === 0) return everything;
    for (const [platform] of matched) platforms.add(platform);
  }
  return { shared: false, pana, platforms };
}

export function platformOutputs({ shared, pana, platforms }: Selection): Record<string, string> {
  const targets = PLATFORMS.filter(platform => platforms.has(platform)).flatMap(
    platform => Object.entries(TARGETS_BY_PLATFORM[platform]),
  );
  return {
    shared: String(shared), pana: String(pana),
    ...Object.fromEntries(PLATFORMS.map(platform => [platform, String(platforms.has(platform))])),
    flutter_matrix: JSON.stringify({
      target: targets.map(([target]) => target),
      include: targets.map(([target, platform]) => ({ target, platform })),
    }),
  };
}

if (import.meta.main) {
  const { EVENT, RUNNER_TEMP, GITHUB_OUTPUT, GITHUB_STEP_SUMMARY, PACKAGE_PLAN } = process.env;
  if (!EVENT || !RUNNER_TEMP || !GITHUB_OUTPUT || !GITHUB_STEP_SUMMARY) throw new Error('Missing CI environment');
  const push = EVENT !== 'pull_request';
  const filters = push ? {} : classifyPaths(readFileSync(join(RUNNER_TEMP, 'ci-paths'), 'utf8').split('\0').filter(Boolean));
  const selection = selectJobs(EVENT, filters);
  const outputs = platformOutputs(selection);

  if (PACKAGE_PLAN === 'true') {
    const affected = JSON.parse(readFileSync(join(RUNNER_TEMP, 'affected.json'), 'utf8')).map((pkg: { name: string }) => {
      if (typeof pkg.name !== 'string') throw new Error('Expected a package name from Melos');
      return pkg.name;
    });
    const removedManifest = !push && statSync(join(RUNNER_TEMP, 'removed-manifests')).size > 0;
    const plan = buildPlan(filters.ci_changed ?? [], filters.ci_ignored ?? [], affected, selection, { push, removedManifest });
    outputs.plan = JSON.stringify(plan);
    appendFileSync(GITHUB_STEP_SUMMARY, ['### CI preview selection', '', '```json', JSON.stringify(plan, null, 2), '```', ''].join('\n'));
  }
  for (const [key, value] of Object.entries(outputs)) appendFileSync(GITHUB_OUTPUT, `${key}=${value}\n`);
}
