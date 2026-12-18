---
type: feature
id: code-organism-readable-shell-view
title: Code Organism readable Shell view
status: implementing
owner: Boris Tsekinovsky
created: 2026-12-18
provenance: Created by an AI agent through MarkView from Boris, 2026-12-17/18, conversation with screenshot; approved HTML preview (symbol shapes chosen)
understanding:
  Problem: known
  Target Users: known
  Primary Workflow: known
  Permissions: n/a
  Failure Scenarios: partial
  Data Model: known
  Notifications: n/a
  Security: n/a
  Analytics: n/a
  Dependencies: known
  Acceptance Criteria: partial
schema: 1
related: code-organism-atlas
ui_change: yes
updated: 2026-12-18
---

# Code Organism readable Shell view

## Idea

The Shell view of Code Organism is hard to read (Boris, 2026-12-17, screenshot of a 66-module web application): every organ is the same teal ball named after its folder ("renderer/src", "root"), so nothing shows what an organ is for; system route lines whose other end is outside the body run to the window edge and strike through labels; up to 40 route labels are shown at once and cover each other, the organs and the panels. Make the view readable at a glance: an organ takes the shape and colour of its main system and a ring shows the share of every system inside it; every system has a shape of its own (symbol shapes: screen, crystal, pipe loop, database drum, block, nut, pyramid, diamond, plug); a route to the outside ends at the marker of its outside peer; route labels appear for the organ or peer a person points at or selects; picking a system turns the organs that hold it to glass and shows its modules; no label covers another label, a body or a panel. Scope: the Shell mode of the WebGL scene and its 2D canvas fallback, the legend and organ display names. Organ ids, boundaries rules and the analysis itself do not change.

## Problem

## Scope

## Preview

[Open the HTML preview](preview/index.html)
