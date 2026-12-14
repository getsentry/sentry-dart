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

export function fullSelection(): Selection {
  return { shared: true, pana: true, platforms: new Set(PLATFORMS) };
}

export function selectJobs(event: string, filters: Record<string, string[]>): Selection {
  if (event !== 'pull_request') return fullSelection();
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
    if (matched.length === 0) return fullSelection();
    for (const [platform] of matched) platforms.add(platform);
  }
  return { shared: false, pana, platforms };
}

export function flutterTargets({ platforms }: Selection) {
  return new Set(PLATFORMS.filter(platform => platforms.has(platform)).flatMap(
    platform => Object.keys(TARGETS_BY_PLATFORM[platform]),
  ));
}

export function platformOutputs(selection: Selection, matrix = flutterRows(flutterTargets(selection))): Record<string, string> {
  const { shared, pana, platforms } = selection;
  return {
    shared: String(shared), pana: String(pana),
    ...Object.fromEntries(PLATFORMS.map(platform => [platform, String(platforms.has(platform))])),
    flutter_matrix: JSON.stringify(matrix),
  };
}

function flutterRows(selected: Set<string>) {
  const include = Object.values(TARGETS_BY_PLATFORM).flatMap(group => Object.entries(group))
    .filter(([target]) => selected.has(target)).map(([target, platform]) => ({ target, platform }));
  return { target: include.map(row => row.target), include };
}

// Share a runner when SDK tests and an example build need the same toolchain.
// Direct example edits must never expand the SDK test matrix.
export function flutterJobs(sdk: Set<string>, example: string[], {
  unitTests = false, androidTests = false, coreImplementation = false,
} = {}) {
  const tests = new Set(sdk);
  if (unitTests) for (const target of ['macos', 'linux', 'windows', 'js', 'wasm']) tests.add(target);
  if (androidTests) tests.add('android');
  if (coreImplementation) for (const target of ['linux', 'js', 'wasm']) tests.add(target);
  const builds = new Set(sdk);
  builds.delete('wasm');
  let exampleTests = builds.has('linux') || builds.has('js');
  for (const path of example) {
    const dir = path.split('/')[0];
    if (dir === 'integration_test' || dir === 'test_driver') continue;
    if (dir === 'test') exampleTests = true;
    else if (['android', 'ios', 'macos', 'linux', 'windows', 'web'].includes(dir)) {
      builds.add(dir === 'web' ? 'js' : dir);
      if (dir === 'web') exampleTests = true;
    } else {
      exampleTests = true;
      for (const target of flutterTargets(fullSelection())) if (target !== 'wasm') builds.add(target);
    }
  }
  const selected = new Set([...tests, ...builds]);
  if (exampleTests) {
    selected.add('linux');
    selected.add('js');
  }
  const rows = flutterRows(selected);
  return {
    ...rows,
    tests: rows.target.filter(target => tests.has(target)),
    builds: rows.target.filter(target => builds.has(target)),
    example_tests: exampleTests,
  };
}
