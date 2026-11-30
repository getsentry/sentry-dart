#!/bin/sh
# Regenerates the public API reports of the packages published to pub.dev
# with dart_apitool. CI fails when the committed reports are stale.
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
  jq -e -f "$repo_root/scripts/update-api.jq" "$raw_report" \
    >"$package_dir/api/$2.api.json"
}

# Keep in sync with the pub-dev packages in .craft.yml.
update_report dart sentry
update_report flutter sentry_flutter
update_report dio sentry_dio
update_report drift sentry_drift
update_report file sentry_file
update_report firebase_remote_config sentry_firebase_remote_config
update_report grpc sentry_grpc
update_report hive sentry_hive
update_report isar sentry_isar
update_report link sentry_link
update_report logging sentry_logging
update_report sqflite sentry_sqflite
update_report supabase sentry_supabase
