// Match the package workflows that call each composite test action.
const dartTests = ['dart', 'dio', 'drift', 'file', 'grpc', 'hive', 'link', 'logging'];
const flutterTests = ['firebase_remote_config', 'flutter', 'isar', 'sqflite', 'supabase'];
const testOwners = new Set([...dartTests, ...flutterTests, 'sentry_webview_flutter']);

// A path without an explicit owner goes through normal SDK change detection.
const workflowJobs = new Map<string, string[]>([
  ...[...dartTests, ...flutterTests].map((job): [string, string[]] => [`.github/workflows/${job}.yml`, [job]]),
  ['.github/workflows/flutter-symbols.yml', ['collector']],
  ['.github/workflows/flutter-symbols-test.yml', ['collector']],
  ['.github/workflows/flutter_test.yml', ['integration']],
  ['.github/workflows/min_version_test.yml', ['minimum']],
  ['.github/workflows/kotlin-version-compatibility.yml', ['kotlin']],
  ['.github/workflows/flutter-sentry-native-fetch.yml', ['native_fetch']],
  ['.github/workflows/package-analysis.yml', ['pana']],
  ...['.craft.yml', 'scripts/update-api.sh', 'scripts/update-api.awk', 'scripts/update-api.jq',
    'tool/api/pubspec.yaml', 'tool/api/pubspec.lock'].map((path): [string, string[]] => [path, ['api_reports']]),
  ['.github/workflows/analyze-package.yml', ['analysis']],
  ['.github/workflows/analyze.yml', ['analysis', 'api_reports']],
  ['.github/scripts/clear-swiftpm-cache.sh', ['flutter', 'integration']],
  ['.github/scripts/test-flutter-desktop.sh', ['flutter']],
  ['.github/workflows/e2e_dart.yml', ['dart_e2e']],
  ['.github/workflows/webview-flutter.yml', ['webview']],
  ['.github/actions/dart-test/action.yml', dartTests],
  ['.github/actions/flutter-test/action.yml', flutterTests],
]);

// Size-only inputs select mobile builds without expanding SDK test coverage.
export function isSizeInput(path: string) {
  return path === 'metrics/flutter.properties' || path === '.github/workflows/size-analysis.yml'
    || path.startsWith('.github/actions/size-analysis-setup/');
}

export function routeChanges(paths: string[]) {
  const jobs = new Set<string>();
  const testPackages = new Set<string>();
  const sdkPaths: string[] = [];
  const nativeTests = new Set<string>();
  const analysisPackages = new Set<string>();
  for (const path of paths) {
    const direct = workflowJobs.get(path);
    if (direct) {
      for (const job of direct) jobs.add(job);
      continue;
    }
    if (path.startsWith('scripts/flutter_symbol_collector/') && !path.endsWith('.md')) {
      jobs.add('collector');
      continue;
    }
    if (path.startsWith('packages/flutter/microbenchmarks/')) {
      if (!path.endsWith('.md')) analysisPackages.add('packages/flutter/microbenchmarks');
      continue;
    }
    if (path.startsWith('packages/flutter/android/src/test/')) {
      if (!path.endsWith('.md')) nativeTests.add('android');
      continue;
    }
    if (path.startsWith('packages/flutter/example/ios/RunnerTests/')) {
      if (!path.endsWith('.md')) nativeTests.add('ios');
      continue;
    }
    const owner = /^packages\/([^/]+)\/(?:test|test_resources)\//.exec(path)?.[1];
    if (owner && !path.endsWith('.md') && testOwners.has(owner)) {
      testPackages.add('packages/' + owner);
      analysisPackages.add('packages/' + owner);
      continue;
    }
    sdkPaths.push(path);
  }
  return { jobs, testPackages, nativeTests, analysisPackages, sdkPaths };
}
