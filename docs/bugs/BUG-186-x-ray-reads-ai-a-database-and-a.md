---
type: bug
id: BUG-186
title: X-Ray reads AI, a database and a cache from words, so a project without AI shows AI
status: in-progress
severity: high
reporter: Boris Tsekinovsky
created: 2026-12-28
provenance: Created by an AI agent through MarkView
schema: 1
---

# X-Ray reads AI, a database and a cache from words, so a project without AI shows AI

## Summary

The Living view marks a function as touching AI, a database or a cache when one of its lines matches a word list (`LivingResources`). One alternative of the AI list is `\w*(?:LLM|Llm|_llm)\w*`, and INSTALLMENT contains LLM: in servicing_portal_frontend, a loan servicing front end with no AI, all 193 matching lines are INSTALLMENT(S) and ENROLLMENT, and the picture shows "AI · 39". The same picture shows "Database · 1" from the word `database` and cache entries from the names `memoizedHeaders` and `memoizedRows`. Reported by Boris on 2026-12-28 with the project and a picture; his rule of the same day: never decide a type by the name alone, and never by a substring.

## Steps to reproduce

1. Open servicing_portal_frontend.
2. Open X-Ray, Living, Living form.
3. Read the OUT side.

## Expected

No AI: the project calls no model. A database or a cache only where the code uses one.

## Actual

"AI · 39" with mock data constants such as `applicationV2.application` listed under it; "Database · 1"; cache entries named after `useMemo` values.

## Environment

MarkView 8.12.0
