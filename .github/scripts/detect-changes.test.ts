import assert from 'node:assert/strict';
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import { test } from 'node:test';

import { platformOutputs, selectJobs } from './ci-platforms.ts';
import { ciWorkflowFiles, classifyPaths } from './detect-changes.ts';

function run(event: string, filters: Record<string, string[]>) {
  return platformOutputs(selectJobs(event, filters));
}

// Expected sentry-flutter build matrix for the given targets.
function flutterMatrix(...targets: [string, string][]) {
  return JSON.stringify({
    target: targets.map(([target]) => target),
    include: targets.map(([target, platform]) => ({ target, platform })),
  });
}

const EVERYTHING = {
  shared: 'true',
  pana: 'true',
  android: 'true',
  cocoa: 'true',
  desktop: 'true',
  web: 'true',
  flutter_matrix: flutterMatrix(
    ['android', 'Android'],
    ['ios', 'iOS'],
    ['macos', 'macOS'],
    ['linux', 'Linux'],
    ['windows', 'Windows'],
    ['js', 'Web'],
    ['wasm', 'Wasm'],
  ),
};

const NOTHING = {
  shared: 'false',
  pana: 'false',
  android: 'false',
  cocoa: 'false',
  desktop: 'false',
  web: 'false',
  flutter_matrix: flutterMatrix(),
};

test('push runs everything without filter outputs', () => {
  assert.deepEqual(run('push', {}), EVERYTHING);
});

test('Dart change runs everything', () => {
  const files = ['packages/flutter/lib/src/sentry_flutter.dart'];
  assert.deepEqual(run('pull_request', classifyPaths(files)), EVERYTHING);
});

test('CI change runs everything', () => {
  const files = ['.github/workflows/flutter.yml'];
  assert.deepEqual(run('pull_request', classifyPaths(files)), EVERYTHING);
});

test('CI workflows include every change-detecting workflow and its nested workflows and actions', () => {
  const used = ciWorkflowFiles();
  for (const path of ['.github/workflows/ci.yml', '.github/workflows/detect-changes.yml',
    '.github/workflows/analyze-package.yml', '.github/actions/dart-test', '.github/actions/flutter-test',
    '.github/workflows/size-analysis.yml', '.github/actions/size-analysis-setup']) {
    assert.ok(used.has(path), path);
  }
  for (const path of ['.github/workflows/release.yml', '.github/workflows/testflight.yml']) {
    assert.ok(!used.has(path), path);
  }
});

// Runs the test in a scratch repository with the real path filters and the given files.
function scratchRepo(t: import('node:test').TestContext, files: Record<string, string>) {
  const dir = mkdtempSync(join(tmpdir(), 'detect-changes-'));
  const cwd = process.cwd();
  const filters = readFileSync('.github/file-filters.yml', 'utf8');
  t.after(() => {
    process.chdir(cwd);
    rmSync(dir, { recursive: true, force: true });
  });
  for (const [path, content] of Object.entries({ '.github/file-filters.yml': filters, ...files })) {
    mkdirSync(dirname(join(dir, path)), { recursive: true });
    writeFileSync(join(dir, path), content);
  }
  process.chdir(dir);
}

function workflowUsing(...uses: string[]) {
  return ['jobs:', '  changes:', '    uses: ./.github/workflows/detect-changes.yml',
    '  build:', '    runs-on: ubuntu-latest', '    steps:', ...uses.map(path => `      - uses: ${path}`)].join('\n');
}

test('a missing local workflow fails instead of skipping jobs', t => {
  scratchRepo(t, { '.github/workflows/ci.yml': workflowUsing() });
  assert.throws(() => ciWorkflowFiles(), /detect-changes\.yml/);
});

test('nested actions and .yaml files are matched by their full path', t => {
  const action = 'runs:\n  using: composite\n  steps: []\n';
  scratchRepo(t, {
    '.github/workflows/ci.yaml': workflowUsing('./.github/actions/mobile/build/'),
    '.github/workflows/detect-changes.yml': 'jobs: {}\n',
    '.github/workflows/release.yaml': 'jobs: {}\n',
    '.github/actions/mobile/build/action.yaml': action,
    '.github/actions/mobile/build/run.sh': '',
    '.github/actions/mobile/lint/action.yml': action,
  });
  const files = ['.github/actions/mobile/build/run.sh', '.github/actions/mobile/lint/action.yml',
    '.github/workflows/ci.yaml', '.github/workflows/release.yaml'];
  assert.deepEqual(classifyPaths(files).ci_ignored, ['.github/actions/mobile/lint/action.yml', '.github/workflows/release.yaml']);
});

