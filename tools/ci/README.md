# Hosted CI

The CI workflow builds HostedTests once and enumerates the compiled test target.
The same run's product artifact carries the inventory, lane plan, app, and
XCTest run file. A main-branch cache can supply the built product when its
exact input key and recorded build recipe match. A partial match feeds
incremental compilation. Each test job verifies the artifact's commit, architecture, and Xcode version before
running tests. All app hosts on a runner execute sequentially.

The full plan assigns every automatic hosted test to one lane. It preserves
the separate hosts for terminal, UI Studio, workspace and Keychain checks. The
runner compares the executed XCTest IDs against the lane's plan and checks the
phases of the Keychain tests through their suite scripts. Reports list
environment-gated skips. The dedicated Copilot Cockpit Checks workflow owns
packaged runtime integration. Manual provider and native QA classes use their
existing live suites and prerequisites.

Ordinary PR and main CI can defer unrelated hosted tests when every changed
path is a modification to one of the four exact, standalone Node regression
entry points listed in `hosted-test-plan.py`. Each entry point runs in the
unchanged Linux pure-test matrix. The real-window, editor, settings and bridge
regressions still run on macOS, and the build, lints, package tests, web bundle,
Playwright and backdrop checks still run. Any other path, addition, deletion,
rename, missing comparison or empty diff selects the full inventory. The
workflow summary shows the reason and all deferred tests.

Use **Run workflow** on CI to select the full automated inventory on demand.
The same full run is scheduled daily at 05:17 UTC. Scheduled and manually
dispatched runs have independent concurrency groups.

Lane weights are conservative XCTest durations from successful ARM runs
[51749347242](https://github.com/t-boris/MarkView/actions/runs/51749347242) and
[51751546323](https://github.com/t-boris/MarkView/actions/runs/51751546323),
with an allowance for host startup. The offscreen Code Organism test and
the three restored UI Studio tests use conservative local estimates until new
ARM runner measurements are available. Weights guide scheduling only. Measure the
overall time using GitHub's workflow creation and completion timestamps,
including runner waits and artifact transfer.
