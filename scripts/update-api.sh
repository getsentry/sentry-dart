#!/bin/sh
# Regenerates the public API reports of the sentry and sentry_flutter
# packages with dart_apitool. CI fails when the committed reports are stale.
#
# Needs jq and the Flutter SDK from .fvmrc on PATH, for example:
#   fvm exec ./scripts/update-api.sh
set -eu

DART_APITOOL_VERSION=0.23.2

script_dir=$(dirname "$0")
repo_root=$(cd "$script_dir/.." && pwd)

tmp_dir=$(mktemp -d)
cleanup() {
  rm -rf "$tmp_dir"
}
trap cleanup EXIT
trap 'cleanup; exit 1' INT TERM

dart pub global activate dart_apitool "$DART_APITOOL_VERSION"

# Usage: update_report <directory under packages/> <package name>
update_report() {
  package_dir="$repo_root/packages/$1"
  raw_report="$tmp_dir/$2.json"
  dart pub global run dart_apitool:main extract \
    --input "$package_dir" \
    --output "$raw_report"
  mkdir -p "$package_dir/api"
  # Drop the temporary copy's path and the versions that every release bumps,
  # so the report only changes when the API does. dart_apitool prefixes usage
  # paths with src/ only when the checkout and the temp dir share a parent,
  # so strip that prefix to get the same report from any checkout location.
  jq -e '
    del(.packageApi.packagePath, .packageApi.packageVersion)
    | (.packageApi.packageDependencies[] | select(.packageName == "sentry"))
      |= del(.packageVersion)
    | .missingEntryPoints[].usages[] |= sub("^src/"; "")
  ' "$raw_report" >"$package_dir/api/$2.api.json"
}

update_report dart sentry
update_report flutter sentry_flutter
