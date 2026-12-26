---
type: bug
id: BUG-171
title: X-Ray Project Book shows raw, truncated Markdown and omits the model chapter
status: done
severity: medium
reporter: Boris Tsekinovsky
created: 2026-12-25
provenance: Created from the bug intake
questions:
  - id: BQ-1
    text: Какую картинку или схему вы ожидали увидеть и в какой главе? Если она уже есть в документе проекта, укажите его путь.
    why: Это поможет понять, нужно ли восстановить показ существующей иллюстрации или добавить схему, которую должна строить сама книга.
    status: open
  - id: BQ-2
    text: Когда вы открыли книгу, была ли модель в отдельной вкладке Organism для того же проекта?
    why: Это поможет определить, теряется ли готовая модель при открытии книги или она отсутствовала уже в X-Ray.
    options:
      - label: Модель была
        text: Во вкладке Organism для того же проекта отображалась модель.
      - label: Модели не было
        text: Во вкладке Organism для того же проекта модель не отображалась.
      - label: Не проверял
        text: Я не открывал вкладку Organism.
    status: answered
    answer: Модель была. Во вкладке Organism для того же проекта отображалась модель.
  - id: BQ-3
    text: Какую картинку или схему вы ожидали увидеть и в какой главе? Если она уже есть в документации проекта, укажите путь к файлу.
    why: Одного примера хватит, чтобы включить в проверку конкретную иллюстрацию и нужную главу.
    status: open
issue: "#590"
schema: 1
issues: []
updated: 2026-12-26
---

# X-Ray Project Book shows raw, truncated Markdown and omits the model chapter

## Summary

X-Ray Project Book displays raw, truncated Markdown in feature summaries and can omit “Organs and systems” even when Organism shows a model for the same project. The feature summary renderer also lacks support for embedded source images.

## Steps to reproduce

1. Open the MarkView repository in MarkView and open X-Ray.
2. In Docs, choose “Read book”. Open “What the project does” and expand “Architecture Review 2026-11” under “Documented features”.
3. Compare the feature title, headings, link, and end of the excerpt with docs/features/architecture-review-2026-11/overview.md.
4. With a model visible in Organism, switch back to the book without changing the project or refreshing the X-Ray snapshot. Check whether “Organs and systems” appears and shows that model. Repeat on a snapshot without a current model to check the absence message.
5. To verify source-image rendering independently of the screenshot, open a book feature entry whose source embeds a relevant image in the excerpt and check that the image appears.

## Expected

Feature summaries render Markdown headings and working links, show each feature title once, and display relevant source images when available. Excerpts end at a coherent boundary or clearly indicate truncation and link to the full source. “Organs and systems” displays the current architecture model when Organism has one for the same X-Ray snapshot and explains its absence when the snapshot has no current model.

## Actual

The attachment shows literal Markdown heading markers and link syntax, a repeated feature title, and an excerpt ending mid-word at “follow-u”. The excerpt has no truncation marker or direct link to its source. The contents omit “Organs and systems”. The reporter confirmed that Organism displayed a model for the same project when the book was open. The reporter also noted missing illustrations. The attachment does not identify a specific missing source image.

## Environment

MarkView for macOS, X-Ray Project Book, dark appearance, with the MarkView repository open. The installed app build, macOS version, and project revision at the time of capture are unknown. The relevant code paths were checked in local HEAD 74b60ca939 and compared with the locally available origin/main at 3c5ecbf336. This investigation used source inspection and the supplied screenshot.

## Suspected code

- `MarkView/Resources/Editor/js/markview-architecture-reader.js` — branches renders feature summaries as plain-text paragraphs below the feature title and provides no truncation notice or direct source link for those entries. The chapter list omits “Organs and systems” when bookOrgans is empty.
- `MarkView/Models/Architecture/ArchitectureInterpretation.swift` — FeatureEvidence.read retains only the first 420 characters of the Markdown body. The reported source excerpt ends at “follow-u”.
- `MarkView/Models/Architecture/FunctionalArchitecture.swift` — addFeatures forwards the clipped body as the summary and the feature title as the node name. It also carries the source path, which the book does not use for a direct source link in this entry.
- `MarkView/Models/Architecture/ArchitectureStore+Payload.swift` — bookOrgans is populated only if the saved interpretation signature matches the current source-index ID.
- `MarkView/Resources/Editor/js/markview-architecture-toolbar.js` — The toolbar can preserve organismState across same-root payload updates independently of bookOrgans. Compare the model state used by Organism with the book payload for the same snapshot.
- `docs/features/architecture-review-2026-11/overview.md` — This reproduction fixture contains the title, headings, and relative Markdown link visible in the screenshot.

