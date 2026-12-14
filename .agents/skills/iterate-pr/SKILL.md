---
name: iterate-pr
description: Iterate on a sentry-dart PR until actionable CI passes and high/medium review feedback is addressed. Use for PR CI failures, red checks, review feedback, or "get this PR green" loops. Uses the gh CLI directly and keeps fixes local - never commits, pushes, replies to reviewers, resolves threads, marks ready, or merges without explicit authorization.
---

Get a PR to green: diagnose CI failures, address review feedback, verify fixes locally. Repository rules come from `AGENTS.md`; this skill adds the loop.

## Authorization

Fixes stay **local by default**. Each of these needs the user's explicit go-ahead in this session — asking once does not cover the others:

- commit (use the `commit` skill) or push
- reply to a reviewer or bot comment
- resolve a review thread
- mark the PR ready for review, request reviewers, or merge

When a step needs one of these, stop, summarize the local diff and what you would do, and ask.

## 1. Identify the PR

```bash
gh pr view --json number,url,headRefName,baseRefName,isDraft,reviewDecision,mergeStateStatus
```

Stop if there is no PR, the local branch isn't `headRefName`, or the branch needs a rebase. Leave a draft as a draft.

## 2. Check CI

```bash
gh pr checks <number> --json name,state,bucket,workflow,link
```

| State | Action |
|-------|--------|
| any `fail` | diagnose (step 3) |
| only `pending` actionable checks | wait, re-run `gh pr checks` every ~30s, and read feedback meanwhile |
| only human gates pending (approval, CODEOWNERS) | stop and report |
| no checks registered | stop and report |
| all actionable checks `pass` | read feedback once more (step 4) |

Codecov and informational bots are not blockers. Don't wait on approval or draft status.

## 3. Diagnose failures

For each failed check:

1. Get the run id from `link`, then read the log: `gh run view <run-id> --log-failed`.
2. Trace from the assertion, exception, or lint rule to the source. State the cause before editing: "fails because X, affected by Y".
3. Rule out known CI-only causes first — the `dart format` version footgun and unpinned `pana` in `AGENTS.md`.
4. Search for the same pattern elsewhere and fix the root cause, not the symptom. Use `diagnosing-bugs` for flakes and hangs; add a reproducing test per `test-guidelines`.
5. If the failure is infrastructure or unrelated to the PR, report it instead of patching around it.

## 4. Handle review feedback

```bash
gh api repos/{owner}/{repo}/pulls/<number>/comments --paginate
gh api repos/{owner}/{repo}/pulls/<number>/reviews --paginate
gh pr view <number> --json comments
```

Skip resolved, outdated, and purely informational comments. Classify the rest:

| Priority | Action |
|----------|--------|
| high — bugs, crashes, security, broken contract | fix |
| medium — correctness, missing tests, convention violations | fix |
| low — nits, style, naming | list them and ask which to address |

For review bots (Warden, Seer, Cursor, CodeQL), fix real issues and draft a short false-positive explanation for the rest. Check bot findings against `.agents/skills/review/references/known-false-positives.md`. Draft any reply text for the user; don't post it.

## 5. Verify locally

Before reporting a fix as done, run the narrowest check that proves it, using the file-scoped commands in `AGENTS.md`:

- test failure → rerun that test
- analyze/format failure → rerun the checker with the SDK CI uses for that package
- code change → rerun the covering tests

If it still fails locally, keep fixing. After two failed attempts at the same failure, stop and ask.

## 6. Hand off

Report: what failed and why, the local fix and how it was verified, feedback addressed or skipped, and draft replies. Then ask whether to commit and push. After an authorized push, restart from step 2.

## Exit

| Exit | When |
|------|------|
| Done | actionable CI passes and no open high/medium feedback |
| Ask | an action needs authorization; low-priority choice; same failure twice; unclear feedback |
| Stop | no PR; needs rebase; no checks; only human gates or infrastructure failures remain |
