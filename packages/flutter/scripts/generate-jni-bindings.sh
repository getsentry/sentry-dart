#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "$0")/../../.." && pwd)"
flutter_version=$(jq -er '.flutter' "$repo_root/.fvmrc")

if [[ -n ${CI:+x} ]]; then
    echo "Running in CI – setting up Flutter SDK first"
    curl -fLv "https://storage.googleapis.com/flutter_infra_release/releases/stable/linux/flutter_linux_${flutter_version}-stable.tar.xz" --output /tmp/flutter.tar.xz
    tar xf /tmp/flutter.tar.xz -C /tmp
    export PATH="/tmp/flutter/bin:$PATH"
    which flutter
    flutter --version
elif [[ -x "$repo_root/.fvm/flutter_sdk/bin/flutter" ]]; then
    export PATH="$repo_root/.fvm/flutter_sdk/bin:$PATH"
else
    echo "The development Flutter SDK is missing. Run 'fvm install'." >&2
    exit 1
fi

installed_version=$(flutter --version --machine | jq -er '.frameworkVersion')
if [[ "$installed_version" != "$flutter_version" ]]; then
    echo "Expected Flutter $flutter_version from .fvmrc, found $installed_version. Run 'fvm install'." >&2
    exit 1
fi

# Move to the Flutter package root (…/flutter).
cd "$(dirname "$0")/../"

binding_path="lib/src/native/java/binding.dart"
test_binding_path="example/integration_test/android_test_binding.dart"

# Build the example app so the Android library jars (including this plugin's
# classes) are compiled and available on jnigen's gradle classpath.
#
# Note: when bumping `jni`/`jnigen` to an incompatible major version, the
# committed binding can no longer compile against the new runtime, so this
# `flutter build apk` fails before jnigen runs. In that case, first build just
# the plugin's library jar to give jnigen its classpath:
#   (cd example/android && ./gradlew :sentry_flutter:bundleLibCompileToJarRelease)
# then run `dart run tool/jnigen.dart` directly.
cd example
flutter build apk
cd -

# Regenerate the bindings. We use a programmatic entry point (instead of a
# `--config` YAML) so a custom visitor can drop setters that JNIgen would
# otherwise emit with a getter/setter nullability mismatch. See tool/jnigen.dart.
dart run tool/jnigen.dart

# Regenerate the example app's test-only bindings. These are kept out of the
# SDK's bindings so they don't add consumer keep rules. See tool/jnigen_test.dart.
dart run tool/jnigen_test.dart

# Format the generated code so that it passes CI linters.
dart format "$binding_path" "$test_binding_path"

# Regenerate proguard rules so they stay in sync with the JNI class list.
./scripts/generate-sentry-java-proguard.sh
