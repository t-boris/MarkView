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
path meets one of two rules in `hosted-test-plan.py`:

- It modifies one of four exact, standalone Node regression entry points that
  run in the pure-test matrix.
- It modifies a Swift file that SwiftPM reports in its `MarkViewCoreTests`
  target. The file must have no Xcode project reference or manifest entry in a
  GUI or live suite. The build job still runs the whole package test target.

The real-window, editor, settings and bridge regressions still run on macOS,
along with the build, lints, package tests, web bundle, Playwright and backdrop
checks. Any other path, addition, deletion, rename, missing comparison,
unconfirmed target ownership or empty diff selects the full inventory. The
workflow summary shows the reason and all deferred tests.

Use **Run workflow** on CI to select the full automated inventory on demand.
The same full run is scheduled daily at 05:17 UTC. Scheduled and manually
dispatched runs have independent concurrency groups.

Lane weights use the longer observed XCTest duration for each test from the
successful ARM [PR run](https://github.com/t-boris/MarkView/actions/runs/51814649668)
and [main run](https://github.com/t-boris/MarkView/actions/runs/51816569824),
plus host startup allowances. The weight of a test with multiple phases includes
all of its phases. The UI Studio foreign-server test temporarily uses a 15-second
weight after removing a reverse lookup from its fixture and observing a local
8.8-second run. Weights guide scheduling only. Measure overall time using
the workflow creation and completion timestamps, including runner waits and
artifact transfer.
