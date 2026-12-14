import assert from 'node:assert/strict';
import { execFileSync, spawnSync } from 'node:child_process';
import { globSync, mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { basename, dirname, join } from 'node:path';
import { test } from 'node:test';
import { parse } from 'yaml';
import { minimatch } from 'minimatch';

import { buildPlan } from './ci-plan.ts';
import { selectJobs } from './ci-platforms.ts';
import { analysisMatrix, classifyPaths } from './detect-changes.ts';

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

test('standalone PR workflows leave SDK coverage unchanged', t => {
  const dio = 'packages/dio/lib/src/client.dart';
  const packages = [
    { name: 'sentry_dio', location: 'packages/dio', dependents: ['sentry_flutter_example'] },
    { name: 'sentry_flutter_example', location: 'packages/flutter/example', dependents: [] },
  ];
  const baseline = runDetector(t, [], packages);
  const dioOnly = runDetector(t, [dio], packages);
  for (const name of ['pr-classifiers', 'pr-title', 'changelog-preview', 'warden-non-default-branches']) {
    const path = `.github/workflows/${name}.yml`;
    assert.deepEqual(runDetector(t, [path], packages), baseline, name);
    assert.deepEqual(runDetector(t, [path, dio], packages), dioOnly, name);
  }
});

test('a package test workflow runs its own jobs alongside checks for changed code', t => {
  const dio = '.github/workflows/dio.yml';
  const packages = [{ name: 'sentry_grpc', location: 'packages/grpc', dependents: [] }];
  const outputs = runDetector(t, [dio], packages);
  assert.deepEqual(JSON.parse(outputs.plan), {
    blocking: [...baseline, 'dio'], pana: [], integration: false, dart_e2e: false,
  });
  assert.equal(outputs.shared, 'false');
  const grpc = 'packages/grpc/lib/src/client.dart';
  const expected = JSON.parse(runDetector(t, [grpc], packages).plan);
  const mixed = JSON.parse(runDetector(t, [grpc, dio], packages).plan);
  assert.deepEqual(mixed, { ...expected, blocking: [...expected.blocking, 'dio'] });
});

test('shared test actions run every package workflow that calls them', t => {
  const { jobs } = workflow('ci');
  for (const action of ['dart-test', 'flutter-test']) {
    const uses = './.github/actions/' + action;
    const callers = Object.keys(jobs).filter(id => {
      const path = jobs[id].uses;
      if (!path?.startsWith('./.github/workflows/')) return false;
      const called = parse(readFileSync(path, 'utf8')).jobs;
      return Object.keys(called).some(name => called[name].steps?.some((step: { uses?: string }) => step.uses === uses));
    });
    assert.ok(callers.length > 1);
    const outputs = runDetector(t, [uses.slice(2) + '/action.yml'], []);
    const result = JSON.parse(outputs.plan);
    assert.deepEqual({ ...result, blocking: result.blocking.toSorted() }, {
      blocking: [...baseline, ...callers].sort(), pana: [], integration: false, dart_e2e: false,
    }, action);
    assert.equal(outputs.shared, 'false');
    const targets = JSON.parse(outputs.flutter_matrix).target;
    assert.deepEqual(targets, action === 'flutter-test' ? ['android', 'ios', 'macos', 'linux', 'windows', 'js', 'wasm'] : []);
  }
});

test('a package workflow alongside an unknown or shared CI input retains full coverage', t => {
  const full = runDetector(t, [], [], 'push');
  for (const path of ['.github/workflows/ci.yml', '.github/file-filters.yml', '.github/workflows/new.yml']) {
    assert.deepEqual(runDetector(t, [path, '.github/workflows/dio.yml'], []), full, path);
  }
});

test('the Dart E2E workflow only selects Dart E2E', t => {
  const result = JSON.parse(runDetector(t, ['.github/workflows/e2e_dart.yml'], []).plan);
  assert.deepEqual(result.blocking, baseline);
  assert.equal(result.dart_e2e, true);
  assert.equal(result.integration, false);
  assert.deepEqual(result.pana, []);
});

test('package unit tests select their owners for tests and analysis', t => {
  const files = ['packages/dart/test/hub_test.dart', 'packages/dio/test/client_test.dart'];
  const packages = [{ name: 'sentry', location: 'packages/dart', dependents: ['sentry_dio'] },
    { name: 'sentry_dio', location: 'packages/dio', dependents: ['sentry_flutter_example'] },
    { name: 'sentry_flutter_example', location: 'packages/flutter/example', dependents: [] }];
  const outputs = runDetector(t, files, packages);
  assert.deepEqual(JSON.parse(outputs.plan), {
    blocking: [...baseline, 'dart', 'dio'], pana: [], integration: false, dart_e2e: false,
  });
  assert.deepEqual(JSON.parse(outputs.analysis_matrix).include.map((row: { name: string }) => row.name), ['dart', 'dio']);
  assert.equal(JSON.parse(outputs.job_inputs).api_reports, false);
  assert.equal(outputs.android, 'false');
  assert.equal(outputs.cocoa, 'false');
});

test('standalone release and CI workflows leave SDK suites skipped', t => {
  const empty = runDetector(t, [], []);
  for (const file of ['release', 'testflight', 'ci-scripts']) {
    assert.deepEqual(runDetector(t, [`.github/workflows/${file}.yml`], []), empty, file);
  }
});

test('Craft and API generator inputs select API reports without scheduling SDK suites', t => {
  const empty = runDetector(t, [], []);
  for (const path of ['.craft.yml', 'scripts/update-api.sh', 'scripts/update-api.awk', 'scripts/update-api.jq', 'tool/api/pubspec.lock']) {
    const outputs = runDetector(t, [path], []);
    assert.deepEqual(outputs, { ...empty, job_inputs: JSON.stringify({ ...JSON.parse(empty.job_inputs), api_reports: true }) }, path);
  }
});

test('repository metadata skips SDK jobs without narrowing unknown configuration changes', t => {
  const empty = runDetector(t, [], []);
  for (const path of ['.github/CODEOWNERS', '.github/classifiers.toml', '.github/dependabot.yml', '.github/release.yml',
    'agents.toml', 'agents.lock', 'warden.toml', '.claude/settings.json']) {
    assert.deepEqual(runDetector(t, [path], []), empty, path);
  }
  const full = runDetector(t, [], [], 'push');
  for (const path of ['.gitignore', 'scripts/new-tool.sh']) assert.deepEqual(runDetector(t, [path], []), full, path);
});

test('symbol collector PRs run only the collector tests alongside checks for other changes', t => {
  const file = 'scripts/flutter_symbol_collector/lib/src/collector.dart';
  for (const path of [file, '.github/workflows/flutter-symbols.yml', '.github/workflows/flutter-symbols-test.yml']) {
    const outputs = runDetector(t, [path], []);
    assert.deepEqual(JSON.parse(outputs.plan), {
      blocking: [...baseline, 'collector'], pana: [], integration: false, dart_e2e: false,
    });
    assert.deepEqual(JSON.parse(outputs.analysis_matrix).include, []);
    assert.equal(JSON.parse(outputs.job_inputs).api_reports, false);
  }
  const removed = runDetector(t, ['scripts/flutter_symbol_collector/pubspec.yaml'], [], 'pull_request', true);
  assert.deepEqual(JSON.parse(removed.plan).blocking, [...baseline, 'collector']);
  const mixed = runDetector(t, [file, 'packages/dio/test/client_test.dart', '.craft.yml'], []);
  assert.deepEqual(JSON.parse(mixed.plan).blocking, [...baseline, 'dio', 'collector']);
  assert.equal(JSON.parse(mixed.job_inputs).api_reports, true);

  const ci = workflow('ci').jobs;
  const scheduled = workflow('flutter-symbols').jobs;
  assert.equal(ci.collector.uses, './.github/workflows/flutter-symbols-test.yml');
  assert.equal(scheduled.test.uses, ci.collector.uses);
  assert.deepEqual(scheduled.run.needs, ['test']);
  assert.ok(ci.preview.needs.includes('collector'));
  const tests = workflow('flutter-symbols-test');
  assert.deepEqual(Object.keys(tests.jobs), ['test']);
  assert.equal(tests.jobs.test.defaults.run['working-directory'], 'scripts/flutter_symbol_collector');
  const steps = tests.jobs.test.steps;
  assert.equal(steps.find((step: { run?: string }) => step.run === 'dart analyze')?.if,
    "github.event_name == 'pull_request'");
  assert.ok(steps.some((step: { run?: string; if?: string }) => step.run === 'dart test --exclude-tags live' && !step.if));
  assert.equal(steps.find((step: { run?: string }) => step.run === 'dart test --tags live')?.if,
    "github.event_name == 'schedule' || github.event_name == 'workflow_dispatch'");
});

function matchesWorkflowPaths(paths: string[], file: string) {
  return paths.reduce((included, glob) =>
    minimatch(file, glob.replace(/^!/, ''), { dot: true }) ? !glob.startsWith('!') : included, false);
}

test('PR size builds measure SDK and example inputs independently of integration dependencies', t => {
  const graph = [
    { name: 'sentry_grpc', location: 'packages/grpc', dependents: [] },
    { name: 'sentry_dio', location: 'packages/dio', dependents: ['sentry_flutter_example'] },
    { name: 'transitive', location: 'packages/file', dependents: ['sentry_dio'] },
    { name: 'sentry_flutter', location: 'packages/flutter', dependents: ['sentry_flutter_example'] },
    { name: 'benchmarks', location: 'packages/flutter/microbenchmarks', dependents: [] },
    { name: 'sentry_flutter_example', location: 'packages/flutter/example', dependents: [] },
  ];
  const size = (...paths: string[]) => JSON.parse(runDetector(t, paths, graph).job_inputs).size;
  const grpc = 'packages/grpc/lib/src/sentry_grpc_interceptor.dart';
  assert.deepEqual(size(grpc), []);
  assert.deepEqual(size(grpc, 'packages/flutter/example/android/build.gradle'), ['android']);
  assert.deepEqual(size(grpc, 'packages/flutter/example/ios/Runner/AppDelegate.swift'), ['ios']);
  assert.deepEqual(size('packages/dio/lib/client.dart'), []);
  assert.deepEqual(size('packages/file/lib/file.dart'), []);
  assert.deepEqual(size('packages/dio/lib/client.dart', 'packages/flutter/android/build.gradle'), ['android']);
  assert.deepEqual(size('packages/flutter/darwin/plugin.swift'), ['ios']);
  assert.deepEqual(size('packages/flutter/lib/src/plugin.dart'), ['android', 'ios']);
  assert.deepEqual(size('packages/dart/lib/src/client.dart'), ['android', 'ios']);
  for (const path of ['dart/example/bin/main.dart', 'dart/example_web/lib/main.dart', 'dart/tool/check.dart',
    'flutter/test/widget.dart', 'flutter/example/test/home.dart', 'flutter/example/integration_test/all.dart',
    'flutter/api/sentry_flutter.api.json', 'flutter/analysis_options.yaml']) {
    assert.deepEqual(size('packages/' + path), [], path);
  }
  assert.deepEqual(size('packages/flutter/example/pubspec.yaml'), ['android', 'ios']);
  assert.deepEqual(size('packages/flutter/example/assets/logo.png'), ['android', 'ios']);
  assert.deepEqual(size('packages/flutter/microbenchmarks/lib/bench.dart', 'packages/flutter/example/macos/Runner/main.swift'), []);
});

test('size builds retain coverage for missing owners and removed manifests', t => {
  const graph = [
    { name: 'sentry_flutter_example', location: 'packages/flutter/example', dependents: [] },
    { name: 'sentry_grpc', location: 'packages/grpc', dependents: [] },
  ];
  for (const [path, removed] of [['packages/new/lib/plugin.dart', false], ['packages/grpc/pubspec.yaml', true]] as const) {
    const outputs = runDetector(t, [path], graph, 'pull_request', removed);
    assert.deepEqual(JSON.parse(outputs.job_inputs).size, ['android', 'ios']);
  }
});

test('PR size jobs reuse the CI plan and main pushes retain standalone builds', t => {
  const caller = workflow('ci').jobs.size;
  const size = workflow('size-analysis');
  assert.equal(caller.needs, 'changes');
  assert.equal(caller.uses, './.github/workflows/size-analysis.yml');
  assert.ok(caller.if.includes("github.event_name == 'pull_request'"));
  assert.ok(caller.if.includes('job_inputs).size[0] != null'));
  assert.deepEqual(Object.keys(size.on).sort(), ['push', 'workflow_call']);
  assert.deepEqual(size.on.push.branches, ['main']);
  assert.ok(matchesWorkflowPaths(size.on.push.paths, 'packages/hive/lib/sentry_hive.dart'));
  assert.deepEqual(Object.keys(size.jobs).sort(), ['android', 'ios']);
  for (const platform of ['android', 'ios']) {
    assert.ok(caller.with[platform].includes(".size, '" + platform + "')"));
    assert.equal(size.jobs[platform].if, "github.event_name == 'push' || inputs." + platform);
  }
  const routes = (...files: string[]) => runDetector(t, files, []);
  const tests = ['packages/dio/test/client_test.dart', 'packages/dart/test_resources/error.txt'];
  const testOnly = routes(...tests);
  const inputs = JSON.parse(testOnly.job_inputs);
  assert.deepEqual(inputs.size, []);
  for (const file of ['.github/workflows/size-analysis.yml', '.github/actions/size-analysis-setup/action.yml', 'metrics/flutter.properties']) {
    const outputs = routes(...tests, file);
    assert.deepEqual(JSON.parse(outputs.job_inputs), { ...inputs, size: ['android', 'ios'] }, file);
    assert.equal(outputs.plan, testOnly.plan, file);
  }
});

test('SDK metrics only builds when the Dart console sample inputs change', () => {
  const paths: string[] = workflow('metrics').on.push.paths;
  for (const file of ['packages/dart/test/hub_test.dart', 'packages/dart/test_resources/log.txt',
    'packages/flutter/test/widget_test.dart', 'metrics/flutter.properties']) assert.equal(matchesWorkflowPaths(paths, file), false, file);
  for (const file of ['packages/dart/lib/src/hub.dart', 'packages/dart/pubspec.yaml', '.github/workflows/metrics.yml',
    'metrics/prepare-dart.sh', 'metrics/build-dart.sh', 'metrics/compare_sizes.sh']) assert.equal(matchesWorkflowPaths(paths, file), true, file);
});

test('workflow edits enable their own platforms without broadening another workflow', t => {
  const paths = (name: string) => '.github/workflows/' + name + '.yml';
  const integration = workflow('ci').jobs.integration;
  for (const platform of ['android', 'cocoa']) {
    assert.equal(integration.with[platform], "${{ contains(fromJSON(needs.changes.outputs.job_inputs).integration, '" + platform + "') }}");
  }
  const packages = [{ name: 'sentry_flutter', location: 'packages/flutter', dependents: [] }];
  const sdk = 'packages/flutter/android/build.gradle';
  const inputs = (file: string) => {
    const outputs = runDetector(t, [sdk, paths(file)], packages);
    const { minimum, integration, api_reports } = JSON.parse(outputs.job_inputs);
    return { minimum, integration, api_reports };
  };
  assert.deepEqual(inputs('min_version_test'), {
    minimum: ['android', 'cocoa', 'web'], integration: ['android'], api_reports: true,
  });
  assert.deepEqual(inputs('flutter_test'), {
    integration: ['android', 'cocoa'], minimum: ['android'], api_reports: true,
  });
  for (const [file, blocking] of [['kotlin-version-compatibility', 'kotlin'], ['flutter-sentry-native-fetch', 'native_fetch'],
    ['min_version_test', 'minimum'], ['flutter_test', '']]) {
    const result = JSON.parse(runDetector(t, [paths(file)], []).plan);
    assert.deepEqual(result.blocking, blocking ? [...baseline, blocking] : baseline, file);
    assert.equal(result.integration, file === 'flutter_test');
    assert.equal(result.dart_e2e, false);
  }
});

test('analyzer and pana workflow changes select only their own checks', t => {
  for (const name of ['analyze', 'analyze-package', 'package-analysis']) {
    const outputs = runDetector(t, [`.github/workflows/${name}.yml`], []);
    const plan = JSON.parse(outputs.plan);
    assert.deepEqual(plan.blocking, baseline);
    assert.equal(plan.integration || plan.dart_e2e, false);
    assert.equal(JSON.parse(outputs.job_inputs).api_reports, name === 'analyze');
    assert.deepEqual(JSON.parse(outputs.analysis_matrix).include, name === 'package-analysis' ? [] : analysisMatrix().include);
    assert.deepEqual(plan.pana, name === 'package-analysis' ? JSON.parse(runDetector(t, [], [], 'push').plan).pana : []);
  }
});

test('Flutter unit tests retain desktop and browser coverage without mobile builds', t => {
  const unit = 'packages/flutter/test/native/library_loader_test.dart';
  const packages = [{ name: 'sentry_grpc', location: 'packages/grpc', dependents: [] }];
  for (const files of [[unit], [unit, 'packages/grpc/lib/client.dart']]) {
    const outputs = runDetector(t, files, packages);
    const matrix = JSON.parse(outputs.flutter_matrix);
    assert.deepEqual(matrix.target, ['macos', 'linux', 'windows', 'js', 'wasm']);
    assert.deepEqual(matrix.tests, matrix.target);
    assert.deepEqual(matrix.builds, []);
    const result = JSON.parse(outputs.plan);
    assert.equal(result.integration || result.dart_e2e, false);
    assert.deepEqual(result.blocking, files.length === 1 ? [...baseline, 'flutter'] : [...baseline, 'grpc', 'flutter']);
  }
});

test('shared test helpers and unknown package tests retain full coverage', t => {
  const full = runDetector(t, [], [], 'push');
  for (const path of ['packages/_sentry_testing/lib/fixture.dart', 'packages/new/test/example_test.dart']) {
    const outputs = runDetector(t, [path, 'packages/dio/test/client_test.dart'], []);
    assert.equal(outputs.plan, full.plan);
    assert.equal(outputs.analysis_matrix, full.analysis_matrix);
    assert.deepEqual(JSON.parse(outputs.job_inputs).size, ['android', 'ios']);
  }
});

test('root apps can run without a Melos package', () => {
  assert.deepEqual(plan(['min_version_test/pubspec.yaml']).blocking, [...baseline, 'minimum']);
  const e2e = plan(['e2e_test/bin/main.dart']);
  assert.deepEqual(e2e.blocking, baseline);
  assert.equal(e2e.dart_e2e, true);
});

test('Dio retains minimum-version coverage without running Flutter SDK tests', () => {
  const result = plan(['packages/dio/lib/src/client.dart'], ['sentry_dio', 'sentry_flutter_example']);
  assert.deepEqual(result.blocking.sort(), [...baseline, 'dio', 'minimum'].sort());
  assert.equal(result.integration, false);
  assert.equal(result.dart_e2e, false);
  assert.deepEqual(result.pana, [{ package: 'packages/dio', sdk: 'dart' }]);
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
  assert.deepEqual(result.blocking.sort(), [...baseline, 'webview'].sort());
  assert.equal(result.integration, true);
});

test('fallbacks match full push coverage', () => {
  const full = plan([], [], { push: true });
  assert.deepEqual(plan(['new-config']), full);
  assert.deepEqual(plan(['packages/dio/lib/moved.dart']), full);
  assert.deepEqual(plan(['packages/dio/pubspec.yaml'], ['sentry_dio'], { removedManifest: true }), full);
  assert.equal(full.dart_e2e, true);
});

test('a core manifest gets full test coverage and pana for the directly changed packages', () => {
  const full = plan([], [], { push: true });
  const paths = ['packages/dart/pubspec.yaml', 'packages/dio/README.md'];
  const pana = [{ package: 'packages/dart', sdk: 'dart' }, { package: 'packages/dio', sdk: 'dart' }];
  assert.deepEqual(plan(paths, ['sentry']), {
    ...full, blocking: full.blocking.filter(job => job !== 'native_fetch'), pana,
  });
  assert.deepEqual(plan([...paths, 'packages/flutter/scripts/update-native.sh'], ['sentry', 'sentry_flutter']), {
    ...full, pana: [...pana, { package: 'packages/flutter', sdk: 'flutter' }],
  });
});

test('pana covers every publishable package for shared inputs', () => {
  const full = plan([], [], { push: true }).pana;
  assert.ok(full.length > 1);
  for (const path of ['CHANGELOG.md', 'analysis_options.yaml', '.github/workflows/package-analysis.yml']) {
    assert.deepEqual(plan(['packages/dart/lib/src/hub.dart', path], ['sentry']).pana, full, path);
  }
});

test('an implementation-only core PR selects Dart and Flutter as its only package tests', () => {
  const sources = ['packages/dart/lib/src/exception/parser.dart'];
  const filters = classifyPaths(sources);
  const { plan: result } = buildPlan(sources, sources, new Set(['sentry', 'sentry_dio', 'sentry_flutter']),
    selectJobs('pull_request', filters));
  assert.deepEqual(result.pana, [{ package: 'packages/dart', sdk: 'dart' }]);
  assert.deepEqual(result.blocking, [...baseline, 'dart', 'flutter', 'minimum']);
  assert.equal(result.integration, true);
  assert.equal(result.dart_e2e, true);
});

test('core internals always run Linux, JS and Wasm, regardless of platform imports or file names', t => {
  const graph = [{ name: 'sentry', location: 'packages/dart', dependents: ['sentry_dio'] }];
  for (const source of ['transport/noop_encode.dart', 'isolate/sentry_isolate.dart', 'stack_trace/origin_io.dart', 'hub.dart']) {
    const outputs = runDetector(t, ['packages/dart/lib/src/' + source, 'packages/dart/test/hub_test.dart'], graph);
    const matrix = JSON.parse(outputs.flutter_matrix);
    assert.deepEqual(matrix.tests, ['linux', 'js', 'wasm'], source);
    assert.deepEqual(matrix.builds, []);
    assert.deepEqual(JSON.parse(outputs.plan).blocking, [...baseline, 'dart', 'flutter', 'minimum']);
  }
});

test('public inputs and mixed production changes retain downstream coverage', t => {
  const graph = [{ name: 'sentry', location: 'packages/dart', dependents: ['sentry_dio'] }];
  for (const extra of ['packages/dart/lib/sentry.dart', 'packages/dart/pubspec.yaml', 'packages/dart/api/sentry.api.json',
    'packages/dio/lib/src/client.dart', 'packages/_sentry_testing/lib/test.dart', '.github/workflows/ci.yml']) {
    const outputs = runDetector(t, ['packages/dart/lib/src/hub.dart', extra], graph);
    assert.ok(JSON.parse(outputs.plan).blocking.includes('dio'), extra);
    assert.ok(JSON.parse(outputs.flutter_matrix).builds.includes('ios'), extra);
  }
});

function runDetector(t: import('node:test').TestContext, files: string[], packages: object[], event = 'pull_request', removedManifest = false) {
  const dir = mkdtempSync(join(tmpdir(), 'ci-plan-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  writeFileSync(join(dir, 'ci-paths'), files.join('\0') + '\0');
  writeFileSync(join(dir, 'packages.json'), JSON.stringify(packages));
  writeFileSync(join(dir, 'removed-manifests'), removedManifest ? files.filter(path => path.endsWith('pubspec.yaml')).join('\0') + '\0' : '');

  const output = join(dir, 'output');
  execFileSync(process.execPath, ['.github/scripts/detect-changes.ts'], {
    env: { ...process.env, EVENT: event, RUNNER_TEMP: dir,
      GITHUB_OUTPUT: output, GITHUB_STEP_SUMMARY: join(dir, 'summary') },
  });
  return Object.fromEntries(readFileSync(output, 'utf8').trim().split('\n').map(line => {
    const equals = line.indexOf('=');
    return [line.slice(0, equals), line.slice(equals + 1)];
  }));
}

test('implementation changes analyze the affected packages and the workspaces containing their examples', t => {
  const graph = [
    { name: 'sentry_grpc', location: 'packages/grpc', dependents: ['grpc_example'] },
    { name: 'grpc_example', location: 'packages/grpc/example/grpc5', dependents: [] },
    { name: 'sentry_dio', location: 'packages/dio', dependents: ['bridge'] },
    { name: 'bridge', location: 'packages/logging', dependents: ['sentry_flutter_example'] },
    { name: 'sentry_flutter_example', location: 'packages/flutter/example', dependents: [] },
  ];
  const rows = (...files: string[]) => JSON.parse(runDetector(t, files, graph).analysis_matrix).include.map((r: { name: string }) => r.name);
  const grpc = 'packages/grpc/lib/src/sentry_grpc_interceptor.dart';
  assert.deepEqual(rows(grpc), ['grpc']);
  assert.deepEqual(rows('packages/dio/lib/src/client.dart'), ['dio', 'flutter', 'logging']);
  assert.deepEqual(rows(grpc, 'packages/dio/test/client_test.dart'), ['dio', 'grpc']);
});

test('native edits in a mixed PR do not add unrelated Dart analysis rows', t => {
  const graph = [
    { name: 'sentry_grpc', location: 'packages/grpc', dependents: [] },
    { name: 'sentry_flutter', location: 'packages/flutter', dependents: ['sentry_webview_flutter', 'sentry_flutter_example'] },
    { name: 'sentry_webview_flutter', location: 'packages/sentry_webview_flutter', dependents: [] },
    { name: 'sentry_flutter_example', location: 'packages/flutter/example', dependents: [] },
  ];
  const grpc = 'packages/grpc/lib/src/client.dart';
  const rows = (...files: string[]) => JSON.parse(runDetector(t, files, graph).analysis_matrix).include.map((r: { name: string }) => r.name);
  assert.deepEqual(rows(grpc, 'packages/flutter/android/build.gradle'), ['grpc']);
  assert.deepEqual(rows(grpc, 'packages/flutter/example/lib/main.dart'), ['flutter', 'grpc']);
});

test('a README in another package adds pana without selecting its tests or dependents', t => {
  const packages = [
    { name: 'sentry_dio', location: 'packages/dio', dependents: ['sentry_flutter_example'] },
    { name: 'sentry_flutter_example', location: 'packages/flutter/example', dependents: [] },
    { name: 'sentry_grpc', location: 'packages/grpc', dependents: ['sentry_grpc_example'] },
    { name: 'sentry_grpc_example', location: 'packages/grpc/example', dependents: [] },
  ];
  const files = ['packages/grpc/lib/src/client.dart', 'packages/dio/README.md'];
  const result = JSON.parse(runDetector(t, files, packages).plan);
  assert.deepEqual(result.blocking, [...baseline, 'grpc']);
  assert.deepEqual(result.pana.map((entry: { package: string }) => entry.package), ['packages/dio', 'packages/grpc']);
  const dioCode = ['packages/dio/lib/src/client.dart', 'packages/grpc/README.md'];
  const dioPlan = JSON.parse(runDetector(t, dioCode, packages).plan);
  assert.deepEqual(dioPlan.blocking, [...baseline, 'dio', 'minimum']);
});

test('a core implementation PR limits the Flutter test matrix and preserves compatibility platforms', t => {
  const files = ['packages/dart/lib/src/stack_trace/sentry_stack_trace_factory.dart'];
  const packages = [{ name: 'sentry', location: 'packages/dart', dependents: ['sentry_flutter'] },
    { name: 'sentry_flutter', location: 'packages/flutter', dependents: [] }];
  const outputs = runDetector(t, files, packages);
  assert.deepEqual(JSON.parse(outputs.analysis_matrix), analysisMatrix());
  const matrix = JSON.parse(outputs.flutter_matrix);
  assert.deepEqual(matrix.target, ['linux', 'js', 'wasm']);
  assert.deepEqual(matrix.tests, ['linux', 'js', 'wasm']);
  assert.deepEqual(matrix.builds, []);
  for (const platform of ['android', 'cocoa', 'desktop', 'web']) assert.equal(outputs[platform], 'true', platform);
});

test('core implementation changes keep all minimum Flutter builds and only run Kotlin when relevant', t => {
  const source = 'packages/dart/lib/src/stack_trace/sentry_stack_trace_factory.dart';
  const graph = [{ name: 'sentry', location: 'packages/dart', dependents: [] }];
  const outputs = runDetector(t, [source], graph);
  assert.ok(JSON.parse(outputs.plan).blocking.includes('minimum'));
  const targets = JSON.parse(outputs.job_inputs).minimum;
  for (const platform of ['android', 'cocoa', 'web']) assert.ok(targets.includes(platform), platform);
  assert.ok(!JSON.parse(outputs.plan).blocking.includes('kotlin'));
  const mixed = runDetector(t, [source, '.github/workflows/kotlin-version-compatibility.yml'], graph);
  assert.ok(JSON.parse(mixed.plan).blocking.includes('kotlin'));
});

test('changing the Flutter test workflow restores its full matrix alongside a core implementation', t => {
  const source = 'packages/dart/lib/src/stack_trace/sentry_stack_trace_factory.dart';
  const packages = [{ name: 'sentry', location: 'packages/dart', dependents: [] }];
  const outputs = runDetector(t, [source, '.github/workflows/flutter.yml'], packages);
  const result = JSON.parse(outputs.plan);
  assert.deepEqual(result.blocking, [...baseline, 'dart', 'flutter', 'minimum']);
  assert.deepEqual(JSON.parse(outputs.flutter_matrix).target, ['android', 'ios', 'macos', 'linux', 'windows', 'js', 'wasm']);
  assert.deepEqual(JSON.parse(outputs.analysis_matrix), analysisMatrix());
});

test('inferred core types keep every configured analysis row in the required gate', t => {
  const path = 'packages/dart/lib/src/telemetry/span/propagation/propagation_context.dart';
  const outputs = runDetector(t, [path], [{ name: 'sentry', location: 'packages/dart', dependents: [] }]);
  const names = JSON.parse(outputs.analysis_matrix).include.map((row: { name: string }) => row.name);
  assert.ok(names.includes('dio') && names.includes('flutter'));
  assert.deepEqual(JSON.parse(outputs.analysis_matrix), analysisMatrix());
});

test('the analysis workflow uses the selected matrix and keeps API reports and the required gate', () => {
  const caller = workflow('ci').jobs.analyze;
  const { packages, 'api-reports': api, required } = workflow('analyze').jobs;
  assert.equal(caller.with['analysis-matrix'], '${{ needs.changes.outputs.analysis_matrix }}');
  assert.equal(packages.strategy.matrix, '${{ fromJSON(inputs.analysis-matrix) }}');
  assert.deepEqual(required.needs, ['packages', 'api-reports']);
  assert.ok(api.if.includes('inputs.api-reports'));
  assert.ok(required.steps.at(-1).env.EXPECT_PACKAGES.includes(packages.if));
});

test('an Android example fallback emits the same job plan and platform outputs as a push', t => {
  const files = ['packages/flutter/example/android/app/build.gradle'];
  const packages = [{ name: 'sentry_flutter_example', location: 'packages/flutter/example', dependents: [] }];
  const pr = runDetector(t, files, packages);
  const push = runDetector(t, files, packages, 'push');
  assert.deepEqual({ ...pr, job_inputs: push.job_inputs }, push);
  assert.deepEqual(JSON.parse(pr.job_inputs).size, ['android']);
});

test('the dispatcher covers every publishable package and classifies every PR workflow', () => {
  const { jobs } = workflow('ci');
  const { blocking } = plan([], [], { push: true });
  assert.deepEqual(jobs.preview.needs.toSorted(), [...blocking, 'collector'].sort());
  const packages = globSync('packages/*/pubspec.yaml')
    .filter(path => parse(readFileSync(path, 'utf8')).publish_to !== 'none')
    .map(path => basename(dirname(path)))
    .map(dir => dir === 'sentry_webview_flutter' ? 'webview' : dir);
  assert.deepEqual(Object.keys(jobs).sort(), [...blocking, 'integration', 'dart_e2e', 'pana', 'size', 'collector', 'preview'].sort());

  for (const id of packages) {
    assert.ok(jobs[id].if.includes("'" + id + "'"), id);
    const file = id === 'webview' ? 'webview-flutter' : id;
    assert.equal(jobs[id].uses, `./.github/workflows/${file}.yml`);
    if (id === 'webview') continue;
    assert.equal(jobs[id].with.channel, '${{ matrix.channel }}');
    assert.equal(jobs[id].strategy.matrix.channel, '${{ fromJSON(needs.changes.outputs.job_inputs).channels }}');
    assert.equal(jobs[id].strategy['fail-fast'], false);
  }
  const standalone = readdirSync('.github/workflows').filter(name => name.endsWith('.yml'))
    .map(name => name.slice(0, -4)).filter(name => {
      const events = workflow(name).on;
      return Object.hasOwn(events, 'pull_request') || Object.hasOwn(events, 'pull_request_target');
    });
  assert.deepEqual(standalone.sort(), ['changelog-preview', 'changes-in-high-risk-code', 'ci', 'native-bump-recheck',
    'pr-classifiers', 'pr-title', 'testflight', 'warden-non-default-branches']);
});

test('nightly and manual runs add beta to full stable coverage, including integration and E2E', t => {
  const ci = workflow('ci');
  assert.ok(ci.on.schedule[0].cron);
  assert.ok(Object.hasOwn(ci.on, 'workflow_dispatch'));
  for (const event of ['push', 'pull_request', 'schedule', 'workflow_dispatch']) {
    const outputs = runDetector(t, ['packages/dart/pubspec.yaml'], [], event);
    const channels = JSON.parse(outputs.job_inputs).channels;
    assert.deepEqual(channels, ['push', 'pull_request'].includes(event) ? ['stable'] : ['stable', 'beta']);
    assert.ok(JSON.parse(outputs.plan).blocking.includes('flutter'));
  }
  for (const [job, name, id] of [['integration', 'flutter_test', 'android'], ['dart_e2e', 'e2e_dart', 'build']]) {
    assert.equal(ci.jobs[job].with.channels, '${{ toJSON(fromJSON(needs.changes.outputs.job_inputs).channels) }}');
    assert.equal(workflow(name).jobs[id].strategy.matrix.sdk, '${{ fromJSON(inputs.channels) }}');
  }
  assert.ok(workflow('e2e_dart').jobs.build.if.includes('workflow_dispatch'));
  assert.ok(workflow('e2e_dart').jobs.build.if.includes('schedule'));
});

test('minimum-version builds cover each selected platform', () => {
  const { minimum } = workflow('ci').jobs;
  const { jobs } = workflow('min_version_test');
  for (const [target, flag] of Object.entries({ android: 'android', ios: 'cocoa', web: 'web' })) {
    assert.equal(minimum.with[flag], "${{ contains(fromJSON(needs.changes.outputs.job_inputs).minimum, '" + flag + "') }}");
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

const exampleGraph = [
  { name: 'sentry_flutter', location: 'packages/flutter', dependents: ['sentry_flutter_example', 'sentry_webview_flutter'] },
  { name: 'sentry_hive', location: 'packages/hive', dependents: ['sentry_flutter_example'] },
  { name: 'sentry_dio', location: 'packages/dio', dependents: ['sentry_flutter_example'] },
  { name: 'sentry_webview_flutter', location: 'packages/sentry_webview_flutter', dependents: ['sentry_flutter_example'] },
  { name: 'sentry_flutter_example', location: 'packages/flutter/example', dependents: [] },
];

test('Hive selects its tests and consumer analysis without Flutter tests, builds or size', t => {
  const outputs = runDetector(t, ['packages/hive/lib/sentry_hive.dart'], exampleGraph);
  assert.deepEqual(JSON.parse(outputs.plan).blocking, [...baseline, 'hive']);
  assert.equal(JSON.parse(outputs.plan).integration, false);
  assert.deepEqual(JSON.parse(outputs.analysis_matrix).include.map((row: { name: string }) => row.name), ['flutter', 'hive']);
  assert.deepEqual(JSON.parse(outputs.flutter_matrix).target, []);
  assert.deepEqual(JSON.parse(outputs.job_inputs).size, []);
});

test('WebView selects device tests independently of Flutter SDK and size builds', t => {
  const outputs = runDetector(t, ['packages/sentry_webview_flutter/lib/plugin.dart'], exampleGraph);
  assert.deepEqual(JSON.parse(outputs.plan).blocking, [...baseline, 'webview']);
  assert.equal(JSON.parse(outputs.plan).integration, true);
  assert.deepEqual(JSON.parse(outputs.job_inputs).integration, ['android', 'cocoa']);
  assert.deepEqual(JSON.parse(outputs.flutter_matrix).target, []);
  assert.deepEqual(JSON.parse(outputs.job_inputs).size, []);
});

test('example builds and tests stay separate from SDK tests, including mixed PRs', t => {
  const run = (...files: string[]) => runDetector(t, files, exampleGraph);
  const example = 'packages/flutter/example/';
  const app = run(example + 'lib/main.dart');
  assert.deepEqual(JSON.parse(app.plan).blocking, [...baseline, 'flutter']);
  const matrix = JSON.parse(app.flutter_matrix);
  assert.deepEqual(matrix.tests, []);
  assert.deepEqual(matrix.builds, ['android', 'ios', 'macos', 'linux', 'windows', 'js']);
  assert.equal(matrix.example_tests, true);
  const unit = JSON.parse(run(example + 'test/home_screen_test.dart').flutter_matrix);
  assert.deepEqual(unit.target, ['linux', 'js']);
  assert.equal(unit.example_tests, true);
  assert.deepEqual(unit.builds, []);
  const device = run(example + 'integration_test/all.dart');
  assert.equal(JSON.parse(device.plan).integration, true);
  assert.deepEqual(JSON.parse(device.flutter_matrix).target, []);
  const mixed = run(example + 'ios/Runner/AppDelegate.swift', 'packages/flutter/test/basic_test.dart');
  assert.deepEqual(JSON.parse(mixed.flutter_matrix).builds, ['ios']);
  assert.deepEqual(JSON.parse(mixed.flutter_matrix).tests, ['macos', 'linux', 'windows', 'js', 'wasm']);
  assert.deepEqual(JSON.parse(mixed.job_inputs).size, ['ios']);
  const android = run('packages/hive/lib/sentry_hive.dart', 'packages/flutter/android/build.gradle');
  assert.deepEqual(JSON.parse(android.flutter_matrix).target, ['android']);
  assert.deepEqual(JSON.parse(android.job_inputs).size, ['android']);
  assert.deepEqual(JSON.parse(android.job_inputs).integration, ['android']);
  assert.deepEqual(JSON.parse(android.job_inputs).minimum, ['android']);
  assert.deepEqual(JSON.parse(android.plan).pana.map((row: { package: string }) => row.package), ['packages/hive']);
  const dio = run('packages/dio/lib/sentry_dio.dart', 'packages/flutter/android/build.gradle');
  assert.deepEqual(JSON.parse(dio.job_inputs).minimum, ['android', 'cocoa', 'web']);
  const desktop = run('packages/hive/lib/sentry_hive.dart', 'packages/flutter/linux/plugin.cc');
  assert.deepEqual(JSON.parse(desktop.plan).blocking, [...baseline, 'flutter', 'hive']);
  assert.deepEqual(JSON.parse(desktop.job_inputs).integration, []);
});

test('Flutter workflow gates SDK tests, example tests and builds separately', () => {
  const steps = workflow('flutter').jobs.build.steps;
  const action = steps.find((step: { uses?: string }) => step.uses === './.github/actions/flutter-test');
  assert.ok(action.with['run-tests'].includes('.tests, matrix.target'));
  for (const name of ['Prepare example', 'Build example']) {
    assert.ok(steps.find((step: { name?: string }) => step.name?.startsWith(name)).if.includes('.builds, matrix.target'));
  }
  for (const [target, command] of [['linux', 'flutter test'], ['js', 'flutter test --platform chrome']]) {
    const step = steps.find((s: { run?: string }) => s.run === command);
    assert.ok(step.if.includes('.example_tests') && step.if.includes("'" + target + "'"));
  }
});

test('Android example changes retain Kotlin compatibility without selecting unrelated SDK tests', t => {
  const outputs = runDetector(t, ['packages/flutter/example/android/build.gradle'], exampleGraph);
  const result = JSON.parse(outputs.plan);
  assert.deepEqual(result.blocking.toSorted(), [...baseline, 'flutter', 'kotlin'].sort());
  assert.deepEqual(JSON.parse(outputs.flutter_matrix).tests, []);
  assert.deepEqual(JSON.parse(outputs.flutter_matrix).builds, ['android']);
  assert.deepEqual(JSON.parse(outputs.job_inputs).integration, ['android']);
});

test('full runs build the example on all supported targets and run the SDK tests', t => {
  for (const event of ['push', 'schedule', 'workflow_dispatch']) {
    const outputs = runDetector(t, [], exampleGraph, event);
    const matrix = JSON.parse(outputs.flutter_matrix);
    assert.deepEqual(matrix.tests, ['android', 'ios', 'macos', 'linux', 'windows', 'js', 'wasm']);
    assert.deepEqual(matrix.builds, ['android', 'ios', 'macos', 'linux', 'windows', 'js']);
    assert.equal(matrix.example_tests, true);
    assert.deepEqual(JSON.parse(outputs.job_inputs).size, event === 'workflow_dispatch' ? ['android', 'ios'] : []);
  }
});

test('microbenchmarks select standalone Flutter analysis without scheduling SDK jobs', t => {
  const files = ['packages/flutter/microbenchmarks/lib/main.dart'];
  const outputs = runDetector(t, files, exampleGraph);
  assert.deepEqual(JSON.parse(outputs.plan).blocking, baseline);
  assert.deepEqual(JSON.parse(outputs.analysis_matrix).include, [
    { name: 'microbenchmarks', package: 'packages/flutter/microbenchmarks', sdk: 'flutter' },
  ]);
  assert.deepEqual(JSON.parse(outputs.flutter_matrix).target, []);
  assert.deepEqual(JSON.parse(outputs.job_inputs).size, []);
  assert.equal(JSON.parse(outputs.job_inputs).api_reports, false);
  const mixed = runDetector(t, [...files, 'packages/hive/lib/sentry_hive.dart'], exampleGraph);
  assert.deepEqual(JSON.parse(mixed.plan).blocking, [...baseline, 'hive']);
  assert.deepEqual(JSON.parse(mixed.analysis_matrix).include.map((row: { name: string }) => row.name),
    ['flutter', 'hive', 'microbenchmarks']);
});

test('Android unit tests run Gradle without release, size, compatibility or emulator jobs', t => {
  const file = 'packages/flutter/android/src/test/kotlin/io/sentry/flutter/WorkerExitGateTest.kt';
  const outputs = runDetector(t, [file], exampleGraph);
  const matrix = JSON.parse(outputs.flutter_matrix);
  assert.deepEqual(JSON.parse(outputs.plan).blocking, [...baseline, 'flutter']);
  assert.deepEqual(matrix.target, ['android']);
  assert.deepEqual(matrix.tests, ['android']);
  assert.deepEqual(matrix.builds, []);
  assert.deepEqual(JSON.parse(outputs.job_inputs).size, []);
  assert.equal(JSON.parse(outputs.plan).integration, false);
  const mixed = runDetector(t, [file, 'packages/flutter/android/build.gradle'], exampleGraph);
  assert.ok(JSON.parse(mixed.plan).blocking.includes('kotlin'));
  assert.deepEqual(JSON.parse(mixed.flutter_matrix).builds, ['android']);
  assert.deepEqual(JSON.parse(mixed.job_inputs).size, ['android']);
});

test('iOS RunnerTests select just the native simulator test and preserve mixed device coverage', t => {
  const file = 'packages/flutter/example/ios/RunnerTests/SentryFlutterTests.swift';
  const outputs = runDetector(t, [file], exampleGraph);
  assert.deepEqual(JSON.parse(outputs.plan).blocking, baseline);
  assert.equal(JSON.parse(outputs.plan).integration, true);
  assert.deepEqual(JSON.parse(outputs.job_inputs).integration, ['ios']);
  assert.deepEqual(JSON.parse(outputs.job_inputs).size, []);
  assert.deepEqual(JSON.parse(outputs.flutter_matrix).target, []);
  const mixed = runDetector(t, [file, 'packages/flutter/darwin/plugin.swift'], exampleGraph);
  assert.deepEqual(JSON.parse(mixed.job_inputs).integration, ['cocoa']);
  assert.deepEqual(JSON.parse(mixed.job_inputs).size, ['ios']);
});

test('example browser code changes run Chrome widget tests without the SDK suite', t => {
  const outputs = runDetector(t, ['packages/flutter/example/web/index.html'], exampleGraph);
  const matrix = JSON.parse(outputs.flutter_matrix);
  assert.equal(matrix.example_tests, true);
  assert.ok(matrix.target.includes('js'));
  assert.deepEqual(matrix.tests, []);
  assert.deepEqual(matrix.builds, ['js']);
});

test('native unit routes reach the Gradle and Xcode test steps independently of app builds and E2E', () => {
  const android = workflow('flutter').jobs.build.steps;
  const setup = android.findIndex((s: { run?: string }) => s.run?.includes('flutter build apk --config-only'));
  const gradle = android.findIndex((s: { run?: string }) => s.run?.includes(':sentry_flutter:testDebugUnitTest'));
  assert.ok(setup >= 0 && setup < gradle);
  assert.ok(android[setup].if.includes("!contains(fromJSON(inputs.matrix).builds, 'android')"));
  assert.ok(workflow('ci').jobs.integration.with['ios-unit-only'].includes(".integration, 'ios'"));
  const cocoa = workflow('flutter_test').jobs.cocoa;
  assert.ok(cocoa.if.includes('inputs.ios-unit-only'));
  assert.ok(cocoa.strategy.matrix.target.includes(`inputs.ios-unit-only && '["ios"]'`));
  const step = (name: string) => cocoa.steps.find((s: { name?: string }) => s.name === name);
  assert.equal(step('run integration test').if, 'inputs.cocoa');
  assert.ok(step('run native test').run.includes('xcodebuild test'));
  assert.ok(step('run native test').run.includes('-parallel-testing-enabled NO'));
});
