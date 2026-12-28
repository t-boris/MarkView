---
type: bug
id: BUG-178
title: "X-Ray overlays change little or nothing on the Code view"
status: in-review
severity: medium
reporter: Boris Tsekinovsky
created: 2026-12-27
provenance: Created by an AI agent through MarkView
schema: 1
updated: 2026-12-27
---

# X-Ray overlays change little or nothing on the Code view

## Summary

Boris (2026-12-27): "the overlays in Code seem not to work, fix them all". In the X-Ray he chooses an overlay (size,
complexity, freshness, bug history, tests, documentation, pull request) and expects the boxes to show it: larger
boxes for larger elements, red for the less documented and green for the more documented, what tests cover, where
the bug history is, what changed recently.

The overlays were looked at on the real MarkView project (2,541 files), in the shipping page, one picture per
overlay. Four defects, each with its own cause:

1. **Size changed nothing on the Code view.** The Code view places its boxes by hand in layers, and that layout
   gives every part of a layer the same cell. The overlay computed a larger size and the layout overwrote it. On the
   Logical view nothing changed either: its boxes have no line count of their own, and the overlay read only that.
2. **Freshness painted the whole map one colour.** Its scale was absolute, from today to four years, and a box took
   the age of its newest file. In a project that is worked on every part has a file changed this week, so every box
   was the first colour of the scale.
3. **The colours were faint.** A box showed its overlay colour as an outline and a 14 % tint, the same strength as
   the colour that only names a box's role when no overlay is on.
4. **An overlay's text broke the picture.** The facts of an overlay were added to the titles of the layers
   ("107 files · 19k lines · max 17 in DiscussionsHost.apply · 5 complex fns"). The titles grew to three lines, ran
   into the titles of the neighbouring columns and over the layer above. The map became wider, the view was not fitted
   again, and the right columns left the window.

Fix:

- Size gives a box an area between 1 and 6 by its lines of code, taken from the files it stands for, so it works on
  every view. The layered layout places the parts of a layer by that weight, largest first: a part's share of its row
  is its share of the row's weight. Size also has a colour scale now, green for small, red for large (Boris's
  suggestion).
- Size and Freshness compare the boxes on screen with each other, on a ratio scale between the smallest and the
  largest value, because neither has a threshold that is right for every project. A spread below eight times uses
  that much less of the scale, so 40 and 45 lines are not shown as opposites. Freshness takes the middle file of a
  box instead of the newest, and fades from a warm colour (just changed) to grey (rested longest).
- Under an overlay a box is filled with its colour at 36 %.
- The title of a layer or an opened box is its name and one short fact of the overlay ("max 79 · 78 complex",
  "296/889 tested", "41% documented"). A map that was whole in the window is fitted again when an overlay changes
  the sizes; a map the person zoomed into keeps its place.

Complexity, bug history, tests and documentation keep their absolute scales: their thresholds mean the same in
every project.

## Steps to reproduce

1. Open a project with a few hundred files and open the X-Ray, Code view.
2. Choose Size in the overlay menu: nothing changes.
3. Choose Freshness: every box has the same colour.
4. Choose Complexity: the titles of the columns on the right overlap and the last column is outside the window.

## Expected

Every overlay changes the boxes by its own fact, readable at a glance, and the map stays whole in the window.

## Actual

Size changes nothing on the Code and Logical views. Freshness is one colour on an active project. The colours of the
other overlays are faint, and their labels push the map out of the window.

## Environment

MarkView 8.8.0, macOS 27.3; the MarkView project itself (2,541 files, 2,746 commits).

## Verification

- `MarkViewHostedTests/XRayOverlayHostTests` (three tests): a really scanned project with a git history of its own
  (a file committed 400 days ago, one with three fix commits, one with a test, one with a document, one long and
  tangled), each overlay chosen in the menu of the shipping page, the boxes read from the drawing. 7 failures on the
  page before the fix, 0 after.
- Pictures of the Code, Logical and Structure views of the MarkView project under every overlay, before and after,
  under the Darcula theme.

Not covered: the pull request overlay was only looked at without a pull request (nothing to colour, as before); a
declaration inside an opened file takes its file's colour, it has no fact of its own.
