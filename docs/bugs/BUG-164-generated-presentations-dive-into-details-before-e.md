---
type: bug
id: BUG-164
title: Generated presentations dive into details before establishing a coherent project overview
status: in-progress
severity: medium
reporter: Boris Tsekinovsky
created: 2026-12-25
provenance: Created from the bug intake
questions:
  - id: BQ-1
    text: В каких презентациях вы заметили проблему со структурой?
    why: Для основного обзора и отдельных тем используются разные инструкции генерации.
    options:
      - label: Оба уровня
        text: Проблема есть и в основной презентации, и в презентациях отдельных тем.
      - label: Основная презентация
        text: Проблема возникает уже при первом знакомстве с проектом.
      - label: Отдельные темы
        text: Основной обзор устраивает, проблема появляется при углублении.
    status: answered
    answer: Оба уровня. Проблема есть и в основной презентации, и в презентациях отдельных тем.
  - id: BQ-2
    text: Как вы хотите сочетать логическое устройство проекта и его реализацию в коде?
    why: В описании неоднозначно, должны ли эти два представления раскрываться отдельно или постепенно объединяться.
    options:
      - label: От общего к частному
        text: Сначала общая картина и основные связи, затем логические части, потом их устройство и код.
      - label: Два отдельных рассказа
        text: Сначала последовательно раскрыть бизнес-логику, затем отдельно пройти от общей архитектуры к коду.
      - label: Единый рассказ
        text: Постепенно углубляться в каждую тему, связывая её логику с реализацией на соответствующем уровне.
    status: answered
    answer: От общего к частному. Сначала общая картина и основные связи, затем логические части, потом их устройство и код.
  - id: BQ-3
    text: На каком проекте вы это заметили и можете ли привести пример нескольких последовательных слайдов, где презентация слишком рано ушла в детали?
    why: Это позволит воспроизвести конкретный переход и отличить проблему структуры генерации от недостатка исходной информации.
    status: open
  - id: BQ-4
    text: "После общей картины как лучше связать логическое устройство с кодом: по ходу разбора каждой части или отдельным блоком после объяснения всех связей?"
    why: От этого зависит порядок слайдов в обоих типах презентаций. Я бы связывал устройство с кодом по ходу разбора, чтобы было видно, какую роль выполняет каждый показанный фрагмент.
    options:
      - label: Связывать по ходу рассказа
        text: Сначала дать общую картину. Затем при углублении в каждую часть показать, как она реализована в коде. Связь видна сразу, но переходы между уровнями нужно явно обозначать.
      - label: Показать код отдельным блоком
        text: Сначала объяснить логическое устройство и связи, затем вернуться к тем же частям на уровне кода. Общую картину легче удержать, но к уже разобранным частям придётся вернуться.
    status: answered
    answer: Settled in the discussion.
issue: "#583"
schema: 1
---

# Generated presentations dive into details before establishing a coherent project overview

## Summary

Generated project presentations can introduce low-level details before establishing a coherent understanding of the project. The reported issue concerns both the depth of the overview and the organization of the narrative. Static inspection identified gaps in the generation instructions and acceptance criteria. The reported deck has not been independently reproduced.

## Steps to reproduce

1. Open a MarkView project containing source code and documentation for multiple interacting components.
2. Open the presentations list and select New presentation.
3. Read the generated overview in slide order, tracking when the overall system, its main responsibilities and their relationships are explained.
4. Identify whether component-specific or implementation details appear before the necessary high-level context.
5. Generate a presentation from a linked topic and check whether the same progression problem occurs.

## Expected

The presentation should establish a meaningful high-level understanding of the project before introducing progressively finer details. Each subsequent level should build on previously explained concepts, clarify their relationships and preserve the overall context. The same principle should apply to presentations generated for individual topics.

## Actual

The generated presentation provides a superficial overview and moves prematurely into specific details. The progression between levels of abstraction is unclear, making the overall structure difficult to follow.

## Environment

MarkView for macOS, Interactive Project Presentation feature. Exact application version, AI provider, model and source project are unknown.

## Suspected code

