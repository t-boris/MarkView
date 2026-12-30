---
type: bug
id: BUG-188
title: Making a new feature holds the window until it is made
status: ready
severity: medium
reporter: Boris Tsekinovsky
created: 2026-12-29
provenance: Created by an AI agent through MarkView
schema: 1
updated: 2026-12-29
---

# Making a new feature holds the window until it is made

## Summary

After Create in New Feature (and New Bug, and the first call of Quick Feature) the sheet stays over the window with "Analyzing…" for minutes; nothing else in the window can be used. Boris, 2026-12-29: move it to the background, open the feature right panel when it is ready.

## Steps to reproduce

1. Open a folder.
2. + > New Feature…, write a request, Create.
3. Try to open another document or tab.

## Expected

The sheet closes at once, the feature is made behind the window, and the right panel opens on it when it is made.

## Actual

The sheet stays with Analyzing… and a disabled Cancel until the assistant has answered and the sources and the issue are written.

## Environment

Unknown

## Cause

The work already ran in the window's task bag; only the intake sheet waited for it. `FeatureFlowCoordinator.submitIntake` kept the sheet open (`sheetAwaitsIntake`) until `FeatureAssistant.newFeature` / `newBug` / `newQuickFeature` returned, and a window sheet takes every click of its window.

## Verification

- Hosted test `EditorHostTests.testRealFeatureFlowIntakeSubmission`, five scenarios on the app's own path: the sheet's request is gone when Create returns and the window is as it was while the assistant works; the right panel is open on the feature when the answer comes and no document was opened; what is not made keeps its text, files and reason and opens again; four at once are all asked for before the first answer and two bugs take two numbers; Stop keeps what was being made; closing the folder ends the call.
- The real app, invisibly (`tools/tests/app-probe`), with the real assistant on a small project: Create closed the sheet at once, the Git tab was opened while the feature was made, and the right panel opened on the feature with its three questions under a minute later, the Git tab still in the centre. A bug and a quick feature started one after the other: the mark reads "2 being made". Without a signed-in assistant: the red dot, Open Again with the text and the reason.
- `EditorHostTests` + `FeaturePreviewHostTests` + `ControlToolRunnerTests`: 308 tests, 1 failure, `testAClosedWorkspaceWindowLetsGoOfItsView`, which fails the same way on `main` on macOS 27.3 (BUG-138's open holder; not part of this change).
- Clean Debug build with 0 warnings, SwiftLint 0, unused imports 0, architecture lint, `swift test` 474 tests, pure tier 11 suites.
- Not checked by Boris in the installed app yet.

## Not done

- Nothing survives quitting the app while something is being made: the request is lost with the process, as before.
- No system notification when something is made; the sign is the right panel opening and the mark on "+" going away.
- To confirm with Boris: a feature made in the background does not open its overview in the editor and does not switch the left panel to Issues; what is not made does not bring the sheet back by itself; while a bug report is the open document the right panel stays on that bug.

## Fix

Pull request #639, version 8.15.0 (released 2026-12-29 as v8.15.0).

- Create closes the sheet at once. What is being made is a list of the flow (`IntakeMaking`: kind, the person's text and files, when it started, why it was not made); `sheetAwaitsIntake` and the sheet's waiting state are deleted.
- Several are made side by side: each making has an assistant call with a key of its own. A bug's number is held from the moment it is taken until its report is written (`FeatureStore.takeBugID`), so two reports written side by side, or one written by a tool meanwhile, never share a number.
- When it is made the right panel opens on it, also when the panel was closed (before, only the panel's column was switched on and a closed panel stayed closed). A feature leaves the left panel and the editor's document as they are; a bug opens its report, because the panel shows a bug by its open report.
- The toolbar's "+" carries a blue dot while something is being made and a red one when something was not made. Its menu lists each one: Stop while it is made; the reason, Open Again and Dismiss when it was not. Open Again brings the sheet back with the text, the files and the reason.
- A report that was not written leaves no copies of its attachments (left in `docs/bugs/assets`, they took the place of the next try's own and the attachment was dropped from the report).
