# Hosted CI

The CI workflow builds HostedTests once and enumerates the compiled test target.
The same run's product artifact carries the inventory, lane plan, app, and
XCTest run file. A main-branch cache can supply the built product when its
exact input key and recorded build recipe match. A partial match feeds
incremental compilation. Each test job verifies the artifact's commit,
architecture, and Xcode version before running tests. All app hosts on a runner
execute sequentially.

The full plan assigns every automatic hosted test to one lane. It preserves
the separate hosts for terminal, UI Studio, workspace and Keychain checks. The
runner records structured `.xcresult` bundles for every `xcodebuild` invocation
and verifies every planned XCTest ID and Keychain phase against `xcresulttool`
output (avoiding text-log interleaving with stderr). Reports list
environment-gated skips. The dedicated Copilot Cockpit Checks workflow owns
packaged runtime integration. Manual provider and native QA classes use their
existing live suites and prerequisites.

All three `pure-tests` shards (including `architecture-lint`) run on Linux
(`ubuntu-24.04-arm`), using a pure-Python OpenStep plist parser fallback when
`plutil` is absent. `build` runs `MarkViewCoreTests` in parallel and disables
Xcode index-store generation on CI. `backdrop-tests` reuses its exact cached
product via `test-without-building` when the inputs and build recipe match.

Ordinary PR and main CI can defer unrelated hosted tests when every changed
path meets one of the verified rules in `hosted-test-plan.py`:

- It modifies one of three exact, standalone Node regression entry points that
  run in the pure-test matrix (`focused` mode).
- It modifies a Swift file that SwiftPM reports in its `MarkViewCoreTests`
  target with no Xcode project reference or non-pure manifest entry (`focused`).
- It modifies an isolated `MarkViewHostedTests/*.swift` file whose helper and
  class consumers are bounded (`scoped` mode: runs core regressions plus all
  transitively affected hosted tests).
- It modifies a leaf `MarkView/Views/<Domain>/*.swift` or leaf
  `MarkView/Models/<Domain>/*.swift` domain whose zero downstream domain
  consumers and zero back-edges are verified dynamically by
  `tools/lint/domain-dependencies.py`, or a scoped feature editor script
  (`markview-document-files.js`, `markview-process-*.js`) (`scoped` mode).
- Alongside a classified code/test change, `MarkView.xcodeproj/project.pbxproj`
  changes that strictly bump only `MARKETING_VERSION`/`CURRENT_PROJECT_VERSION`
  and workflow-ignored documentation paths do not escalate to full.

The real-window, editor, settings and bridge regressions always run on macOS,
along with the build, lints, package tests, web bundle, Playwright and backdrop
checks. Focused and scoped runs allocate only the needed macOS lanes
(`active_lanes` 1..5); unused lanes report their status on Linux so all five
check names remain present. Any other path, shared/core/workspace/AI/Appearance/
Bridge/App/CI file, non-version `project.pbxproj` edit, addition, deletion,
rename, missing comparison, unconfirmed ownership, ambiguous type, or selection
exceeding 60% of full weight selects the full inventory.

Use **Run workflow** on CI to select the full automated inventory on demand.
The same full run is scheduled daily at 05:17 UTC. Scheduled and manually
dispatched runs have independent concurrency groups.

Lane weights use observed ARM XCTest durations plus per-group host startup
allowances calibrated from ARM CI logs. The weight of a test with multiple
phases includes all of its phases. Weights guide scheduling only. Measure
overall time using the workflow creation and completion timestamps, including
runner waits and artifact transfer.
