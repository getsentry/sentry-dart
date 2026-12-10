import { execFileSync, spawnSync } from 'node:child_process';
import { appendFileSync, readFileSync, statSync } from 'node:fs';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { Minimatch } from 'minimatch';
import { parse } from 'yaml';

import { buildPlan } from './ci-plan.ts';
import { fullSelection, platformOutputs, selectJobs } from './ci-platforms.ts';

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
  const platformCode = String.raw`dart:(io|ffi|html|js|ui|wasm)|dart\.library\.|package:(ffi|web|jni)/|^[[:space:]]*part[[:space:]]+of[[:space:]]`;
  const result = spawnSync('git', ['--literal-pathspecs', 'grep', '-qE', platformCode, mergeBase, head, '--', ...sources], { cwd });
  if (result.status === 0) return false;
  if (result.status === 1) return true;
  throw new Error('Could not inspect core Dart platform bindings', { cause: result.error });
}

type AnalysisPackage = { name: string; package: string; sdk: string };

export function analysisMatrix(corePaths?: string[], cwd = process.cwd()) {
  const full: { include: AnalysisPackage[] } = parse(readFileSync(new URL('./analysis-matrix.yml', import.meta.url), 'utf8'));
  if (!corePaths) return full;
  try {
    const script = fileURLToPath(new URL('./core_consumers.dart', import.meta.url));
    const files: string[] = JSON.parse(execFileSync('dart', [script, ...corePaths], { cwd, encoding: 'utf8' }));
    const selected = new Set(['packages/dart']);
    for (const file of files) {
      const owner = full.include.find(row => file.startsWith(row.package + '/'));
      // A shared helper outside the matrix may be used by several packages.
      if (!owner) return full;
      selected.add(owner.package);
    }
    return { include: full.include.filter(row => selected.has(row.package)) };
  } catch (error) {
    console.warn('Using full analysis matrix because core consumers could not be determined:', error);
    return full;
  }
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

// These reusable workflows exercise one package each. Other workflow changes
// keep full coverage unless explicitly listed in the path filters.
const dartTests = ['dart', 'dio', 'drift', 'file', 'grpc', 'hive', 'link', 'logging'];
const flutterTests = ['firebase_remote_config', 'flutter', 'isar', 'sqflite', 'supabase'];
const packageWorkflowJobs = new Map<string, string[]>([
  ...[...dartTests, ...flutterTests].map((job): [string, string[]] => [`.github/workflows/${job}.yml`, [job]]),
  ['.github/workflows/webview-flutter.yml', ['webview']],
  ['.github/actions/dart-test/action.yml', dartTests],
  ['.github/actions/flutter-test/action.yml', flutterTests],
]);

if (import.meta.main) {
  const { EVENT, RUNNER_TEMP, GITHUB_OUTPUT, GITHUB_STEP_SUMMARY, PACKAGE_PLAN } = process.env;
  if (!EVENT || !RUNNER_TEMP || !GITHUB_OUTPUT || !GITHUB_STEP_SUMMARY) throw new Error('Missing CI environment');
  const push = EVENT !== 'pull_request';
  const paths = push ? [] : readFileSync(join(RUNNER_TEMP, 'ci-paths'), 'utf8').split('\0').filter(Boolean);
  const workflowJobs = new Set<string>();
  const sdkPaths = paths.filter(path => {
    const jobs = packageWorkflowJobs.get(path);
    if (!jobs) return true;
    for (const job of jobs) workflowJobs.add(job);
    return false;
  });
  const filters = push ? {} : classifyPaths(sdkPaths);
  const pathSelection = selectJobs(EVENT, filters);
  let outputs: Record<string, string>;

  if (PACKAGE_PLAN === 'true') {
    const files = filters.ci_changed ?? [];
    const ignored = new Set(filters.ci_ignored);
    const code = files.filter(path => !ignored.has(path));
    const packages = JSON.parse(readFileSync(join(RUNNER_TEMP, 'packages.json'), 'utf8'));
    const affected = affectedPackageNames(code, packages);
    const removedManifest = !push && statSync(join(RUNNER_TEMP, 'removed-manifests')).size > 0;
    const coreImplementation = !push && !removedManifest && isCoreImplementation(code, process.env.BASE, process.env.HEAD);
    const { plan, selection } = buildPlan(files, code, affected, pathSelection, { push, removedManifest, coreImplementation });
    const analysis = analysisMatrix(plan.flutter_linux_only ? code.filter(path => path.endsWith('.dart')) : undefined);
    const platforms = platformOutputs(selection, plan.flutter_linux_only);
    for (const job of workflowJobs) {
      if (!plan.blocking.includes(job)) plan.blocking.push(job);
    }
    if (workflowJobs.has('flutter')) {
      plan.flutter_linux_only = false;
      platforms.flutter_matrix = platformOutputs(fullSelection()).flutter_matrix;
    }
    outputs = { ...platforms, analysis_matrix: JSON.stringify(analysis), plan: JSON.stringify(plan) };
    appendFileSync(GITHUB_STEP_SUMMARY, ['### CI preview selection', '', '```json', JSON.stringify({ ...plan, analysis: selection.shared ? analysis.include.map(row => row.name) : [] }, null, 2), '```', ''].join('\n'));
  } else {
    outputs = platformOutputs(pathSelection);
  }
  for (const [key, value] of Object.entries(outputs)) appendFileSync(GITHUB_OUTPUT, `${key}=${value}\n`);
}