## Likely causes

- FeatureEvidence.read clips the Markdown body at 420 characters without preserving a word, paragraph, or Markdown boundary or recording that the excerpt was shortened. FunctionalArchitecture forwards that text as the feature summary.
- The reader inserts the summary as plain text below the expandable feature title. The Markdown body still includes its own title, and the plain-text rendering provides no path for Markdown links or embedded source images.
- The book creates the model chapter only when bookOrgans is nonempty. That field is populated through a saved-interpretation signature check, while Organism consumes separate state. These paths can diverge. The exact payload and signature at the time of the screenshot are unknown.

## Missing information

- The exact installed build, macOS version, and project revision from the screenshot are unknown. The matching source document and rendering path are sufficient to reproduce the formatting defect.
- The source path and chapter for the reporter’s expected illustration are unknown. A feature document with an embedded image can exercise the missing rendering path.
- The source-index ID, saved interpretation signature, and Organism state from the captured session are unavailable. The reporter confirmed that the Organism view showed a model, but the captured state does not establish why the book payload lacked organs.

## Agreed

Agreed with the reporter in the discussion; where it differs from the sections above, this list applies.

- Render Markdown headings and links in Project Book feature summaries, and show each feature title only once.
- End excerpts at a coherent boundary or clearly mark them as truncated and link to the full source.
- Render relevant source images when available.
- Show the current architecture model in “Organs and systems” when it is available for the same X-Ray snapshot in Organism. Explain its absence when the snapshot has no current model.

## Validity check

**Outcome:** Still present on main (checked 2026-12-25).

**Verified against:** `origin/main` @ `3c5ecbf336` (2026-12-25) — Merge pull request #582 from t-boris/feat/ci-performance

**Reason:** The Project Book still reproduces the reported formatting and clipping defects. FeatureEvidence.read takes the first 420 characters of the Markdown body, cutting the Architecture Review 2026-11 excerpt at “follow-u”. FunctionalArchitecture passes that excerpt through unchanged, and the reader displays it as plain text below the feature title. This repeats the title, exposes raw heading and link syntax, and leaves the excerpt with neither a truncation marker nor a link to the full source. The feature summary renderer also has no path for source images. Organism receives its model through separate state, while the book only reads bookOrgans from a saved interpretation whose signature matches the current source index. As a result, Organism can display a model while the book silently omits “Organs and systems”.

## Attachments

![assets/BUG-171-pasted-image-FE0EC8F4-9D35-47F4-B829-592E16719EB6.png](assets/BUG-171-pasted-image-FE0EC8F4-9D35-47F4-B829-592E16719EB6.png)

## Clarifications

**BQ-2** Когда вы открыли книгу, была ли модель в отдельной вкладке Organism для того же проекта?
→ Модель была. Во вкладке Organism для того же проекта отображалась модель.

## Discussion

### Boris Tsekinovsky · 2026-12-25

**BQ-2** Когда вы открыли книгу, была ли модель в отдельной вкладке Organism для того же проекта?
→ Модель была. Во вкладке Organism для того же проекта отображалась модель.

### AI · 2026-12-25

Вы видели модель во вкладке Organism, а в книге глава «Organs and systems» отсутствовала. Добавим этот сценарий в приёмку: если Organism показывает модель для того же снимка X-Ray, книга тоже должна её показывать.

**Questions:**
- BQ-3 Какую картинку или схему вы ожидали увидеть и в какой главе? Если она уже есть в документации проекта, укажите путь к файлу.

## Original description

Плохо сделана книга, очень плохо сделана книга, неправильно форматирована, нет картинок, нет моделизации и т.д.

## "Lifecycle blocker"

Resolved on 2026-12-26. BUG-171 was fixed in merged pull request 593 (commit 3159ed43) and released in v7.82.0; its GitHub issue #590 is closed as completed. The normal in-progress -> done transition was retried once after BUG-173 was merged (pull request 603, merge commit 0152ed6b) and released in v8.3.1, and the running MarkView (8.3.0, without that fix) still refused it because it reads the shared Validity check baseline "pull request #582" as a linked GitHub issue. On the supervisor's decision the status is written directly as done, with this reason; the Validity check section is unchanged.
