---
type: bug
id: BUG-187
title: The Living form cannot show a level of more than a few dozen parts
status: in-progress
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
