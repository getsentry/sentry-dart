import { execFileSync, spawnSync } from 'node:child_process';
import { appendFileSync, readFileSync } from 'node:fs';
import { join, posix } from 'node:path';
import { Minimatch } from 'minimatch';
import { parse } from 'yaml';

import { isSizeInput, routeChanges } from './ci-routes.ts';
import { affectedPackageNames, exampleSizeTargets, type MelosPackage } from './ci-packages.ts';
import { buildPlan } from './ci-plan.ts';
import { flutterMatrix, flutterTargets, fullSelection, platformOutputs, selectJobs } from './ci-platforms.ts';

// A conditional import or export can select a library with no platform markers of its own.
function isConditionalTarget(sources: string[], revisions: string[], cwd: string): boolean {
  const changed = new Set(sources);
  const libraries = spawnSync('git', ['grep', '-lzF', 'dart.library.', ...new Set(revisions), '--', '*.dart'], { cwd, encoding: 'utf8' });
  if (libraries.status === 1) return false;
  if (libraries.status !== 0) throw new Error('Could not list conditional Dart libraries', { cause: libraries.error });

  for (const blob of libraries.stdout.split('\0').filter(Boolean)) {
    const importer = blob.slice(blob.indexOf(':') + 1);
    const content = execFileSync('git', ['show', blob], { cwd, encoding: 'utf8' });
    for (const [directive] of content.matchAll(/\b(?:import|export)\s+[^;]+;/g)) {
      if (!/\bif\s*\(\s*dart\.library\./.test(directive)) continue;
      for (const [, uri] of directive.matchAll(/['"]([^'"]+\.dart)['"]/g)) {
        const path = uri.startsWith('package:sentry/') ? 'packages/dart/lib/' + uri.slice('package:sentry/'.length)
          : posix.join(posix.dirname(importer), uri);
        if (changed.has(path)) return true;
      }
    }
  }
  return false;
}

// API reports, manifests, entry points and mixed-package PRs retain the full
// matrix. The required API-report check also catches an omitted report update.
export function isCoreImplementation(code: string[], base?: string, head?: string, cwd = process.cwd()): boolean {
  const sources = code.filter(path => /^packages\/dart\/lib\/src\/.+\.dart$/.test(path));
  const tests = code.filter(path => /^packages\/dart\/(test|test_resources)\//.test(path));
  if (!base || !head || !sources.length || sources.length + tests.length !== code.length) return false;
  if (sources.some(path => /[/_](ffi|io|js|native|platform|stub|wasm|web)[/_.]/.test(path))) return false;

  // Check both sides so removing the last platform import still gets full
  // coverage. A part can inherit its library's platform imports.
  const mergeBase = execFileSync('git', ['merge-base', base, head], { cwd, encoding: 'utf8' }).trim();
  const platformCode = String.raw`dart:(io|ffi|html|isolate|js|ui|wasm)|dart\.library\.|package:(ffi|web|jni)/|^[[:space:]]*part[[:space:]]+of[[:space:]]`;
  const result = spawnSync('git', ['--literal-pathspecs', 'grep', '-qE', platformCode, mergeBase, head, '--', ...sources], { cwd });
  if (result.status === 0) return false;
  if (result.status === 1) return !isConditionalTarget(sources, [mergeBase, head], cwd);
  throw new Error('Could not inspect core Dart platform bindings', { cause: result.error });
}

type AnalysisPackage = { name: string; package: string; sdk: string };

export function analysisMatrix(): { include: AnalysisPackage[] } {
  return parse(readFileSync(new URL('./analysis-matrix.yml', import.meta.url), 'utf8'));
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
  const { EVENT, RUNNER_TEMP, GITHUB_OUTPUT, GITHUB_STEP_SUMMARY } = process.env;
  if (!EVENT || !RUNNER_TEMP || !GITHUB_OUTPUT || !GITHUB_STEP_SUMMARY) throw new Error('Missing CI environment');
  const push = EVENT !== 'pull_request';
  const paths = push ? [] : readFileSync(join(RUNNER_TEMP, 'ci-paths'), 'utf8').split('\0').filter(Boolean);
  const { jobs, testPackages, sdkPaths } = routeChanges(paths);
  const filters = push ? {} : classifyPaths(sdkPaths.filter(path => !isSizeInput(path)));
  const pathSelection = selectJobs(EVENT, filters);

  const files = filters.ci_changed ?? [];
  const ignored = new Set(filters.ci_ignored);
  const code = files.filter(path => !ignored.has(path));
  const packages: MelosPackage[] = JSON.parse(readFileSync(join(RUNNER_TEMP, 'packages.json'), 'utf8'));
  const affected = affectedPackageNames(code, packages);
  const removedPaths = new Set(push ? [] : readFileSync(join(RUNNER_TEMP, 'removed-manifests'), 'utf8').split('\0'));
  const removedManifest = code.some(path => removedPaths.has(path));
  const coreImplementation = !push && !removedManifest && isCoreImplementation(code, process.env.BASE, process.env.HEAD);
  const { plan, selection, all } = buildPlan(files, code, affected, pathSelection, { push, removedManifest, coreImplementation, allPana: jobs.has('pana') });
  const fullAnalysis = analysisMatrix();
  let analysis: { include: AnalysisPackage[] };
  // A downstream package can use a core type through inference without importing its library.
  if (jobs.has('analysis') || all) analysis = fullAnalysis;
  else if (!selection.shared) analysis = { include: [] };
  else {
    const native = new Set(['ci_android', 'ci_cocoa', 'ci_desktop', 'ci_web'].flatMap(key => filters[key]));
    const analyzed = affectedPackageNames(code.filter(file => !native.has(file) || file.endsWith('.dart')), packages, { includeParents: false });
    const locations = packages.filter(pkg => analyzed.has(pkg.name)).map(pkg => pkg.location);
    // The root E2E app is outside Melos. Nested examples are analyzed by their parent's matrix row.
    if (plan.dart_e2e) locations.push('e2e_test');
    analysis = { include: fullAnalysis.include.filter(row =>
      locations.some(dir => dir === row.package || dir.startsWith(row.package + '/'))) };
  }
  const selectedRows = new Set([...analysis.include.map(row => row.package), ...testPackages]);
  const analysisRows = fullAnalysis.include.filter(row => selectedRows.has(row.package));

  const platforms = platformOutputs(selection, plan.flutter_linux_only);
  const sdkRunsFlutter = plan.blocking.includes('flutter');
  for (const pkg of testPackages) {
    const dir = pkg.slice('packages/'.length);
    const job = dir === 'sentry_webview_flutter' ? 'webview' : dir;
    if (!plan.blocking.includes(job)) plan.blocking.push(job);
  }
  for (const job of jobs) {
    if (job === 'dart_e2e') plan.dart_e2e = true;
    else if (job === 'integration') plan.integration = true;
    else if (!['analysis', 'api_reports', 'pana'].includes(job) && !plan.blocking.includes(job)) plan.blocking.push(job);
  }
  if (jobs.has('flutter')) {
    plan.flutter_linux_only = false;
    platforms.flutter_matrix = flutterMatrix(flutterTargets(fullSelection()));
  } else if (testPackages.has('packages/flutter')) {
    // Flutter's unit tests run on desktop and in Chrome (JS and Wasm).
    const existing = sdkRunsFlutter ? flutterTargets(selection, plan.flutter_linux_only) : [];
    const targets = new Set([...existing, 'linux', 'macos', 'windows', 'js', 'wasm']);
    platforms.flutter_matrix = flutterMatrix(targets);
    plan.flutter_linux_only = false;
  }
  const jobInputs = {
    size: exampleSizeTargets([...code, ...sdkPaths.filter(isSizeInput)], packages, removedManifest),
    api_reports: selection.shared || selection.platforms.has('android') || jobs.has('api_reports'),
    minimum: jobs.has('minimum') ? ['android', 'cocoa', 'web'] : [...selection.platforms],
    integration: jobs.has('integration') ? ['android', 'cocoa'] : [...selection.platforms],
  };
  const outputs = { ...platforms, job_inputs: JSON.stringify(jobInputs), analysis_matrix: JSON.stringify({ include: analysisRows }), plan: JSON.stringify(plan) };
  appendFileSync(GITHUB_STEP_SUMMARY, ['### CI preview selection', '', '```json', JSON.stringify({ ...plan, analysis: analysisRows.map(row => row.name), size: jobInputs.size }, null, 2), '```', ''].join('\n'));
  for (const [key, value] of Object.entries(outputs)) appendFileSync(GITHUB_OUTPUT, `${key}=${value}\n`);
}
