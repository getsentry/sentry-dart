---
name: review
description: Three-axis review of the branch diff — Standards (this repo's documented standards + public API surface), Spec (the originating Linear issue / PR), and Correctness (runtime bugs + the SDK threat model — PII, native leaks, buffers, serialization, concurrency). Runs the axes as parallel sub-agents and reports them side by side. Use when reviewing a branch, a PR, or work-in-progress changes before opening or merging, or "review since X".
---

Review the diff between `HEAD` and a base, on three axes:

- **Standards** — does the diff conform to this repo's documented standards?
- **Spec** — does it faithfully implement the originating issue / PR?
- **Correctness** — will it actually work, and is it safe?

Run the axes as **parallel sub-agents** so none pollutes another's context, then aggregate. Report them side by side, and **never rerank across axes** — keeping them separate is the whole point (see *Why separate axes*).

This is the local pass you run on a branch or PR. On PRs, Warden runs `dart-sdk-review` instead. It complements `security-review` (deeper security audit) and `span-convention-review` (tracing-span conventions) — invoke those for depth. It is *not* a debugger: when a bug is already known and reproducing, use `diagnosing-bugs` instead.

## 1. Pin the base

Use whatever base the user named — a commit, branch, tag, or `HEAD~N`. If they named none, default to the merge-base with the default branch (`git merge-base HEAD origin/main`). Capture once:

- `git diff <base>...HEAD` (three-dot, so it compares against the merge-base)
- `git log <base>..HEAD --oneline`

Confirm the ref resolves (`git rev-parse <base>`) and the diff is non-empty. A bad ref or empty diff fails **here** — not inside parallel sub-agents.

## 2. Identify the spec source

Look for the originating spec, in order:

1. Linear issue references in commit messages or the PR (fetch the issue via the Linear tools).
2. The PR description (motivation / what it does).
3. A path the user passed.

If none is found, ask. If there genuinely is no spec, the Spec sub-agent skips and reports "no spec available".

A PR title with `!` or a body with `BREAKING CHANGE` declares an intentional breaking change. Pass that to the Standards sub-agent.

## 3. Spawn the sub-agents in parallel

Send one message with three `Agent` tool calls (general-purpose subagent for each). Give each the diff command, the commit list, the **Before you report** rules below, and its brief.

**Before you report** (applies to every axis):

> - Read `.agents/skills/review/references/known-false-positives.md`. Drop a finding that matches an entry, unless the entry's **Valid while:** condition no longer holds. In that case verify the claim again, and if it's true, report it and say the entry is stale.
> - If the diff moves a value so that a **Valid while:** condition no longer holds, report one `medium` finding on that line. A JS SDK bump from `11.x` to `12.0.0` is an example. List the entries that depend on the value, and ask the author to verify them against the new version. They should then update each condition or delete the entry. If the new value still satisfies every condition (e.g. `11.12.0` → `11.13.0`), don't report anything.
> - Report only what this diff introduces. Skip code that already exists on the base, including code that a merge PR or a dependency bump only carries.
> - Verify a claim about an external API or behavior against the pinned version before you report it. This covers claims that a Dart, Flutter, `package:jni`, JS SDK, Cocoa, CMake, or GitHub Action API or release exists or behaves a certain way. Pinned versions live in `pubspec.yaml`, `Package.swift`, the bundled JS SDK version, and the SDK source. If you can't verify it, drop it. Don't report it from memory. For a dependency bump, verify only the APIs that this repo's code calls, against the release notes for the bumped version range. Don't explore the new release beyond them.
> - Before you report missing tests, search `test/` and `example/integration_test/`.
> - Within your axis, report each root cause once, at its main location. List the other locations inside that finding.

**Standards sub-agent:**

> Read `.agents/skills/code-guidelines/SKILL.md` and `.agents/skills/test-guidelines/SKILL.md`, then review the diff against them.
> **Top priority — public API surface:** use the diff of `packages/*/api/*.api.json` as the list of public API changes. Barrel files re-export whole `src/` files, so a changed `src/` file can change public API without touching a barrel. Classify each declaration in the report diff as added / removed / signature-changed, and check `src/` changes for behavior changes to public declarations, which the reports don't show. If the diff changes public declarations but no report, the reports are stale — CI will fail; ask the author to run `scripts/update-api.sh`. The reports don't reliably reflect `@internal`. They leave out `@internal` classes, constructors, methods, fields and typedefs, but still list `@internal` getters, setters and parameters without marking them. An `@internal` class that public API references is listed too, with empty `entryPoints`. Check `@internal` in the source: review new `@internal` members in the code, don't treat a report change to an `@internal` getter, setter, parameter or referenced class as a user-facing API change (but do flag a new `missingEntryPoints` entry: it means public API now exposes a type users can't import), and treat adding `@internal` to existing API as a removal. Flag every removal or incompatible change as a **breaking change** (semver-major) and check it carries a deprecation path (per code-guidelines).
> If the PR declares an intentional breaking change, don't flag a missing deprecation path. Still list the breaking symbols.
> Then report, per file/hunk, every place the diff violates a documented standard — cite the rule. For areas the docs don't cover, apply the smell baseline in `.agents/skills/review/references/smell-baseline.md` as judgement calls. Distinguish hard violations from judgement calls; a documented standard overrides the baseline. Skip anything `dart analyze` / `dart format` / lints enforce.
> Severity: test **naming and layout** rules are `low`. These are sentence-style names, group depth, a single top-level group, and `getSut()` vs a fixture field. Test rules that can hide a bug are `medium`. These are tautological assertions against a production constant, real-clock waits, leaked timers, and assertions that can no-op. Under 400 words.

