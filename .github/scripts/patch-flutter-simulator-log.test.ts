import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import { type TestContext, test } from 'node:test';

import { patchFlutterSimulatorLog } from './patch-flutter-simulator-log.ts';

const PATCH = join(import.meta.dirname, '../patches/flutter-ios-simulator-log-stream.patch');
const SIMULATORS = 'packages/flutter_tools/lib/src/ios/simulators.dart';
const STAMP = 'bin/cache/flutter_tools.stamp';

// Builds a file that the patch applies to, with each hunk's original lines at their line numbers.
function unpatchedSource(): string {
  const lines: string[] = [];
  for (const line of readFileSync(PATCH, 'utf8').split('\n')) {
    const hunk = /^@@ -(\d+)/.exec(line);
    if (hunk) while (lines.length < Number(hunk[1]) - 1) lines.push('//');
    else if (/^[ -](?!--)/.test(line)) lines.push(line.slice(1));
  }
  return lines.join('\n') + '\n';
}

function setUp(t: TestContext, source: string) {
  const flutterRoot = mkdtempSync(join(tmpdir(), 'flutter-'));
  t.after(() => rmSync(flutterRoot, { recursive: true }));
  for (const [path, content] of [[SIMULATORS, source], [STAMP, 'stamp']]) {
    mkdirSync(dirname(join(flutterRoot, path)), { recursive: true });
    writeFileSync(join(flutterRoot, path), content);
  }
  execFileSync('git', ['init', '--quiet'], { cwd: flutterRoot });

  const notices: string[] = [];
  const core = { info() {}, notice: (message: string) => void notices.push(message) };
  return {
    notices,
    patch: () => patchFlutterSimulatorLog({ core, flutterRoot }),
    source: () => readFileSync(join(flutterRoot, SIMULATORS), 'utf8'),
    hasStamp: () => existsSync(join(flutterRoot, STAMP)),
  };
}

test('patches Flutter and makes it rebuild its tool', t => {
  const flutter = setUp(t, unpatchedSource());
  flutter.patch();
  assert.match(flutter.source(), /await logReader\._ready\.future;/);
  assert.equal(flutter.hasStamp(), false);
  assert.deepEqual(flutter.notices, []);
});

test('leaves a Flutter that ships the fix alone', t => {
  const source = 'await logReader._ready.future;\n';
  const flutter = setUp(t, source);
  flutter.patch();
  assert.equal(flutter.source(), source);
  assert.equal(flutter.hasStamp(), true);
  assert.equal(flutter.notices.length, 1);
});

test('fails when the patch no longer applies', t => {
  const flutter = setUp(t, 'unrelated\n');
  assert.throws(flutter.patch);
  assert.equal(flutter.hasStamp(), true);
});
