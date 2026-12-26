---
type: bug
id: BUG-174
title: "research-map-web-tests fails on macOS 27.3: zoomed-out corner handles measure 0 px wide"
status: done
severity: medium
reporter: Boris Tsekinovsky
created: 2026-12-26
provenance: Created by an AI agent through MarkView
schema: 1
updated: 2026-12-26
---

# research-map-web-tests fails on macOS 27.3: zoomed-out corner handles measure 0 px wide

## Summary

Fixed by PR #606 (test only, no app change). Root cause: `checkResizeCornerAndAutomatic` clicked node `n6` 52 ms after a resize drag on `n5` ended. The page drops a node click that follows a drag's end by under 60 ms, so `n5` stayed selected, the handles of `n6` stayed `hidden` (`display: none`) and the zoom check measured them as 0 px wide. The zoom and CSS values were correct (17.3 map px at scale 0.579 = 10 screen px). The installed app is not affected: a person cannot click another node that fast. The click after the drag now waits out the guard and asserts the selection. Verified on macOS 27.3 / Xcode 27.3: the suite failed before and passed 3 of 3 times after.

Note: MarkView had recorded this bug `done` at 20:17 UTC, before the fix, with the unrelated PR #604 as delivery evidence.

## Steps to reproduce

1. For the validity check, use a clean checkout of `9ef6986276` on the reported macOS and Xcode versions. The historical failure was also observed with the relevant sources restored from `541a032d`.
2. Run `bash tools/tests/research-map-web-tests.sh` from the repository root. It runs `MarkViewHostedTests/ResearchMapWebHostTests/testResearchMapWeb`.
3. Inspect `checkHandlesUnderZoomAndTheme`. The test clicks Zoom Out three times, then polls for up to three seconds for both a scale below 0.8 and the expected width of `__t.handle('n6', 'se').getBoundingClientRect()`.

## Expected

At a map scale below 0.8, the southeast resize handle of the selected node `n6` measures 10 CSS px wide in viewport coordinates, with an absolute error under 1.5 CSS px.

## Actual

On December 26, 2026, the hosted test reported `{"s":0.5787037037037038,"w":0}`. The scale reached the expected range, but the measured width was 0 CSS px. The test failed once on base sources from `541a032d` and three times on the #596/#597 branch, including once in the changed GUI suite. The other six GUI suites passed in that run. The result on `9ef6986276` and the behavior in the installed app remain unknown.

## Environment

Reported failure: Apple silicon, macOS 27.3 (26C62), Xcode 27.3 (27C47), Swift 6.4.4. The script runs the `HostedTests` configuration with `CODE_SIGNING_ALLOWED=NO`. Passing reference: `0152ed6b`, GitHub Actions run `51959599269`, job `hosted-tests (2)`, `macos-26-arm64`, Xcode 26.6.

## Suspected code

- `MarkViewHostedTests/ResearchMapWebResizeChecks.swift` — `checkHandlesUnderZoomAndTheme` measures the handle after earlier resize checks and snapshot deliveries. Its failure output reports scale and width only.
- `MarkViewHostedTests/ResearchMapWebHarnessPage.swift` — `openEditorPage` loads the shipping editor in a WKWebView hosted in a borderless window outside every display, providing the setup for an offscreen versus visible comparison.
- `MarkView/Resources/Editor/js/markview-research-map-panel.js` — `syncSelection` sets `handle.hidden` according to which node is selected.
- `MarkView/Resources/Editor/js/markview-research-map-styles.js` — Hidden handles use `display: none`. Visible corner handles use `calc(10px * var(--rm-inv, 1))` in the shipping bundle.
- `MarkView/Resources/Editor/js/markview-research-map-viewport.js` — `applyView` writes the map's scale transform and inverse-scale custom property. At the reported scale, those values should yield approximately 10 CSS px for a visible handle.

## Likely causes

- The handle may have been hidden when measured. Selection controls the handle's `hidden` attribute, and the stylesheet applies `display: none` to hidden handles. The historical log does not record selection or visibility.
- The offscreen WKWebView may behave differently during layout on macOS 27.3. The passing CI reference used a different commit, OS, and Xcode version, so it does not isolate a WebKit change.

## Missing information

