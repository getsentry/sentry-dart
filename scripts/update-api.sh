#!/usr/bin/env bash
# Regenerates the public API reports of the packages that .craft.yml publishes
# to pub.dev, with the dart_apitool version locked in tool/api. CI fails when
# the committed reports are stale.
#
# Needs jq and the Flutter SDK from .fvmrc on PATH, for example:
#   fvm exec ./scripts/update-api.sh
set -euo pipefail

script_dir=$(dirname "$0")
repo_root=$(cd "$script_dir/.." && pwd)
tool_dir="$repo_root/tool/api"

tmp_dir=$(mktemp -d)
cleanup() {
  rm -rf "$tmp_dir"
}
trap cleanup EXIT
trap 'cleanup; exit 1' INT TERM

if ! package_dirs=$(awk -f "$repo_root/scripts/update-api.awk" "$repo_root/.craft.yml"); then
  echo "No pub-dev packages found in .craft.yml." >&2
  exit 1
fi

dart pub get --enforce-lockfile --directory "$tool_dir"

# dart_apitool copies its input with a recursive directory listing that follows
# symlinks. After a local desktop build, plugin links such as
# example/linux/flutter/ephemeral/.plugin_symlinks/sentry_flutter point back at
# packages/flutter, so the copy multiplies (and can fill the disk). Hand it a
# snapshot of the files git knows about instead: tracked files plus untracked
# files that are not ignored, which keeps the layout for path dependencies.
snapshot_dir="$tmp_dir/repo"
mkdir -p "$snapshot_dir"
(cd "$repo_root" && git ls-files -z --cached --others --exclude-standard |
  xargs -0 sh -c 'for f; do if [ -e "$f" ] || [ -L "$f" ]; then printf "%s\\0" "$f"; fi; done' sh |
  tar -cf - --null -T -) | tar -xf - -C "$snapshot_dir"

# Usage: update_report <package directory relative to the repo root>
update_report() {
  package_dir="$repo_root/$1"
  snapshot_package_dir="$snapshot_dir/$1"
  package_name=$(sed -n 's/^name: *//p' "$package_dir/pubspec.yaml")
  if [ -z "$package_name" ]; then
    echo "No package name in $1/pubspec.yaml." >&2
    exit 1
  fi
  raw_report="$tmp_dir/$package_name.json"
  (cd "$tool_dir" && TMPDIR="$tmp_dir" dart run dart_apitool:main extract \
    --input "$snapshot_package_dir" \
    --output "$raw_report")
  mkdir -p "$package_dir/api"
  jq -e -f "$repo_root/scripts/update-api.jq" "$raw_report" \
    >"$package_dir/api/$package_name.api.json"
}

while IFS= read -r package; do
  update_report "$package" </dev/null
done <<EOF
$package_dirs
EOF
