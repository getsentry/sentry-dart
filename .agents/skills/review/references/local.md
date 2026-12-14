# Local review

Read this when you review a branch, a PR, or work in progress yourself, not as Warden. Locally you
see the whole diff, so review it on three axes:

- **Standards**: does the diff follow this repo's documented standards?
- **Spec**: does it do what the originating issue or PR asked for?
- **Correctness**: will it work, and is it safe?

Run the axes as **parallel sub-agents** so none pollutes another's context, then aggregate. Report
them side by side, and **never rerank across axes**. Keeping them separate is the whole point (see
*Why separate axes*).

Locally, no org `code-review` or `security-review` runs alongside you, so these limits in
`SKILL.md` change:

- Generic correctness bugs are in scope. The Correctness axis covers them.
- Naming, layout, and test naming or structure are in scope. The Standards axis covers them.
- `low` severity is allowed, for the findings the briefs below mark as `low`.
- The reporting bar in step 5 of **How to work** (a concrete customer-facing failure) applies only
  to the Correctness axis. Standards reports convention breaks, test-convention breaks, and
  unnecessary complexity, and Spec reports scope creep, without one.
- The `api.json` report checks in the Standards brief are local-only, because Warden does not see
  the report diffs.

This is *not* a debugger: when a bug is already known and reproducing, use `diagnosing-bugs`
instead. For depth, invoke `security-review` or `span-convention-review`.

## 1. Pin the base

Use whatever base the user named: a commit, branch, tag, or `HEAD~N`. If they named none, default
to the merge-base with the default branch (`git merge-base HEAD origin/main`). Capture once:

- `git diff <base>...HEAD` (three-dot, so it compares against the merge-base)
- `git log <base>..HEAD --oneline`

Confirm the ref resolves (`git rev-parse <base>`) and the diff is non-empty. A bad ref or empty diff
fails **here**, not inside parallel sub-agents.

## 2. Identify the spec source

Look for the originating spec, in order:

1. Linear issue references in commit messages or the PR (fetch the issue via the Linear tools).
2. The PR description (motivation / what it does).
3. A path the user passed.

If none is found, ask. If there genuinely is no spec, the Spec sub-agent skips and reports "no spec
available".

A PR title with `!` or a body with `BREAKING CHANGE` declares an intentional breaking change. Pass
that to the Standards sub-agent.

## 3. Spawn the sub-agents in parallel

Send one message with three `Agent` tool calls (general-purpose subagent for each). Give each the
diff command, the commit list, the path to `../SKILL.md`, the **Before you report** rules below,
and its brief.

**Before you report** (applies to every axis):

> - Follow steps 2 and 4 of **How to work** in `.agents/skills/review/SKILL.md`: known false
>   positives, and verifying external API claims against pinned versions.
> - Report only what this diff introduces. Skip code that already exists on the base, including
>   code that a merge PR or a dependency bump only carries.
> - Before you report missing tests, search `test/` and `example/integration_test/`.
> - Within your axis, report each root cause once, at its main location. List the other locations
>   inside that finding.

**Standards sub-agent:**

> Read `.agents/skills/code-guidelines/SKILL.md` and `.agents/skills/test-guidelines/SKILL.md`, then
> review the diff against them.
> **Top priority: public API surface.** Apply the **Public API surface** rules in
> `.agents/skills/review/SKILL.md`, and use the diff of `packages/*/api/*.api.json` as the list of
> public API changes. Classify each declaration in the report diff as added / removed /
> signature-changed, and check `src/` changes for behavior changes to public declarations, which
> the reports don't show. If the diff changes public declarations but no report, the reports are
> stale (CI will fail); ask the author to run `scripts/update-api.sh`. The reports don't reliably
> reflect `@internal`. They leave out `@internal` classes, constructors, methods, fields and
> typedefs, but still list `@internal` getters, setters and parameters without marking them. An
> `@internal` class that public API references is listed too, with empty `entryPoints`. Don't treat
> a report change to an `@internal` getter, setter, parameter or referenced class as a user-facing
> API change, but do flag a new `missingEntryPoints` entry: public API now exposes a type users
> can't import. Flag every removal or incompatible change as a **breaking change** (semver-major)
> that needs a deprecation path. If the PR declares an intentional breaking change, don't flag a
> missing deprecation path, but still list the breaking symbols.
> Then report, per file/hunk, every place the diff violates a documented standard, and cite the
> rule. For areas the docs don't cover, including unnecessary complexity, apply the smell baseline
> in `.agents/skills/review/references/smell-baseline.md` as judgement calls. Distinguish hard
> violations from judgement calls; a documented standard overrides the baseline. Skip anything
> `dart analyze` / `dart format` / lints enforce.
> Severity: test **naming and layout** rules are `low`. These are sentence-style names, group depth,
> a single top-level group, and `getSut()` vs a fixture field. Test rules that can hide a bug are
> `medium`. Under 400 words.

**Spec sub-agent** (skip and note if no spec):

> Report: (a) requirements the spec asked for that are missing or partial; (b) behavior in the diff
> that wasn't asked for (scope creep); (c) requirements that look implemented but wrong. Quote the
> spec line for each finding. Skip prerequisites or follow-ups that the spec already names, e.g.
> "requires Cocoa release X" or "follow-up PR". Under 400 words.

**Correctness sub-agent:**

> Apply every rule in `.agents/skills/review/SKILL.md` except **Public API surface**, which
> Standards owns, with the reporting bar in step 5 of **How to work**. Also find generic runtime
> bugs the diff introduces: null and empty edge cases, swallowed errors, `late` used before init,
> races and TOCTOU, and logic errors. Not style, which Standards owns.
> For each finding give file:line, a one-line severity (critical/high/medium/low), why it's real (not
> already handled, no covering test), and a concrete fix. Skip anything the analyzer or existing
> tests already catch. Under 400 words.

## 4. Aggregate

Present the reports under `## Standards`, `## Spec`, and `## Correctness` headings, verbatim or
lightly cleaned. Do **not** merge or rerank findings across axes.

End with a one-line summary per axis: total findings, and the worst issue *within that axis*. Don't
pick a single winner across axes; that's the reranking the separation exists to prevent.

## Why separate axes

A change can pass on one axis and fail on another, and a merged list lets one mask the others:

- Follows every standard but implements the wrong thing → **Standards pass, Spec fail.**
- Does what the issue asked but breaks conventions → **Spec pass, Standards fail.**
- Clean and on-spec but leaks a native ref or drops a `sendDefaultPii` check → **Standards & Spec
  pass, Correctness fail.**

Reporting them separately stops any one axis from hiding another.
