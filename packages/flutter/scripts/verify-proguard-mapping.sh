#!/usr/bin/env bash
set -euo pipefail

# NOTE: unlike generate-sentry-java-proguard.sh, this script stays useful even after
# https://github.com/dart-lang/native/issues/681 is completed and jnigen generates the
# keep rules itself -- it verifies R8's actual behavior, not just that the rules exist,
# which guards against R8 upgrades, jnigen bugs, or conflicting rules elsewhere in
# proguard-rules.pro.
#
# Verifies that R8 actually honors android/proguard-rules.pro, rather than just
# checking that it is textually in sync with tool/jnigen.dart (see
# generate-sentry-java-proguard.sh --check). Builds the example app in release
# mode (minifyEnabled), then checks the result in two ways:
#
# 1. Every io.sentry.* class listed in tool/jnigen.dart maps to itself in R8's
#    mapping.txt, i.e. R8 did not rename or strip it.
# 2. tool/verify_r8_jni_members.dart: every class and member that the
#    hand-written Dart code reaches through the JNI bindings (methods, fields,
#    constructors, and the methods of interfaces Dart implements) is in the
#    APK's dex under its original name and descriptor, resolved through
#    supertypes the way JNI's GetMethodID/GetFieldID do. Members the Dart code
#    doesn't reach are free to go, so narrower keep rules still pass.
#
# Requires the Android SDK build-tools (for dexdump), found through
# $ANDROID_HOME or $ANDROID_SDK_ROOT.
#
# Usage:
#   scripts/verify-proguard-mapping.sh

# Move to the Flutter package root (…/flutter).
cd "$(dirname "$0")/../"
flutter_root="$(pwd)"

jnigen_dart="tool/jnigen.dart"
mapping_file="example/build/app/outputs/mapping/release/mapping.txt"
apk_file="example/build/app/outputs/flutter-apk/app-release.apk"

android_sdk="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}"
dexdump=$(ls -d "$android_sdk"/build-tools/*/dexdump 2>/dev/null | sort -V | tail -n 1 || true)
if [[ -z "$android_sdk" || ! -x "$dexdump" ]]; then
    echo "error: dexdump not found -- set ANDROID_HOME to an Android SDK with build-tools installed" >&2
    exit 1
fi

classes=$(./scripts/list-jni-sentry-classes.sh)

cd example
flutter build apk --release --target-platform=android-x64
cd "$flutter_root"

if [[ ! -f "$mapping_file" ]]; then
    echo "error: $mapping_file not found -- did the release build run with minifyEnabled?" >&2
    exit 1
fi

failures=()
while IFS= read -r class; do
    [[ -z "$class" ]] && continue
    # A class-level mapping.txt entry looks like "original.Name -> obfuscated:".
    # When R8 keeps the original name, obfuscated == original.
    if ! grep -qxF "$class -> $class:" "$mapping_file"; then
        failures+=("$class")
    fi
done <<<"$classes"

if [[ ${#failures[@]} -gt 0 ]]; then
    echo "error: the following io.sentry.* classes were renamed or stripped by R8:" >&2
    for class in "${failures[@]}"; do
        echo "  - $class" >&2
        grep -F "$class" "$mapping_file" >&2 || echo "    (not present in $mapping_file at all)" >&2
    done
    echo "" >&2
    echo "Check that android/proguard-rules.pro still keeps these classes; run scripts/generate-sentry-java-proguard.sh if it's out of date." >&2
    exit 1
fi

echo "All io.sentry.* classes from $jnigen_dart map to themselves in $mapping_file"

dex_dir=$(mktemp -d)
trap 'rm -rf "$dex_dir"' EXIT
unzip -q "$apk_file" 'classes*.dex' -d "$dex_dir"
for dex in "$dex_dir"/classes*.dex; do
    "$dexdump" "$dex"
done >"$dex_dir/dexdump.txt"

dart run tool/verify_r8_jni_members.dart "$dex_dir/dexdump.txt"
