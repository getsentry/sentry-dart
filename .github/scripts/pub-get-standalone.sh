#!/usr/bin/env bash
# Resolves one pub workspace member on its own and runs `dart pub get`.
#
# Resolving the workspace needs the Flutter SDK because some members are
# Flutter packages. Jobs that test Dart-only packages against a specific Dart
# SDK (minimum, stable, beta) install only that SDK, so they resolve the
# package outside of the workspace instead: take it and any members nested in
# it out of the workspace, and link the workspace packages it depends on with
# a pubspec_overrides.yaml. This only edits the CI checkout.
#
# Usage: pub-get-standalone.sh <package directory> [<name>:<constraint>...]
# Extra arguments add hosted overrides, e.g. grpc:^4.0.4.
set -euo pipefail

dir=$1
shift
root=$(git rev-parse --show-toplevel)
prefix=$(git -C "$dir" rev-parse --show-prefix)
prefix=${prefix%/}
members=$(sed -n '/^workspace:/,/^[^ ]/s/^  - //p' "$root/pubspec.yaml")

# Link the workspace packages that the package depends on, directly or
# through other workspace packages. Pub reads every override, so linking
# unrelated (Flutter) members would make a Dart-only resolution fail.
# Stays compatible with the bash 3.2 that macOS ships.
others=()
for member in $members; do
  if [[ "$member" != "$prefix" && "$member" != "$prefix"/* ]]; then
    others+=("$member")
  fi
done
linked=' '
pending="$dir"
while [[ -n "$pending" ]]; do
  pubspec=${pending%%$'\n'*}/pubspec.yaml
  [[ "$pending" == *$'\n'* ]] && pending=${pending#*$'\n'} || pending=
  for member in ${others[@]+"${others[@]}"}; do
    name=$(sed -n 's/^name: *//p' "$root/$member/pubspec.yaml")
    if [[ "$linked" != *" $member "* ]] && grep -q "^  $name:" "$pubspec"; then
      linked+="$member "
      pending+=${pending:+$'\n'}$root/$member
    fi
  done
done

{
  echo 'dependency_overrides:'
  for member in $linked; do
    name=$(sed -n 's/^name: *//p' "$root/$member/pubspec.yaml")
    printf '  %s:\n    path: %s\n' "$name" "$root/$member"
  done
  for override in "$@"; do
    printf '  %s: %s\n' "${override%%:*}" "'${override#*:}'"
  done
} > "$dir/pubspec_overrides.yaml"

for member in $members; do
  if [[ "$member" == "$prefix" || "$member" == "$prefix"/* ]]; then
    sed -i.bak '/^resolution: workspace/d' "$root/$member/pubspec.yaml"
    sed -i.bak "\\#^  - $member\$#d" "$root/pubspec.yaml"
    rm "$root/$member/pubspec.yaml.bak" "$root/pubspec.yaml.bak"
  fi
done

cd "$dir"
cat pubspec_overrides.yaml
dart pub get
