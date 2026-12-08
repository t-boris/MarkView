---
type: plan
feature: pdf-reader-cite-a-selected-passage-in-a
title: Save and reopen PDF passage citations in research notes
issues:
  - id: I-1
    title: Save eligible PDF selections to existing research notes
    summary: Add a citation action for selectable PDF text. Enable saving only when the PDF permits copying and already belongs to the project containing the destination. Let the reader choose an existing research note and save the citation to the note as a whole, including a note with no claims. Persist the project-relative PDF reference, original page, selected quote, and surrounding text in the note’s Markdown. Verify eligibility by opening the same PDF from inside and outside the destination project, and verify that copy restrictions prevent saving.
    requirements: [REQ-001]
    decisions: [DEC-006, DEC-007]
  - id: I-2
    title: Reopen and highlight the original passage from a research note
    summary: Make a saved citation actionable from the research note’s Markdown. Resolve its PDF reference relative to the note’s project, open the unchanged PDF at the originally selected passage, and highlight that passage. Verify the round trip after an app restart from a note with no claims, including a selection whose wording appears more than once on the original page.
    requirements: [REQ-001]
    decisions: [DEC-006, DEC-007]
  - id: I-3
    title: Relocate unique passages and flag unresolved citations in revised PDFs
    summary: When a citation opens a revised PDF, search the entire document for the saved quote. Automatically navigate to and highlight the passage only when exactly one occurrence exists. Mark the citation as needing review when there are zero or multiple occurrences. Verify relocation after an earlier page is inserted, review after the wording changes, and review when one occurrence remains on the original page and another appears elsewhere, even when their surrounding text differs.
    requirements: [REQ-001]
    decisions: [DEC-005]
updated: 2026-12-07
schema: 1
---

# Implementation plan — PDF reader: cite a selected passage in a requirement or research note

## I-1: Save eligible PDF selections to existing research notes

Add a citation action for selectable PDF text. Enable saving only when the PDF permits copying and already belongs to the project containing the destination. Let the reader choose an existing research note and save the citation to the note as a whole, including a note with no claims. Persist the project-relative PDF reference, original page, selected quote, and surrounding text in the note’s Markdown. Verify eligibility by opening the same PDF from inside and outside the destination project, and verify that copy restrictions prevent saving.

Requirements: REQ-001
Decisions: DEC-006, DEC-007

## I-2: Reopen and highlight the original passage from a research note

Make a saved citation actionable from the research note’s Markdown. Resolve its PDF reference relative to the note’s project, open the unchanged PDF at the originally selected passage, and highlight that passage. Verify the round trip after an app restart from a note with no claims, including a selection whose wording appears more than once on the original page.

Requirements: REQ-001
Decisions: DEC-006, DEC-007

## I-3: Relocate unique passages and flag unresolved citations in revised PDFs

When a citation opens a revised PDF, search the entire document for the saved quote. Automatically navigate to and highlight the passage only when exactly one occurrence exists. Mark the citation as needing review when there are zero or multiple occurrences. Verify relocation after an earlier page is inserted, review after the wording changes, and review when one occurrence remains on the original page and another appears elsewhere, even when their surrounding text differs.

Requirements: REQ-001
Decisions: DEC-005
