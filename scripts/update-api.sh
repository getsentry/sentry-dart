#!/bin/sh
# Regenerates the public API reports of the packages published to pub.dev
# with the dart_apitool version locked in tool/api. CI fails when the
# committed reports are stale.
#
# Needs jq and the Flutter SDK from .fvmrc on PATH, for example:
#   fvm exec ./scripts/update-api.sh
set -eu

script_dir=$(dirname "$0")
repo_root=$(cd "$script_dir/.." && pwd)
tool_dir="$repo_root/tool/api"

tmp_dir=$(mktemp -d)
cleanup() {
  rm -rf "$tmp_dir"
}
trap cleanup EXIT
trap 'cleanup; exit 1' INT TERM

dart pub get --enforce-lockfile --directory "$tool_dir"

# Usage: update_report <package directory relative to the repo root>
update_report() {
  package_dir="$repo_root/$1"
  package_name=$(sed -n 's/^name: *//p' "$package_dir/pubspec.yaml")
  if [ -z "$package_name" ]; then
    echo "No package name in $1/pubspec.yaml." >&2
    exit 1
  fi
  raw_report="$tmp_dir/$package_name.json"
  (cd "$tool_dir" && dart run dart_apitool:main extract \
    --input "$package_dir" \
    --output "$raw_report")
  mkdir -p "$package_dir/api"
  jq -e -f "$repo_root/scripts/update-api.jq" "$raw_report" \
    >"$package_dir/api/$package_name.api.json"
}

# Keep in sync with the pub-dev packages in .craft.yml.
update_report packages/dart
update_report packages/flutter
update_report packages/dio
update_report packages/drift
update_report packages/file
update_report packages/firebase_remote_config
update_report packages/grpc
update_report packages/hive
update_report packages/isar
update_report packages/link
update_report packages/logging
update_report packages/sqflite
update_report packages/supabase