**Spec sub-agent** (skip and note if no spec):

> Report: (a) requirements the spec asked for that are missing or partial; (b) behavior in the diff that wasn't asked for (scope creep); (c) requirements that look implemented but wrong. Quote the spec line for each finding. Skip prerequisites or follow-ups that the spec already names, e.g. "requires Cocoa release X" or "follow-up PR". Under 400 words.

**Correctness sub-agent:**

> Find bugs and unsafe code the diff introduces — not style, which Standards owns. Check, per file/hunk:
> - **Runtime bugs** — errors lost in `unawaited(...)` fire-and-forget futures (the `unawaited_futures` lint already flags a missing `await`), uncancelled stream subscriptions, `late` used before init, null/empty edge cases, swallowed errors, missing cleanup in `close()` / `dispose()`, races / TOCTOU.
> - **SDK threat model** — PII collected without gating on `options.sendDefaultPii`; sensitive data leaking into breadcrumbs, logs, or event payloads; native memory not released (JNI local refs, `malloc`) or a native exception that could crash the host app; unbounded buffers / queues / caches (memory growth); serialization correctness (`toJson`/`fromJson` round-trip, null handling); isolate / thread safety; rate-limiter or retry correctness.
> For each finding give file:line, a one-line severity (critical/high/medium/low), why it's real (not already handled, no covering test), and a concrete fix. Skip anything the analyzer or existing tests already catch. Under 400 words.

## 4. Aggregate

Present the reports under `## Standards`, `## Spec`, and `## Correctness` headings, verbatim or lightly cleaned. Do **not** merge or rerank findings across axes.

End with a one-line summary per axis: total findings, and the worst issue *within that axis*. Don't pick a single winner across axes — that's the reranking the separation exists to prevent.

## Why separate axes

A change can pass on one axis and fail on another, and a merged list lets one mask the others:

- Follows every standard but implements the wrong thing → **Standards pass, Spec fail.**
- Does what the issue asked but breaks conventions → **Spec pass, Standards fail.**
- Clean and on-spec but leaks a native ref or drops a `sendDefaultPii` check → **Standards & Spec pass, Correctness fail.**

Reporting them separately stops any one axis from hiding another.
