import { execFileSync } from 'node:child_process';
import { readFileSync, rmSync } from 'node:fs';
import { join, resolve } from 'node:path';

const SIMULATORS = 'packages/flutter_tools/lib/src/ios/simulators.dart';
const PATCH = resolve(import.meta.dirname, '../patches/flutter-ios-simulator-log-stream.patch');

interface Inputs {
  core: { info(message: string): void; notice(message: string): void };
  flutterRoot: string;
}

// Backports https://github.com/flutter/flutter/pull/193142. Without it, Flutter can launch the app
// before it reads the simulator log, miss the VM Service URL and wait for it forever.
export function patchFlutterSimulatorLog({ core, flutterRoot }: Inputs): void {
  if (readFileSync(join(flutterRoot, SIMULATORS), 'utf8').includes('logReader._ready')) {
    core.notice('Flutter already waits for the simulator log. Remove the step that patches it, its script and its patch.');
    return;
  }
  execFileSync('git', ['apply', PATCH], { cwd: flutterRoot, stdio: 'inherit' });
  // Makes the flutter command rebuild itself from the patched source.
  rmSync(join(flutterRoot, 'bin/cache/flutter_tools.stamp'), { force: true });
  core.info('Patched Flutter to wait for the simulator log before it launches the app.');
}
