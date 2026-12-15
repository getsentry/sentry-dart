import assert from 'node:assert/strict';
import { execFileSync, spawnSync } from 'node:child_process';
import { globSync, mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { basename, dirname, join } from 'node:path';
import { test } from 'node:test';
import { parse } from 'yaml';

import { buildPlan } from './ci-plan.ts';
import { platformOutputs, selectJobs } from './ci-platforms.ts';
import { classifyPaths, workspacePackages } from './detect-changes.ts';

const baseline = ['changes', 'validation', 'analyze'];
function plan(files: string[], affected: string[] = [], options: { push?: boolean; removedManifest?: boolean } = {}) {
  const filters = classifyPaths(files);
  const code = files.filter(path => !filters.ci_ignored.includes(path));
  return buildPlan(files, code, new Set(affected), selectJobs(options.push ? 'push' : 'pull_request', filters), options).plan;
}
function workflow(name: string) {
  return parse(readFileSync(`.github/workflows/${name}.yml`, 'utf8'));
}

test('package documentation runs only its pana job', () => {
  const result = plan(['packages/dio/README.md'], ['sentry_dio', 'sentry_flutter_example']);
  assert.deepEqual(result, { blocking: baseline, pana: [{ package: 'packages/dio', sdk: 'dart' }], integration: false, dart_e2e: false });
});

test('root README selects the baseline jobs', () => {
  assert.deepEqual(plan(['README.md']), { blocking: baseline, pana: [], integration: false, dart_e2e: false });
});

test('root apps can run without a Melos package', () => {
  assert.deepEqual(plan(['min_version_test/pubspec.yaml']).blocking, [...baseline, 'minimum']);
  const e2e = plan(['e2e_test/bin/main.dart']);
  assert.deepEqual(e2e.blocking, baseline);
  assert.equal(e2e.dart_e2e, true);
});

test('Dio selects its Flutter example dependent and the minimum-version app', () => {
  const result = plan(['packages/dio/lib/src/client.dart'], ['sentry_dio', 'sentry_flutter_example']);
  assert.deepEqual(result.blocking.sort(), [...baseline, 'dio', 'flutter', 'minimum'].sort());
  assert.equal(result.integration, true);
  assert.equal(result.dart_e2e, false);
});

test('Android edit mixed with docs selects native Android checks', () => {
  const result = plan(['packages/flutter/android/build.gradle', 'README.md'],
    ['sentry_flutter', 'sentry_flutter_example', 'sentry_webview_flutter']);
  assert.deepEqual(result.blocking.sort(), [...baseline, 'flutter', 'webview', 'minimum', 'kotlin'].sort());
  assert.equal(result.integration, true);
  assert.deepEqual(result.pana, []);
});

test('WebView selects the Flutter example and its own minimum-Flutter check', () => {
  const result = plan(['packages/sentry_webview_flutter/lib/plugin.dart'], ['sentry_webview_flutter', 'sentry_flutter_example']);
  assert.deepEqual(result.blocking.sort(), [...baseline, 'webview', 'flutter'].sort());
  assert.equal(result.integration, true);
});

test('fallbacks match full push coverage', () => {
  const full = plan([], [], { push: true });
  assert.deepEqual(plan(['new-config']), full);
  assert.deepEqual(plan(['packages/dio/lib/moved.dart']), full);
  assert.deepEqual(plan(['packages/dio/pubspec.yaml'], ['sentry_dio'], { removedManifest: true }), full);
  assert.equal(full.dart_e2e, true);
});

test('core Dart changes skip only native fetch from the full plan', () => {
  const full = plan([], [], { push: true });
  const paths = ['packages/dart/lib/src/hub.dart', 'packages/dio/README.md'];
  assert.deepEqual(plan(paths, ['sentry']), {
    ...full, blocking: full.blocking.filter(job => job !== 'native_fetch'),
  });
  assert.deepEqual(plan([...paths, 'packages/flutter/scripts/update-native.sh'], ['sentry', 'sentry_flutter']), full);
});

function runDetector(t: import('node:test').TestContext, files: string[], event = 'pull_request') {
  const dir = mkdtempSync(join(tmpdir(), 'ci-plan-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  writeFileSync(join(dir, 'ci-paths'), files.join('\0') + '\0');

  const output = join(dir, 'output');
  execFileSync(process.execPath, ['.github/scripts/detect-changes.ts'], {
    env: { ...process.env, EVENT: event, PACKAGE_PLAN: 'true', RUNNER_TEMP: dir,
      GITHUB_OUTPUT: output, GITHUB_STEP_SUMMARY: join(dir, 'summary') },
  });
  return Object.fromEntries(readFileSync(output, 'utf8').trim().split('\n').map(line => {
    const equals = line.indexOf('=');
    return [line.slice(0, equals), line.slice(equals + 1)];
  }));
}

test('a README in another package adds pana without selecting its tests or dependents', t => {
  const files = ['packages/grpc/lib/src/client.dart', 'packages/dio/README.md'];
  const result = JSON.parse(runDetector(t, files).plan);
  assert.deepEqual(result.blocking, [...baseline, 'grpc']);
  assert.deepEqual(result.pana.map((entry: { package: string }) => entry.package), ['packages/dio', 'packages/grpc']);
  const dioCode = ['packages/dio/lib/src/client.dart', 'packages/grpc/README.md'];
  const dioPlan = JSON.parse(runDetector(t, dioCode).plan);
  assert.deepEqual(dioPlan.blocking, [...baseline, 'dio', 'flutter', 'minimum']);
});

test('the detector emits beta only for nightly and manual runs', t => {
  const channels = (event: string) => JSON.parse(runDetector(t, ['packages/dio/lib/src/client.dart'], event).channels);
  for (const event of ['pull_request', 'push']) assert.deepEqual(channels(event), ['stable'], event);
  for (const event of ['schedule', 'workflow_dispatch']) assert.deepEqual(channels(event), ['stable', 'beta'], event);
});

test('a removed package manifest selects full push coverage', t => {
  const push = JSON.parse(runDetector(t, [], 'push').plan);
  assert.deepEqual(JSON.parse(runDetector(t, ['packages/removed/pubspec.yaml']).plan), push);
  assert.notDeepEqual(JSON.parse(runDetector(t, ['packages/dio/pubspec.yaml']).plan), push);
});

test('the workspace graph follows dependencies and dev_dependencies of every Melos package', () => {
  const packages = new Map(workspacePackages().map(pkg => [pkg.name, pkg]));
  assert.equal(packages.get('sentry_flutter_example')?.location, 'packages/flutter/example');
  assert.equal(packages.get('sentry_grpc_example_grpc5')?.location, 'packages/grpc/example/grpc5');
  assert.ok(packages.get('sentry')?.dependents.includes('sentry_flutter_example'));
  assert.ok(packages.get('sentry_dio')?.dependents.includes('sentry_flutter_example'));
  // sentry lists _sentry_testing only as a dev dependency.
  assert.ok(packages.get('_sentry_testing')?.dependents.includes('sentry'));
});

test('an Android example fallback emits the same job plan and platform outputs as a push', () => {
  // The graph lacks sentry_flutter, as after a package move.
  const files = ['packages/flutter/example/android/app/build.gradle'];
  const fallback = buildPlan(files, files, new Set(['sentry_flutter_example']), selectJobs('pull_request', classifyPaths(files)));
  const push = buildPlan([], [], new Set(), selectJobs('push', {}), { push: true });
  assert.deepEqual(fallback.plan, push.plan);
  assert.deepEqual(platformOutputs(fallback.selection), platformOutputs(push.selection));
});

test('the dispatcher covers every publishable package and classifies every PR workflow', () => {
  const { jobs } = workflow('ci');
  const { blocking } = plan([], [], { push: true });
  assert.deepEqual(jobs.preview.needs.toSorted(), blocking.toSorted());
  const packages = globSync('packages/*/pubspec.yaml')
    .filter(path => parse(readFileSync(path, 'utf8')).publish_to !== 'none')
    .map(path => basename(dirname(path)))
    .map(dir => dir === 'sentry_webview_flutter' ? 'webview' : dir);
  assert.deepEqual(Object.keys(jobs).sort(), [...blocking, 'integration', 'dart_e2e', 'pana', 'preview'].sort());

  for (const id of packages) {
    assert.ok(jobs[id].if.includes("'" + id + "'"), id);
    const file = id === 'webview' ? 'webview-flutter' : id;
    assert.equal(jobs[id].uses, `./.github/workflows/${file}.yml`);
    if (id === 'webview') continue;
    assert.equal(jobs[id].strategy.matrix.channel, '${{ fromJSON(needs.changes.outputs.channels) }}', id);
    assert.equal(jobs[id].with.channel, '${{ matrix.channel }}', id);
  }
  for (const id of ['integration', 'dart_e2e']) assert.equal(jobs[id].with.channels, '${{ needs.changes.outputs.channels }}');
  const standalone = readdirSync('.github/workflows').filter(name => name.endsWith('.yml'))
    .map(name => name.slice(0, -4)).filter(name => {
      const events = workflow(name).on;
      return Object.hasOwn(events, 'pull_request') || Object.hasOwn(events, 'pull_request_target');
    });
  assert.deepEqual(standalone.sort(), ['changelog-preview', 'changes-in-high-risk-code', 'ci', 'native-bump-recheck',
    'pr-classifiers', 'pr-title', 'size-analysis', 'testflight', 'warden-non-default-branches']);
});

test('minimum-version builds cover each selected platform', () => {
  const { minimum } = workflow('ci').jobs;
  const { jobs } = workflow('min_version_test');
  for (const [target, flag] of Object.entries({ android: 'android', ios: 'cocoa', web: 'web' })) {
    assert.equal(minimum.with[flag], "${{ needs.changes.outputs." + flag + " == 'true' }}");
    assert.equal(jobs['build-' + target].if, 'inputs.' + flag);
  }
});

test('a newer PR run cancels the previous run including its aggregate jobs', () => {
  const ci = workflow('ci');
  assert.equal(ci.concurrency['cancel-in-progress'], true);
  assert.equal(ci.concurrency.group, 'ci-preview-${{ github.event.pull_request.number || github.run_id }}');
  for (const job of [ci.jobs.analyze, ci.jobs.preview, workflow('analyze').jobs.required]) {
    assert.equal(job.if, '${{ !cancelled() }}');
  }
});

test('required analysis reports detector failure even if its suites skip', () => {
  const caller = workflow('ci').jobs.analyze;
  assert.equal(caller.with['detection-result'], '${{ needs.changes.result }}');
  const step = workflow('analyze').jobs.required.steps.at(-1);
  assert.equal(step.env.DETECTION_RESULT, '${{ inputs.detection-result }}');
  for (const result of ['success', 'failure', 'cancelled', 'skipped']) {
    const env = { ...process.env, DETECTION_RESULT: result, PACKAGE_RESULT: 'skipped', API_RESULT: 'skipped',
      EXPECT_PACKAGES: 'skipped', EXPECT_API: 'skipped' };
    assert.equal(spawnSync('bash', ['-ec', step.run], { env }).status === 0, result === 'success', result);
  }
});

test('all paths are classified including nested dotfiles, newlines and files beyond the API limit', () => {
  const docs = Array.from({ length: 3100 }, (_, i) => `docs/${i}.md`);
  const android = 'packages/flutter/android/.settings/nested/plugin.gradle';
  const unusual = 'docs/release notes\nnext.md';
  const paths = [...docs, 'packages/dio/lib/source.dart', android, unusual, 'README.md', 'packages/dio/README.md'];
  const filters = classifyPaths(paths);
  assert.deepEqual(filters.ci_changed, paths);
  assert.deepEqual(filters.ci_android, [android]);
  assert.deepEqual(filters.ci_ignored, [...docs, unusual, 'README.md', 'packages/dio/README.md']);
  assert.deepEqual(filters.ci_package_docs, ['packages/dio/README.md']);
});

test('gate requires selected success and accepts intentional skips', () => {
  const script = workflow('ci').jobs.preview.steps.at(-1).run;
  const passes = (result: string, outputs: Record<string, string>) => {
    const needs = { changes: { result: 'success', outputs }, validation: { result: 'success' }, analyze: { result: 'success' },
      dart: { result }, flutter: { result: 'skipped' } };
    return spawnSync('bash', ['-ec', script], { env: { ...process.env, JOBS: JSON.stringify(needs) } }).status === 0;
  };
  const outputs = { plan: JSON.stringify({ blocking: [...baseline, 'dart'] }) };
  assert.ok(passes('success', outputs));
  for (const result of ['skipped', 'cancelled', 'failure']) assert.equal(passes(result, outputs), false, result);
  assert.equal(passes('success', {}), false);
});
