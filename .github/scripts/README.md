# SDK CI selection

The **Detect File Changes** job prints the selected jobs, Flutter targets,
analysis rows and SDK channels in its run summary.

| Event | Coverage |
| --- | --- |
| Pull request | Stable checks selected from the complete PR diff, plus applicable minimum versions |
| Push to `main` or `release/**` | Full stable SDK matrix, including minimum versions and compatibility checks |
| Nightly at 03:23 UTC | Full stable matrix plus available beta jobs |
| Manual **CI** run | Full stable and beta checks plus Android and iOS size builds |

To run full CI on a branch, choose **Actions → CI → Run workflow** and select
the branch. GitHub lists this option once the workflow is on the default branch.

## Choosing PR checks

- Package tests and static analysis have separate inputs. Unit test edits
  select the owner. Implementation edits also select analysis for consumers.
  A nested example is analyzed by its parent package.
- An integration used by the Flutter example doesn't select Flutter SDK
  tests. Dio and Logging still select the minimum-version app. WebView
  selects device tests because its integration tests live in the example.
- Flutter SDK tests and example builds share runners when their targets
  overlap. A Flutter unit test edit doesn't build the app. An example edit
  doesn't select SDK tests. Example widget tests run on the VM and in Chrome.
- Microbenchmark edits select the benchmark app’s own analysis row. Android
  plugin unit test edits run Gradle. iOS RunnerTests edits use the iOS
  simulator in the integration workflow. Test-only edits skip release builds,
  size analysis and the full device suite.
- When production edits are confined to Dart files in `packages/dart/lib/src/`,
  CI runs core tests, all consumer analysis, Flutter Linux, JS and Wasm tests,
  minimum builds, device integration, Dart E2E and mobile size checks. It uses
  the same targets for every import and file name. Core entry points, public
  API reports, manifests and shared infrastructure keep broader coverage.
- PR size analysis measures production Dart and Flutter SDK inputs, example
  build inputs and size tooling. Mobile platform edits select the relevant
  platform. The standalone size workflow measures all package changes on
  `main`, including integrations.

The **CI preview** job checks that every selected job in its list passed and
every omitted job in that list skipped. Integration, E2E, pana and size results
are reported separately. The required **analyze / analyze** check verifies
change detection, the selected analysis rows and API reports.

## Testing changes

From the repository root with Node 24, run

```sh
npm ci --ignore-scripts --prefix .github/scripts
node --test .github/scripts/*.test.ts
```

Add a detector test for each routing change. Include a mixed PR when one
change could expand or suppress another change's checks.
