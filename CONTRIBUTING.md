<p align="center">
  <a href="https://sentry.io" target="_blank" align="center">
    <picture>
      <source srcset="https://sentry-brand.storage.googleapis.com/sentry-logo-white.png" media="(prefers-color-scheme: dark)" />
      <source srcset="https://sentry-brand.storage.googleapis.com/sentry-wordmark-dark-280x84.png" media="(prefers-color-scheme: light), (prefers-color-scheme: no-preference)" />
      <img src="https://sentry-brand.storage.googleapis.com/sentry-wordmark-dark-280x84.png" alt="Sentry" width="280">
    </picture>
  </a>
  <br />
</p>

# Contributing

Thanks for your interest in contributing to `sentry-dart`! This guide explains how we work with external contributions and how to get your environment set up. If you have questions, reach out on [Discord](https://discord.com/invite/sentry).

## Submitting Changes

**TL;DR: Discuss your change in a GitHub issue before opening a pull request. We may close PRs that weren't discussed with a maintainer first.**

Every line we merge is code we maintain long-term for hundreds of thousands of apps, so we want to agree on the problem and the approach before anyone writes code. This saves time for you and for us.

### Before You Start

1. **Find or create an issue.** Search the [issue tracker](https://github.com/getsentry/sentry-dart/issues) first. If nothing fits, open a new issue describing the problem or feature.
2. **Discuss your approach with a maintainer.** Comment on the issue with what you plan to change and wait for a maintainer to respond before you start working.
3. **Check the assignee.** If the issue is already assigned to someone else, coordinate with them in the issue before starting work.

### Making Your Contribution

- Fork the repo and make your changes on a branch.
- Add tests. Non-trivial PRs won't be accepted without them.
- Don't bump version numbers. We do that when we release.
- Open a [draft PR](https://docs.github.com/en/pull-requests/collaborating-with-pull-requests/proposing-changes-to-your-work-with-pull-requests/about-pull-requests#draft-pull-requests) that links the issue (e.g. `Fixes #123`), and mark it ready for review once CI passes.
- Name your PR according to our [commit message format](https://develop.sentry.dev/commit-messages/#commit-message-format).
- Keep PRs focused: one change per PR, no unrelated refactors.

### PR Reviews

One maintainer approval is enough to merge. For some PRs it makes sense to ask specific or
multiple people for review.

Reviewers use the [LOGAF scale](https://develop.sentry.dev/engineering-practices/code-review/#logaf-scale)
to say how important a comment is: `h` (high), `m` (medium), or `l` (low). Comments are requests
for change or questions you need to address, and an approval means the PR can be merged:

1. **Approval without comments.** You can merge right away.
2. **Approval with `m` and `l` comments.** The reviewer trusts you to address them yourself. You
   don't need another approval.
3. **Only comments.** Address all of them and get another review before you merge.
4. **Request changes.** Reserved for something critical, usually with `h` comments. The same
   reviewer must approve before you can merge.

Only the reviewer who left an `h` comment resolves it. You can resolve `m` and `l` comments
yourself once you've addressed them.

AI reviewers, such as Warden and Junior, also leave findings as review threads. Before you resolve
one, reply in the thread with whether the finding is real, a false positive, or partially correct,
and a short reason. We re-read these replies to improve our review skills, so don't resolve an AI
finding without one.

After you address feedback, re-request a review on GitHub. This moves the PR back to waiting for
review, so the reviewer knows it's ready for another look.

### AI Use

You are welcome to use whatever tools you prefer for making a contribution. However, any changes you propose have to be understood, reviewed and tested by you, a human, first, before you submit a pull request with them for the Sentry team to review. If we feel like that didn't happen, we will close the PR outright. For example, we won't review visibly AI-generated PRs from an agent instructed to look for and "fix" open issues in the repo. This aligns with our SDK principle: [every line has an owner](https://develop.sentry.dev/sdk/getting-started/principles/#every-line-has-an-owner).

## Prerequisites

### Required Tools

* **Dart SDK** `>=3.12.0` - Required for all packages
* **Flutter SDK** `>=3.44.0` - Required for `sentry-flutter` and Flutter integrations
* **[fvm](https://fvm.app/)** - For Flutter/Dart version management
* **[melos](https://melos.invertase.dev/)** - For managing the monorepo
* **[jq](https://jqlang.org/)** - For reading the shared toolchain configuration

## Environment Setup

### 1. Install fvm and melos

```bash
dart pub global activate fvm
dart pub global activate melos
```

### 2. Install the Flutter SDK via fvm

```bash
fvm install
```

This reads `.fvmrc` and installs the pinned Flutter version. It also creates a `.fvm/flutter_sdk`
symlink that melos uses to resolve `dart`/`flutter` commands (via `melos.sdkPath` in the root
`pubspec.yaml`).
Formatting, analysis, and binding generation use this development toolchain, including its
bundled Dart SDK for Dart-only packages. Compatibility tests separately cover the minimum
supported and stable/beta SDKs.

To upgrade the development toolchain, update `.fvmrc`, run `fvm install` and `melos bootstrap`,
then [regenerate bindings](#regenerating-native-bindings) and format the repository with that
SDK. Include any resulting formatting changes in the same PR.

### 3. Bootstrap the project

```bash
melos bootstrap
```

The packages form a [pub workspace](https://dart.dev/tools/pub/workspaces): the root `pubspec.yaml`
lists them under `workspace:` and they resolve together into a single lockfile. Bootstrapping
resolves the workspace and configures git hooks for pre-commit checks. A new package needs
`resolution: workspace` in its `pubspec.yaml` and an entry in the root `workspace:` list.

## Project Structure

### Core SDKs

* **[packages/dart](https://github.com/getsentry/sentry-dart/tree/main/packages/dart)** - Core Dart
  SDK (`sentry` package)
* **[packages/flutter](https://github.com/getsentry/sentry-dart/tree/main/packages/flutter)** -
  Flutter SDK (`sentry_flutter` package)

### Integration Packages

Located under `packages/`, we maintain integrations for popular Dart/Flutter libraries:

* **sentry_dio** - HTTP client integration for [dio](https://pub.dev/packages/dio)
* **sentry_logging** - Integration for the [logging](https://pub.dev/packages/logging) package
* **sentry_sqflite** - Integration for [sqflite](https://pub.dev/packages/sqflite) database
* **sentry_drift** - Integration for [drift](https://pub.dev/packages/drift) database
* **sentry_hive** - Integration for [hive](https://pub.dev/packages/hive) database
* **sentry_isar** - Integration for [isar](https://pub.dev/packages/isar) database
* **sentry_file** - Integration for File I/O operations
* **sentry_link** - Integration for GraphQL via [gql_link](https://pub.dev/packages/gql_link)
* **sentry_firebase_remote_config** - Integration
  for [firebase_remote_config](https://pub.dev/packages/firebase_remote_config)

## Platform Support

The Flutter SDK supports the following platforms:

* iOS
* macOS
* Android
* Web
* Linux
* Windows

We test the example app on Windows, macOS, and Linux to ensure cross-platform compatibility. PR and
push CI runs against Flutter `stable`. A nightly run adds `beta`. To run beta on a branch, start the
CI workflow manually.

### Building the macOS example

On macOS, Flutter derives the local SwiftPM package identity from the plugin's directory basename
(`flutter`) rather than its pub name (`sentry_flutter`), so `flutter build macos` from
`packages/flutter/example` fails with:

```
unable to override package 'sentry_flutter' because its identity 'flutter'
doesn't match override's identity (directory name) 'sentry_flutter'
```

Use the helper script (or its melos alias), which temporarily renames the package directory to
`sentry_flutter`, builds, then restores it:

```bash
melos run build:macos-example
# or, forwarding extra flags to `flutter build macos`:
./scripts/build-macos-example.sh --debug
```

This only affects the macOS example build; iOS is unaffected.

## Native SDK Dependencies

The Flutter SDK embeds platform-specific native SDKs:

* **Android**: [sentry-java](https://github.com/getsentry/sentry-java) (via
  Gradle) + [sentry-native](https://github.com/getsentry/sentry-native) for NDK
* **iOS/macOS**: [sentry-cocoa](https://github.com/getsentry/sentry-cocoa) (via SwiftPM)
* **Linux/Windows**: [sentry-native](https://github.com/getsentry/sentry-native) (bundled in
  `packages/flutter/sentry-native/`)
* **Web**: [sentry-javascript](https://github.com/getsentry/sentry-javascript) (loaded via CDN)

## Regenerating Native Bindings

The Flutter SDK calls sentry-java and sentry-native through generated Dart bindings. Don't edit the
generated files by hand; change the generator input and rerun the script. Both scripts use the
Flutter SDK from `.fvmrc`, so run `fvm install` first.

### Android (JNI)

`packages/flutter/lib/src/native/java/binding.dart` is generated by
[jnigen](https://pub.dev/packages/jnigen). The classes it covers are listed in
`packages/flutter/tool/jnigen.dart`. The example app's test-only bindings in
`packages/flutter/example/integration_test/android_test_binding.dart` come from
`packages/flutter/tool/jnigen_test.dart`.

Regenerate after you add or remove a Java class there, or change the `jni`/`jnigen` version:

```bash
./packages/flutter/scripts/generate-jni-bindings.sh
```

The script builds the example APK, so it needs an Android SDK. It also regenerates
`packages/flutter/android/proguard-rules.pro`, and CI fails when those rules are out of sync with
the class list. Commit the bindings and the rules together.

If you bump `jni`/`jnigen` to an incompatible major version, the committed bindings no longer
compile and the APK build fails. See the comment in the script for the workaround.

### Linux and Windows (FFI)

`packages/flutter/lib/src/native/c/binding.dart` is generated by `ffigen` from
`packages/flutter/ffi-native.yaml`, against the `sentry.h` of the sentry-native version in
`packages/flutter/sentry-native/CMakeCache.txt`. To use another sentry-native function, add it to
`functions.include` in `ffi-native.yaml`, then regenerate:

```bash
pwsh packages/flutter/scripts/generate-native-bindings.ps1
```

The script is PowerShell so it also runs on Windows, and it downloads `sentry.h` from GitHub.

### Native SDK Version Bumps

The automated dependency PRs run `update-android.sh` and `update-native.sh`, which regenerate the
bindings for the new version. If you bump sentry-java or sentry-native by hand, run the matching
script above.

## Pre-commit Hooks

After `melos bootstrap`, git is configured to use `.githooks/` for hooks. The pre-commit hook
automatically:

1. **Auto-formats** staged `.dart` files and re-stages them
2. **Runs `dart analyze`** on changed Dart-only packages
3. **Runs `flutter analyze`** on changed Flutter packages

Only packages with staged changes are analyzed — no need to wait for the full monorepo.

## Public API Reports

Each package published to pub.dev has a generated report of its public API in
`packages/<package>/api/<name>.api.json`. Reviewers use the diff of these files to see public API
changes, and CI fails when a report is out of date.

When you change a package's public API, regenerate the reports with the Flutter SDK from `.fvmrc`
and commit them with your change:

```bash
fvm exec ./scripts/update-api.sh
```

The script always regenerates every package in the `pub-dev` target of `.craft.yml`; it takes a
couple of minutes. Reports of packages you didn't affect come out unchanged. A change in `sentry`
can also change an integration's report: the reports record the types in each signature, so
renaming `SentryOptions` changes every integration API that takes or returns one. Commit those too
— they show that the change reaches integration users.

You don't need to regenerate for:

* Changes that don't touch public API, including moving a declaration to another file in `src/`.
  Reports don't record source files.
* Version bumps of the package or its dependencies. Reports don't record versions.

Don't edit the reports by hand. If a merge or rebase conflicts in a report, resolve the conflicts
in the code, then rerun the script instead of merging the report by hand.

The script runs [`dart_apitool`](https://pub.dev/packages/dart_apitool) from `tool/api`, locked by
`tool/api/pubspec.lock`, and needs Dart 3.13 or newer. Use the `.fvmrc` Flutter SDK rather than a
system `dart`.

* **New published package:** add it to the `pub-dev` target in `.craft.yml`, then run the script
  and commit the new report.
* **Upgrading dart_apitool:** change its version in `tool/api/pubspec.yaml`, run
  `dart pub upgrade` in `tool/api`, then run the script. Commit the lockfile and the reports
  together, and call out in the PR that report changes come from the tool, not the API.

## Branch Naming

Use the format `git-username/type/short-description` for branch names.

* `git-username` should match your Git username or GitHub handle.
* `type` should be a conventional change type according to [conventional commits](https://www.conventionalcommits.org/) such as `feat`, `fix`, `docs`, `test`, or `chore`.
* `short-description` should be lowercase, hyphen-separated, and describe the change.

For example: `octocat/feat/add-http-timeout`.

## Changelog

Changelogs are generated automatically during the release process using
[craft](https://github.com/getsentry/craft). The policy is defined in
[`.github/release.yml`](.github/release.yml).

PR titles must follow [Conventional Commits](https://www.conventionalcommits.org/) format (e.g.,
`feat(scope): Add feature`, `fix: Handle null`) since craft uses them to categorize entries and
determine the semver bump. No manual changelog entries are needed. A changelog preview is posted on
each PR so you can verify how the entry will look before merging.

If a PR should be excluded from the changelog, apply the `skip-changelog` label.

If a PR should notify a linked issue after release, use a GitHub closing keyword in the PR
description, such as `Fixes #123`, `Closes #123`, or `Resolves #123`. Release notification
automation only comments on issues GitHub recognizes as closed by the released PR; mentioning an
issue without a closing keyword is not enough.

### Custom Changelog Entries from PR Descriptions

By default, the changelog entry for a PR is generated from its title. However, PR authors can
override this by adding a "Changelog Entry" section to the PR description. This allows for more
detailed, user-facing changelog entries without cluttering the PR title.

Add a markdown heading (level 2 or 3) titled "Changelog Entry" to your PR description, followed by
the desired changelog text:

```markdown
### Description

Add `foo` function, and add unit tests to thoroughly check all edge cases.

### Motivation & Context

Closes #123

### Changelog Entry

Add a new function called `foo` which prints "Hello, world!"
```

The text under "Changelog Entry" will be used verbatim in the changelog instead of the PR title. If
no such section is present, the PR title is used as usual.

### PR Title Scope

Set the scope to the product or integration the change affects, so readers can find the
changes relevant to them. Craft uses the scope to group changelog entries:

```text
fix(replay): Resume iOS capture after a missing frame
```

Pick the scope from the lists below. Reuse an existing scope instead of inventing a variant, such
as `log` for `logs` or `app-start` for `tracing`. The scope names a product, not the type of change
or a platform: the type already says whether it is a fix or a feature, and a platform goes in the
subject, as in `fix(replay): Prevent crash on iOS`. Don't use scopes like `ios`, `android`, `web`,
`native`, or `jni`.

Products, for changes to a feature that can span several packages:

| Scope | Covers |
|---|---|
| `replay` | Session Replay, including masking and screenshots |
| `tracing` | Transactions, spans, trace propagation, app start, TTID and TTFD, frames tracking, and navigation and user interaction tracing |
| `profiling` | Profiling |
| `logs` | `Sentry.logger` and log forwarding |
| `metrics` | `Sentry.metrics` |
| `feedback` | `Sentry.captureFeedback` and `SentryFeedbackForm` |
| `feature-flags` | `addFeatureFlag` and the feature flag buffer |

Integrations, for changes to one integration package. Use the package name without the `sentry_`
prefix:

| Scope | Package |
|---|---|
| `dio` | `sentry_dio` |
| `drift` | `sentry_drift` |
| `file` | `sentry_file` |
| `firebase_remote_config` | `sentry_firebase_remote_config` |
| `grpc` | `sentry_grpc` |
| `hive` | `sentry_hive` |
| `isar` | `sentry_isar` |
| `link` | `sentry_link` |
| `logging` | `sentry_logging` |
| `sqflite` | `sentry_sqflite` |
| `supabase` | `sentry_supabase` |
| `webview_flutter` | `sentry_webview_flutter` |

When none of these fits, use:

- `flutter` for a change that only affects Flutter apps
- `dart` for a change to the core workings of the SDK that affects every platform

These lists apply to user-facing changes. Internal changes such as `ci`, `chore`, or `test` can use
any scope.

## Code Style

We follow [Effective Dart](https://dart.dev/effective-dart) conventions.