- A hosted test run from a clean checkout of `9ef6986276` on macOS 27.3 (26C62) with Xcode 27.3 (27C47), recording the assertion result and measured scale and width, would settle whether the zero-width failure still reproduces on the reviewed snapshot.
- If the width is zero again, capture the selected node, the handle's `hidden` attribute, the computed display and width of the handle and its ancestors, and the map transform and `--rm-inv` value at measurement time. Compare with the same fixture in a visible host to isolate the effect of offscreen hosting.
- On the same OS, open a Research Map in the installed app, select a node, zoom below 80%, and check whether its corner handle remains visible and can be dragged. This would establish user-facing impact.

## Validity check

**Outcome:** Inconclusive (checked 2026-12-26). The status was not changed.

**Verified against:** `origin/main` @ `9ef6986276` (2026-12-26) — Merge pull request #605 from t-boris/fix/BUG-175-x-ray-modules

**Reason:** The snapshot still runs the reported check. ResearchMapWebResizeChecks.swift clicks Zoom Out three times and measures the southeast handle of node n6 with getBoundingClientRect() once the scale drops below 0.8. The editor bundle sizes visible corner handles using the inverse zoom factor, but the source alone cannot establish what WebKit measures in the offscreen test window. A hosted test run of this snapshot on macOS 27.3 with Xcode 27.3 is needed to determine whether the width still measures 0 px.

## Original description



## Summary

The hosted check ResearchMapWebHostTests/testResearchMapWeb fails every time on the developer Mac (macOS 27.3, Xcode 27.3). The step that zooms the research map out and expects each corner resize handle to stay 10 px on screen reads a handle width of 0. The same code passes in CI on macOS 26 with Xcode 26.6. The failure was already present at the base commit 541a032d (app 8.3.1), so it does not come from the feature branch feat/bulk-bug-status-and-archive-closed-issues (#596/#597), which changes no Research Map file. It was found while running `tools/tests/run.sh --tier gui --changed` for #596/#597: the shared Packages/MarkViewCore SettingsKeys.swift selects this suite. Whether the real app also shows 0-px or missing corner handles on a zoomed-out research map under macOS 27.3 has NOT been checked. Only the hosted test result is known.

## Steps to reproduce

1. On a Mac with macOS 27.3 (build 26C62) and Xcode 27.3 (27C47), from a clean checkout run `bash tools/tests/research-map-web-tests.sh` (it runs -only-testing:MarkViewHostedTests/ResearchMapWebHostTests/testResearchMapWeb in the HostedTests configuration).
2. Wait for checkHandlesUnderZoomAndTheme (MarkViewHostedTests/ResearchMapWebResizeChecks.swift:86-89): the map is zoomed out three times with [data-act=zoom-out] and the se handle of node n6 is measured with getBoundingClientRect().

## Expected

With the view scale below 0.8, the corner handle `__t.handle('n6','se')` measures 10 px wide on screen (±1.5 px) and the check passes, as it does in CI on macOS 26 / Xcode 26.6 (main 0152ed6b, run 51959599269, job hosted-tests (2): testResearchMapWeb passed in 29.3 s).

## Actual

ResearchMapWebHostTests.swift:95: "the corner handles stay 10 px on the screen when the map is zoomed out: {"s":0.5787037037037038,"w":0}". The scale is reached but the handle width is 0. Runs on 2026-12-26: base commit 541a032d (app 8.3.1, code of MarkView/, MarkViewHostedTests/, Packages/, tools/ and the project file restored from the base) failed 1/1 with identical values. Branch feat/bulk-bug-status-and-archive-closed-issues (8.4.0, uncommitted review changes included) failed 2/2 standalone and once inside `run.sh --tier gui --changed origin/main --jobs 1`. In that same run the other 6 GUI suites passed, including theme-web-tests and welcome-screen-tests, which also use WebKit.

## Environment

macOS 27.3 (26C62), Xcode 27.3 (27C47), Swift 6.4.4, Apple silicon. The hosted test app is built with CODE_SIGNING_ALLOWED=NO, configuration HostedTests, derived data $TMPDIR/MarkViewHostedTestsDerived. Passing reference: GitHub runner image macos-26-arm64, Xcode 26.6. Not checked: the installed app's handles on a real zoomed-out research map.
