# Review rules for sentry-dart

The `sdk-pr-review` skill reads this file. It names the rules of this repo, the light pass, and what to skip.

Change a rule when the review gets it wrong two times for the same reason. Add a rule only for a real miss or a repeated human comment.

## Rules in the `review` skill

The rules of this repo live in `.agents/skills/review/SKILL.md`, so Warden and this review use one source. Apply every bullet under its `## Rules` heading: Host-app safety, Async, isolates, and lifecycle, Memory and payload bounds, Native interop, Public API surface, Telemetry conventions, and Test coverage of new behavior. In a proof marker, cite them as `<!-- proof: rule .agents/skills/review/SKILL.md / <section> -->`.

Its other sections are written for Warden's per-file run. Do not follow them here: its "Do not report" list, "How to work", "Severity", and "Output". This review uses the steps, gate, and severity of `sdk-pr-review/SKILL.md`, and generic bugs are in scope.

`sdk-rules.md` says to flag a public API break without a deprecation. In this repo a break is intentional, so not a finding, when the PR title has `!`, the body has `BREAKING CHANGE`, or the base is a major-version branch.

## Code and test guidelines

Read `.agents/skills/code-guidelines/SKILL.md` and `.agents/skills/test-guidelines/SKILL.md`. Each rule in them is a check on the changed code and tests, with these exceptions:

- Skip the steps that describe how to work, such as "Test-First Loop". A review cannot check them.
- Test naming and layout are for the light pass, not `m`: the "File Structure", "Test Naming", and "Depth Rules" sections, and `getSut()` vs a fixture field.
- A test rule that can hide a bug, such as one under "Assertions" or "Async", is a Rule finding at `m`, not a Test finding: a test that fails without the change can still be flaky or wrong.

## Known false positives

Read `.agents/skills/review/references/known-false-positives.md` before step 4. Drop a candidate that matches an entry while the entry's **Valid while:** condition holds, and follow that file for stale entries.

## Rules in `AGENTS.md`

These sections of the root `AGENTS.md` are checks: the "Public API reports" and "NEVER edit `CHANGELOG.md`" bullets of "Conventions", and "Title scope" under "Pull Requests". The other sections are for authors only.

## Light pass

At most 3 findings, each `l` and optional, each with proof:

- A test naming or layout rule from `test-guidelines` (see "Code and test guidelines").
- A smell from `.agents/skills/review/references/smell-baseline.md`, only where neither guideline covers the code. Name it as a possible smell, such as "possible Feature Envy", and give the lines that show it.

## Skip

- What `dart format`, `dart analyze`, the lints, and CI enforce. That includes the PR title format, the api.json report check, and the ProGuard keep block, which CI keeps in sync with `tool/jnigen.dart`.
- Security issues and GitHub Actions security. Other review bots check them.
- Generated files: `lib/src/native/java/binding.dart`, `lib/src/native/c/binding.dart`, `packages/*/api/*.api.json`, and lockfiles. A hand edit to a generated file is still a finding.
- Markdown files, except the review files that step 2 reads.
