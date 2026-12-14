---
name: commit
description: Create or draft commits for this repository. Use when asked to commit changes, write or fix a commit message, or split work into commits. Enforces the AGENTS.md commit rules - Conventional Commits, 50/72 line limits, no AI attribution, no CHANGELOG.md edits - and never commits or pushes without explicit user authorization.
---

Commit work the way `AGENTS.md` (`## Commits`, `## Conventions`) requires. `AGENTS.md` is the source of truth; if this skill and it disagree, follow `AGENTS.md`.

## Authorization

**Never commit or push unless the user explicitly asked for it in this session.** Drafting a message is fine; running `git commit` or `git push` is not, until the user says so. Authorization to commit is not authorization to push; ask separately.

## Before committing

1. `git branch --show-current` — if on `main`, stop and create a `<type>/<short-description>` branch first unless the user explicitly asked to commit to `main`.
2. `git status` and `git diff --staged` — stage only the files for this change. Stage explicit paths, never `git add -A` or `git add .`.
3. Never stage `CHANGELOG.md`. If it changed, leave it unstaged and tell the user — entries come from the PR title (see `CONTRIBUTING.md#changelog`).
4. One coherent, reviewable change per commit. Renames go through `git mv`.

## Message

```text
<type>(<scope>): <Subject>

<optional body>

<optional footers>
```

- **Type** — a type from [`.github/release.yml`](../../../.github/release.yml), which also maps it to a changelog category. Add `!` before `:` for a breaking change.
- **Scope** — optional; pick from `CONTRIBUTING.md#pr-title-scope`, don't invent one.
- **Subject** — imperative, capitalized, no trailing period, **at most 50 characters** for the whole first line.
- **Body** — wrap at **72 characters**. Explain what changed and why, not how.
- **Footers** — `Fixes #123` / `Refs #123` / `BREAKING CHANGE: <impact>`.
- **No AI attribution** — no `Co-Authored-By` for an agent, no "Generated with" footer, no agent branding, even if a tool default adds one.
- No customer names, emails, secrets, or PII.

## Creating the commit

Use one `-m` per paragraph; never open an editor or embed literal `\n`:

```bash
git commit -m "fix(replay): Resume capture after missing frame" \
  -m "The recorder stopped when a frame was dropped. Skip it instead." \
  -m "Fixes #1234"
```

If `.githooks/pre-commit` reformats files and fails, review the diff before re-staging (see the format footgun in `AGENTS.md`).
