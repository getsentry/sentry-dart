import assert from 'node:assert/strict';
import { mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { after, test } from 'node:test';

import { defaultOwners, reportNightlyFailure, TITLE } from './report-nightly-failure.ts';

const dir = mkdtempSync(join(tmpdir(), 'nightly-'));
after(() => rmSync(dir, { recursive: true, force: true }));
const codeownersPath = join(dir, 'CODEOWNERS');
writeFileSync(codeownersPath, '# Owners\n*       @buenaflor @denrase\n/packages/dio/ @someone\n');

const context = { repo: { owner: 'getsentry', repo: 'sentry-dart' }, serverUrl: 'https://github.com', runId: 42 };
const body = 'Nightly CI failed: https://github.com/getsentry/sentry-dart/actions/runs/42';

function fakeGitHub(issues: { number: number; title: string; pull_request?: unknown }[]) {
  const calls: [string, unknown][] = [];
  const github = {
    rest: {
      issues: {
        listForRepo: async (params: unknown) => {
          calls.push(['listForRepo', params]);
          return { data: issues };
        },
        create: async (params: unknown) => calls.push(['create', params]),
        createComment: async (params: unknown) => calls.push(['createComment', params]),
      },
    },
  };
  return { github, calls };
}

test('opens an issue for the first failure', async () => {
  const { github, calls } = fakeGitHub([{ number: 1, title: 'Unrelated' }, { number: 2, title: TITLE, pull_request: {} }]);
  await reportNightlyFailure({ github, context, codeownersPath });
  assert.deepEqual(calls, [
    ['listForRepo', { ...context.repo, state: 'open', creator: 'github-actions[bot]', per_page: 100 }],
    ['create', { ...context.repo, title: TITLE, body: `${body}\n\ncc @buenaflor @denrase` }],
  ]);
});

test('comments on the open issue for a repeated failure', async () => {
  const { github, calls } = fakeGitHub([{ number: 7, title: TITLE }]);
  await reportNightlyFailure({ github, context, codeownersPath });
  assert.deepEqual(calls.at(-1), ['createComment', { ...context.repo, issue_number: 7, body }]);
  assert.equal(calls.length, 2);
});

test('lets API errors fail the job', async () => {
  const { github } = fakeGitHub([]);
  github.rest.issues.create = async () => {
    throw new Error('forbidden');
  };
  await assert.rejects(reportNightlyFailure({ github, context, codeownersPath }), /forbidden/);
});

test('reads the owners of the default CODEOWNERS rule', () => {
  assert.deepEqual(defaultOwners('# comment\n*  @a  @b\n/docs/ @c\n'), ['@a', '@b']);
  assert.deepEqual(defaultOwners('/docs/ @c\n'), []);
});
