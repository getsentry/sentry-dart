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

export function flutterTargets({ platforms }: Selection, linuxOnly = false) {
  return new Set(PLATFORMS.filter(platform => platforms.has(platform)).flatMap(
    platform => Object.keys(TARGETS_BY_PLATFORM[platform]),
  ).filter(target => !linuxOnly || target === 'linux'));
}

export function platformOutputs(selection: Selection, flutterLinuxOnly = false): Record<string, string> {
  const { shared, pana, platforms } = selection;
  return {
    shared: String(shared), pana: String(pana),
    ...Object.fromEntries(PLATFORMS.map(platform => [platform, String(platforms.has(platform))])),
    flutter_matrix: flutterMatrix(flutterTargets(selection, flutterLinuxOnly)),
  };
}

export function flutterMatrix(selected: Set<string>) {
  const include = Object.values(TARGETS_BY_PLATFORM).flatMap(group => Object.entries(group))
    .filter(([target]) => selected.has(target)).map(([target, platform]) => ({ target, platform }));
  return JSON.stringify({ target: include.map(row => row.target), include });
}
