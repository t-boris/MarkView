---
type: bug
id: BUG-174
title: "research-map-web-tests fails on macOS 27.3: zoomed-out corner handles measure 0 px wide"
status: backlog
severity: medium
reporter: Boris Tsekinovsky
created: 2026-12-26
provenance: Created by an AI agent through MarkView
---

# research-map-web-tests fails on macOS 27.3: zoomed-out corner handles measure 0 px wide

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
