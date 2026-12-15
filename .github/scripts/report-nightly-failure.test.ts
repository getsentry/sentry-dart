import assert from 'node:assert/strict';
import { test } from 'node:test';

import { reportNightlyFailure, TITLE } from './report-nightly-failure.ts';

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
  await reportNightlyFailure({ github, context });
  assert.deepEqual(calls, [
    ['listForRepo', { ...context.repo, state: 'open', creator: 'github-actions[bot]', per_page: 100 }],
    ['create', { ...context.repo, title: TITLE, body }],
  ]);
});

test('comments on the open issue for a repeated failure', async () => {
  const { github, calls } = fakeGitHub([{ number: 7, title: TITLE }]);
  await reportNightlyFailure({ github, context });
  assert.deepEqual(calls.at(-1), ['createComment', { ...context.repo, issue_number: 7, body }]);
  assert.equal(calls.length, 2);
});

test('lets API errors fail the job', async () => {
  const { github } = fakeGitHub([]);
  github.rest.issues.create = async () => {
    throw new Error('forbidden');
  };
  await assert.rejects(reportNightlyFailure({ github, context }), /forbidden/);
});