- `MarkView/Models/Presentation/PresentationPrompt.swift` — The task function defines the overview and topic narratives. Lines 36–51 prescribe a 6–9 slide overview and a 4–6 slide topic deck without explicit rules for progressively introducing abstraction levels or establishing relationships before details.
- `MarkView/Models/Presentation/PresentationGenerator.swift` — Lines 102–123 construct the generation request from the project digest and pass the response directly through PresentationDeckAnswer.parse. There is no separate outline planning or narrative quality review in this path.
- `Packages/MarkViewCore/Sources/MarkViewCore/PresentationDeckAnswer.swift` — The parser validates and normalizes generated slide data but does not assess whether concepts are introduced in a coherent order or whether detail is appropriate for the current level.
- `docs/features/interactive-project-presentation/requirements/REQ-001.md` — The overview requirements specify purpose, one end-to-end scenario and terminology explanations. They lack measurable acceptance criteria for conceptual hierarchy, coverage of system relationships and gradual transitions into implementation details.

## Likely causes

- The overview prompt prescribes a fixed sequence of purpose, one user scenario and individual project parts, without requiring a coherent explanation of the overall system and its relationships before introducing details.
- The topic prompt requests step-by-step explanations before explaining how the topic connects to the rest of the project.
- The generation pipeline validates the structure of the returned data without evaluating narrative coherence or the progression between abstraction levels.
- The existing acceptance criteria do not explicitly require progressive disclosure of complexity.

## Missing information

- The affected presentation or a representative sequence of slides.
- The source project and generation settings.
- Whether the issue affects overview decks, topic decks or both.
- The preferred relationship between logical decomposition and implementation details.

## Agreed

Agreed with the reporter in the discussion; where it differs from the sections above, this list applies.

- The fix applies to generated project overview decks and generated topic decks.
- Each deck first establishes a coherent high-level view and explains the main relationships. A topic deck establishes the topic’s role and its relationships to the rest of the project.
- After establishing the high-level context, the deck explains the logical parts before covering their internal design and code. Each deeper explanation builds on concepts and relationships already introduced.

## Clarifications

**BQ-1** В каких презентациях вы заметили проблему со структурой?
→ Оба уровня. Проблема есть и в основной презентации, и в презентациях отдельных тем.

**BQ-2** Как вы хотите сочетать логическое устройство проекта и его реализацию в коде?
→ От общего к частному. Сначала общая картина и основные связи, затем логические части, потом их устройство и код.

## Discussion

### Boris Tsekinovsky · 2026-12-25

**BQ-1** В каких презентациях вы заметили проблему со структурой?
→ Оба уровня. Проблема есть и в основной презентации, и в презентациях отдельных тем.

### AI · 2026-12-25

Фиксируем оба уровня. В основной презентации зритель сначала должен понять, как проект работает в целом, а в презентации темы — зачем эта тема нужна и как она связана с остальным проектом. Пример исходных слайдов поможет при проверке, но для согласования исправления он не обязателен.

**Questions:**
- BQ-4 После общей картины как лучше связать логическое устройство с кодом: по ходу разбора каждой части или отдельным блоком после объяснения всех связей?

### Boris Tsekinovsky · 2026-12-25

**BQ-2** Как вы хотите сочетать логическое устройство проекта и его реализацию в коде?
→ От общего к частному. Сначала общая картина и основные связи, затем логические части, потом их устройство и код.

### AI · 2026-12-25

В BQ-4 порядок теперь определён: к устройству и коду переходим после объяснения логических частей. Пример исходных слайдов пригодится для проверки. После вашего подтверждения баг можно передать в разработку.

## Original description

Я смотрю на презентацию, которую он создает, и мне она очень нравится. Она очень поверхностная и начинает вкапываться в детали, вместо того, чтобы идти на более высоком уровне. Мне кажется, подобная презентация надо делать без логического разбиения, плюс в дальнейшем смешивать этот код разбиения и так далее. То есть с более высокого уровня постепенно подходить на мелкий и так далее, и точно так же с логическим изменением. Причем структура презентации ужаснее того, что можно сделать.
