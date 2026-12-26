---
type: bug
id: BUG-166
title: Discussions lacks selectable expert participants and visual-first responses
status: done
severity: low
reporter: Boris Tsekinovsky
created: 2026-12-25
provenance: Created from the bug intake
issue: "#585"
schema: 1
issues: []
updated: 2026-12-26
---

# Discussions lacks selectable expert participants and visual-first responses

## Summary

Discussions provides a single-assistant Q&A flow with inline visuals. Users cannot choose a panel of professional participants or receive separately attributed, visual-first replies. Static inspection confirms an enhancement gap. There is no evidence of a regression.

## Steps to reproduce

1. Open a project in MarkView and press Control–Command–I to open Discussions.
2. Click “Start a discussion,” or click the plus button if discussions already exist. Enter a topic and inspect the form for participant selection before clicking “Start.”
3. With a working AI provider configured, submit “How should we launch this product and scale its architecture?”
4. Check the author label while the reply streams and again after it is saved. Check whether the thread shows separate expert perspectives and whether the reply opens with a visual.

## Expected

Before starting a discussion, the user can select one or more professional participants, such as an architect, business analyst, marketer, or project manager. Each selected participant contributes a distinct perspective, with their role visible while the reply streams and in saved history. When a visual is useful, the reply leads with a generated image, diagram, chart, or presentation and uses concise text to explain it.

## Actual

The creation form accepts a topic and has no participant picker. Each submitted question starts one streaming completion with a shared assistant prompt. The thread labels the live reply and its saved counterpart “Assistant.” The prompt chooses the format by question type and favors short text for opinions and explanations. The thread can render inline Mermaid diagrams, SVG drawings, charts, and static HTML figures. It has no visual-first response mode, dedicated image generation, or in-thread slide playback.

## Environment

MarkView native macOS app, Discussions. Static inspection reconfirmed the gap on local HEAD `74b60ca939` and the locally available `origin/main` snapshot `3c5ecbf336` dated 2026-12-25. The relevant source files are identical across those commits. No live reproduction was performed. The installed app version, macOS version, and AI provider are unknown.

## Suspected code

- `MarkView/Views/Discussion/DiscussionsView.swift` — The creation form has topic and Start controls. The active view exposes scope selection and a question composer, with no participant controls.
- `MarkView/Models/Discussion/Discussion.swift` — The persisted discussion has no roster, and each turn stores a single answer without an author field.
- `MarkView/Models/Discussion/DiscussionsHost.swift` — The question submission path builds one streaming completion request using `DiscussionPrompt.system` and saves the result as one reply.
- `MarkView/Models/Discussion/DiscussionPrompt.swift` — The shared prompt defines one general assistant, selects the reply format by question type, and describes the supported inline visual blocks.
- `MarkView/Resources/Editor/js/markview-discussion.js` — The live and saved reply headers both hard-code “Assistant.” The renderer supports inline visual blocks and has no slide playback path.

## Likely causes

- The creation flow and persisted discussion model have no participant roster. Each saved turn stores one answer without an author identity.
- The submission path makes one completion request with a generic system prompt. It has no participant-specific instructions or response handling.
- The thread renderer hard-codes “Assistant” for both streaming and saved replies and renders visuals as individual blocks within the answer.

## Missing information

- A live provider run is needed to verify the exact format returned for the sample question. The missing picker and fixed attribution are established by source inspection.
- The first-release specification still needs to define how multiple participants respond to the same question and what users can do with a presentation in the thread.

## Validity check

**Outcome:** Still present on main (checked 2026-12-25).

**Verified against:** `origin/main` @ `3c5ecbf336` (2026-12-25) — Merge pull request #582 from t-boris/feat/ci-performance

**Reason:** On the supplied 3c5ecbf336 snapshot, Control–Command–I opens Discussions, where the creation form has a topic field and a Start button with no participant picker. The active discussion can change its project, file, or folder scope. Each question triggers one streaming completion using a shared prompt, and the model stores one answer per turn with no participant roster or author identity. Both streaming and saved replies are labeled “Assistant.” The prompt chooses the format by question type and favors short text for opinions and explanations. The thread renders inline Mermaid diagrams, SVG drawings, charts, and static HTML figures. It has no visual-first mode, dedicated image generation, or slide playback. Static inspection confirms these gaps. The sample question was not run against a live provider.

## Original description

Дискашн какой-то слишком простой, неинтересный. Надо подумать, как это visual discussion может быть сделать, такую вот, такого рода. То есть, мне интересно, чтобы можно было выбирать, например, каких-то персонажей, с которыми дискашн происходит. Например, архитект, или бизнес-аналист, или маркетолог, или project-менеджер. Ну, знаешь, вот таких вот людей. Мы выбираем и начинаем дискашн с ними. У каждого свои есть наклонности, у каждого в свою область. И когда они отвечают, они отвечают в основном картинками, диаграммами, генерят картинки, генерят диаграммы, генерят презентации, такого рода. То есть, представь себе, что дискашн – это как будто ты CEO, и ты вызываешь тебе разных начальных отделов, и они тебе отвечают на твой вопрос.

## "Lifecycle blocker"

Resolved on 2026-12-26. BUG-166 was fixed in merged pull request 593 (commit 3159ed43) and released in v7.82.0; its GitHub issue #585 is closed as completed. The normal in-progress -> done transition was retried once after BUG-173 was merged (pull request 603, merge commit 0152ed6b) and released in v8.3.1, and the running MarkView (8.3.0, without that fix) still refused it because it reads the shared Validity check baseline "pull request #582" as a linked GitHub issue. On the supervisor's decision the status is written directly as done, with this reason; the Validity check section is unchanged.
