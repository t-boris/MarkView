---
type: bug
id: BUG-187
title: The Living form cannot show a level of more than a few dozen parts
status: in-review
severity: high
reporter: Boris Tsekinovsky
created: 2026-12-29
provenance: Created by an AI agent through MarkView
updated: 2026-12-29
schema: 1
---

# The Living form cannot show a level of more than a few dozen parts

## Summary

On a real project the Living form below the top level is a column of dots with names written over each other. In broker-fabric the level risk > "Position risk and closing capacity" holds 203 parts in one picture, 63 of them named "Service". 41 of the 194 class levels of that project hold more than 40 parts (10 more than 100, the largest 517); 72% of its functions are behind such a level.

## Steps to reproduce

1. Open broker-fabric, X-Ray, Living, Living form.
2. Double-click `risk`, then `Position risk and closing capacity`.
3. Click one of the parts named `Service`.

## Expected

A level shows parts a person can tell apart: every part is visible as a body, has one name of its own that no other name covers, and the chosen part shows what it works with.

## Actual

203 bodies stand in six columns of 34 rows; the camera steps back until a body is a dot of about 3 px. 40 names are drawn and cover each other. 63 parts are called "Service": one Go type, cut into one part per file. With a part chosen the rest stays as faded names over each other and two lines are drawn. The ends say "Rest of the program · 221" on the picture and "Rest of the program 111" in the list beside it.

## Environment

MarkView 8.13.0 (the same code in 8.10.0: the map and the form were not changed by 8.13.0). Reported by Boris with a screenshot, 2026-12-29.

## Cause

Measured on a copy of broker-fabric (the stored index and application map of the project, the app's own steps to the map, the shipping page).

1. **A level may hold any number of parts; the picture is made for about thirty.** `layout` (markview-living-form.js) uses at most 6 columns whatever the room and the count, so 203 bodies make 34 rows; the camera steps back until all of it is on screen, about 0.5 px per unit, and a body of radius 6 is a dot. `names` draws the 40 largest names; the pass that keeps names apart gives up after 20 moves. The top level (27 bodies) is readable; the levels below are not.
2. **One type is drawn as many parts of one name.** `SourceIndexSnapshot.classes()` joins the parts of a type written in several files only when one file in the whole project declares a type of that name. `Service` is declared in every service of the repository, so each file with methods of risk's `Service` became a part of its own: 53 types are drawn as 532 bodies (Go 550 of the 585 units); 649 of the 5,189 bodies share their name with another body of their level.
3. **A chosen part says little.** Every other body goes to 4% opacity while its faded name stays; only the links inside the level are drawn (two for the reported part), the rest is one end named "Rest of the program".
4. **Two counts under one name.** The end on the picture counts functions (221), the list beside it counts parts (111).

Not caused by 8.13.0: the map and the form are the same in 8.10.0.

## Fix

Four pull requests, one version bump (8.13.0 -> 8.14.0):

- #635: one Go type is one part however many files hold its methods. `SourceIndexSnapshot.classes()` joins the files of a type inside its package (the folder of the file). The reported level went from 203 bodies to 140, with no repeated name.
- #636 (found while testing): a reference to a type, or to what it keeps, was counted as a link to the first class of the file. Every declaration a class owns now leads to that class.
- #637: a module of more than 40 drawn classes is divided into groups by the calls between its own classes (`LivingMap.sections`, `LivingSections.swift`), and a group again while it is too large. A group is named after the class the rest of the program uses most in it; classes that call nothing inside the divided level stand together in one last group. The page opens a group as a step of its own between the module and the class, and the path above the picture leads back through it.
- #638: the columns and the spacing of a level come from the room between the side panels and from the count; labels are placed in turns (what must be read, then the names, then the numbers on lines) and a name is drawn only where it has room, the pointer names the rest; with a part chosen the names are its own and those of what it is linked with; an end of the program shows the number the list beside the picture gives it.

## Not done

- 14 pictures still hold more than 40 bodies: ten groups of classes that call nothing inside their level (170, 76, 52, 47 and smaller) and four levels the calls do not divide (184, 49, 45, 41). They are drawn to fill the room with names free of each other; they are not divided, because the code gives no reason to.
- The unlinked classes open as a picture of their own, not as a list in the panel.
- A group is named from the code only; the assistant does not name groups.
- The panel of a group counts types ("6 classes") where its picture counts types and files of free functions (40 bodies).
- Not checked by the owner in the installed app.

## Verification

- `LivingMapTests`: a Go type in three files is one part; a reference leads to its type; a module of 50 classes is divided into its three circles and the unlinked ones, a move rule re-divides, a small module is not divided.
- `LivingPageHostTests`: a large module opens group by group and the path leads back; a level of 200 classes has more than 10 columns, no name covering another, at least 30 names drawn, the smallest body at least 6.5 points (3.5 before), a chosen part keeps only its name and the pointer names another body. The last test fails on every assertion against the page code before the fix.
- `swift test` 474 tests, `LivingPageHostTests` 7 tests, clean Debug build with 0 warnings, SwiftLint, architecture lint, unused imports, editor type check, pure tier.
- A copy of the reported project drawn invisibly at 1840 x 1040 and looked at: the reported level is 9 named groups (40, 23, 21, 9, 7, 5, 2, 2 classes and 31 not linked), its ends read 10 and 77 as the list does; pictures of more than 40 bodies went from 35 of 189 levels to 14 of 566 pictures, the largest from 493 to 184.
