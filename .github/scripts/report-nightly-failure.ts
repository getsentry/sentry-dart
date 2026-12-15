interface Repo {
  owner: string;
  repo: string;
}

interface GitHub {
  rest: {
    issues: {
      listForRepo(params: Repo & { state: 'open'; creator: string; per_page: number }): Promise<{
        data: { number: number; title: string; pull_request?: unknown }[];
      }>;
      create(params: Repo & { title: string; body: string }): Promise<unknown>;
      createComment(params: Repo & { issue_number: number; body: string }): Promise<unknown>;
    };
  };
}

interface Context {
  repo: Repo;
  serverUrl: string;
  runId: number;
}

export const TITLE = 'Nightly CI failed';

// Keeps one open issue per failure streak, so a beta regression that lasts
// for days adds comments instead of new issues.
export async function reportNightlyFailure({ github, context }: { github: GitHub; context: Context }) {
  const { repo } = context;
  const body = `Nightly CI failed: ${context.serverUrl}/${repo.owner}/${repo.repo}/actions/runs/${context.runId}`;
  const { data } = await github.rest.issues.listForRepo({
    ...repo, state: 'open', creator: 'github-actions[bot]', per_page: 100,
  });
  const open = data.find(issue => !issue.pull_request && issue.title === TITLE);
  if (open) await github.rest.issues.createComment({ ...repo, issue_number: open.number, body });
  else await github.rest.issues.create({ ...repo, title: TITLE, body });
}