// getsentry/sentry-dart#4321
test('workflow that CI never runs runs nothing', () => {
  const files = ['.github/workflows/release.yml', '.github/workflows/testflight.yml'];
  assert.deepEqual(run('pull_request', classifyPaths(files)), NOTHING);
});

test('composite action used by CI runs everything', () => {
  const files = ['.github/actions/dart-test/action.yml'];
  assert.deepEqual(run('pull_request', classifyPaths(files)), EVERYTHING);
});

test('Size Analysis setup change runs every platform', () => {
  const files = ['.github/actions/size-analysis-setup/action.yml'];
  assert.deepEqual(run('pull_request', classifyPaths(files)), EVERYTHING);
});

// getsentry/sentry-dart#4226
test('Android SDK bump runs only Android', () => {
  const files = ['packages/flutter/android/build.gradle'];
  assert.deepEqual(run('pull_request', classifyPaths(files)), {
    ...NOTHING,
    android: 'true',
    flutter_matrix: flutterMatrix(['android', 'Android']),
  });
});

// getsentry/sentry-dart#4227
test('Cocoa SDK bump runs only iOS and macOS', () => {
  const files = [
    'packages/flutter/darwin/sentry_flutter/Package.swift',
    'packages/flutter/example/ios/Runner.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved',
    'packages/flutter/example/ios/Runner.xcworkspace/xcshareddata/swiftpm/Package.resolved',
    'packages/flutter/example/macos/Runner.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved',
    'packages/flutter/example/macos/Runner.xcworkspace/xcshareddata/swiftpm/Package.resolved',
  ];
  assert.deepEqual(run('pull_request', classifyPaths(files)), {
    ...NOTHING,
    cocoa: 'true',
    flutter_matrix: flutterMatrix(['ios', 'iOS'], ['macos', 'macOS']),
  });
});

// getsentry/sentry-dart#4216
test('fastlane bump runs nothing', () => {
  const files = ['packages/flutter/example/ios/Gemfile.lock'];
  assert.deepEqual(run('pull_request', classifyPaths(files)), NOTHING);
});

test('Cocoa and desktop changes run both platforms', () => {
  const files = ['packages/flutter/darwin/sentry_flutter/Package.swift', 'packages/flutter/linux/CMakeLists.txt'];
  assert.deepEqual(run('pull_request', classifyPaths(files)), {
    ...NOTHING,
    cocoa: 'true',
    desktop: 'true',
    flutter_matrix: flutterMatrix(['ios', 'iOS'], ['macos', 'macOS'], ['linux', 'Linux'], ['windows', 'Windows']),
  });
});

test('native change with a Dart file runs everything', () => {
  const files = ['packages/flutter/android/build.gradle', 'packages/flutter/lib/src/sentry_flutter.dart'];
  assert.deepEqual(run('pull_request', classifyPaths(files)), EVERYTHING);
});

test('native change with an unmatched script runs everything', () => {
  const files = ['packages/flutter/android/build.gradle', 'packages/flutter/scripts/update-android.sh'];
  assert.deepEqual(run('pull_request', classifyPaths(files)), EVERYTHING);
});

test('package README runs only package analysis', () => {
  const files = ['packages/dio/README.md'];
  assert.deepEqual(run('pull_request', classifyPaths(files)), { ...NOTHING, pana: 'true' });
});

test('package CHANGELOG symlink runs only package analysis', () => {
  const files = ['packages/flutter/CHANGELOG.md'];
  assert.deepEqual(run('pull_request', classifyPaths(files)), { ...NOTHING, pana: 'true' });
});

// Package CHANGELOGs are symlinks, so content edits list only the root file.
test('root CHANGELOG runs only package analysis', () => {
  const files = ['CHANGELOG.md'];
  assert.deepEqual(run('pull_request', classifyPaths(files)), { ...NOTHING, pana: 'true' });
});

test('other docs run nothing', () => {
  const files = ['README.md', 'packages/flutter/example/README.md', 'packages/dart/AGENTS.md'];
  assert.deepEqual(run('pull_request', classifyPaths(files)), NOTHING);
});

test('missing filter output fails instead of skipping jobs', () => {
  const outputs = classifyPaths(['packages/flutter/android/build.gradle']);
  delete outputs.ci_changed;
  assert.throws(() => run('pull_request', outputs), /ci_changed/);
});
