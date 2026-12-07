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
- Open a PR that links the issue (e.g. `Fixes #123`)
- Name your PR according to our [commit message format](https://develop.sentry.dev/commit-messages/#commit-message-format).
- Keep PRs focused: one change per PR, no unrelated refactors.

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
symlink that melos uses to resolve `dart`/`flutter` commands (via `sdkPath` in `melos.yaml`).
Formatting, analysis, and binding generation use this development toolchain, including its
bundled Dart SDK for Dart-only packages. Compatibility tests separately cover the minimum
supported and stable/beta SDKs.

To upgrade the development toolchain, update `.fvmrc`, run `fvm install` and `melos bootstrap`,
then regenerate bindings and format the repository with that SDK. Include any resulting
formatting changes in the same PR.

### 3. Bootstrap the project

```bash
melos bootstrap
```

This resolves all package dependencies and configures git hooks for pre-commit checks.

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

We test the example app on Windows, macOS, and Linux to ensure cross-platform compatibility. CI runs
against Flutter `stable` and `beta` channels.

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

Pick the scope that tells a reader which part of the SDK changed, in this order:

1. **Product area** — the feature the change affects, such as `replay`, `tracing`, `logs`,
   `metrics`, `feedback`, or `profiling`.
2. **Integration package** — if no product area fits, the package name without the `sentry_`
   prefix, such as `dio`, `sqflite`, `drift`, or `firebase_remote_config`.
3. **Core SDK** — only if neither fits, `dart` or `flutter`.

For example, `fix(replay): Mask text in dialogs` is better than `fix(flutter): Mask text in
dialogs`, and `fix(dio): Capture request body on retry` is right when no product area fits. Put a
platform in the subject, not the scope: `fix(replay): Prevent crash on iOS`.

## Code Style

We follow [Effective Dart](https://dart.dev/effective-dart) conventions.
