---
type: feature
id: required-html-previews-for-ui-features
title: Required HTML previews for UI features
status: in-progress
owner: Boris Tsekinovsky
created: 2026-12-17
provenance: Created from the quick feature intake
understanding:
  Problem: known
  Target Users: known
  Primary Workflow: known
  Permissions: n/a
  Failure Scenarios: known
  Data Model: known
  Notifications: known
  Security: n/a
  Analytics: n/a
  Dependencies: known
  Acceptance Criteria: known
schema: 1
intake: quick
questions_left: 0
issue: "#529"
understanding_notes:
  Problem: По одному описанию рецензенту трудно оценить внешний вид и расположение компонентов. HTML-превью позволяет обсудить их до реализации.
  Target Users: Автор уточняет предлагаемый интерфейс в ходе обсуждения. Рецензент открывает превью и проверяет его перед передачей в реализацию.
  Primary Workflow: Если запрос меняет интерфейс и превью не приложено, Quick Feature создаёт его по описанию. При каждом переходе в `ready` или передаче в реализацию система проверяет, открывает ли ссылка локальный HTML, если для фичи требуется превью.
  Permissions: Для просмотра превью и возврата фичи на доработку отдельные права не требуются по спецификации.
  Failure Scenarios: При сбое генерации Quick Feature сохраняет редактируемый черновик и указывает причину. Нерабочая ссылка блокирует переход. Если HTML открывается, но стили или вёрстка нарушены, рецензент возвращает фичу на доработку.
  Data Model: Для каждой фичи фиксируется, меняет ли она интерфейс. Обзор ссылается прямо на HTML в папке фичи, где хранятся и необходимые локальные ресурсы. Для UI-фич, уже имевших статус `ready` при введении правила, исключение действует до первого изменения требований к интерфейсу. Изменения только в бэкенде его сохраняют.
  Notifications: При неудачной генерации или проверке ссылки автор видит причину в текущем процессе. Отдельные уведомления не предусмотрены.
  Security: Спецификация не вводит новых требований безопасности.
  Analytics: Метрики и сбор событий не входят в задачу.
  Dependencies: В текущем коде Quick Feature может сразу перевести фичу в `ready`, если такой статус есть в процессе проекта. Prototype Studio уже отображает локальный HTML, а при создании фичи записывает требования, ссылки на снимки экрана и статус `ready`.
  Acceptance Criteria: Рецензент может открыть превью из свежей копии репозитория без сборки и запуска приложения, увидеть каждый новый или изменённый компонент в контексте и перейти ко всем затронутым экранам и визуально различимым состояниям из требований. К передаче в реализацию превью должно отражать последние согласованные изменения.
---

# Required HTML previews for UI features

## Idea

Make an HTML preview part of every non-exempt feature specification that changes the UI, so reviewers can see the proposed result before implementation.

## Problem

A written requirement can describe what a control does while leaving its appearance, placement, and surrounding screen open to interpretation. A reviewer needs to see those choices while the specification can still change.

## Scope

Apply the rule across feature intake and implementation handoff, from a change to one existing control through a new application. Keep the preview and its required local assets in the feature folder and link it from the overview.

A UI feature that was `ready` when the rule took effect is exempt from the preview requirement and may proceed to implementation without one. Backend-only changes preserve the exemption. The first subsequent change to its UI requirements ends the exemption and requires a working preview covering the revised requirements before handoff.

## Analysis

Quick Feature writes a single overview and can immediately move the feature to `ready` (`MarkView/Models/Lifecycle/FeatureIntake.swift`). Prototype Studio already renders local HTML, as illustrated by `docs/prototypes/markview/site/index.html` and implemented in `MarkView/Views/Prototype/PrototypeStudioView.swift`. Its feature handoff writes requirements and screenshot references and sets the feature to `ready` (`MarkView/Models/Prototype/PrototypeFeatureWriter.swift`). These paths allow a UI feature to reach readiness without a renderable HTML preview in its feature folder.

When a request describes a UI change and includes no HTML preview, Quick Feature must generate the first preview from the request description, save the HTML and its required local assets in the feature folder, and link directly to the HTML from the overview. If generation fails or the link does not open the preview, Quick Feature must keep the feature as an editable draft and identify the problem.

## Assumptions

Made by the AI where the request left a choice open; correct them in the discussion.

- Outside Quick Feature, early drafts may have incomplete previews.
- Static HTML is sufficient when it communicates the design. Links or lightweight controls are sufficient to expose additional screens and states.

## Acceptance Criteria

- [ ] Each feature records whether it changes what a user sees. A feature that combines UI and backend work requires a preview unless it qualifies for the exemption.
- [ ] For a UI feature that requires a preview, the overview links directly to an HTML preview stored with the feature. A reviewer can open it from a fresh checkout without building or running the application.
- [ ] The rendered preview shows every new or visibly changed component in context. For a new application or multi-screen change, reviewers can reach each affected screen. Before implementation handoff, reviewers can reach every visually distinct state specified in the requirements through the HTML preview, including when only one existing screen changes.
- [ ] A UI feature can be saved as a draft. When a preview is required, every path that marks the feature ready or hands it to implementation automatically checks only that the overview link opens the local HTML file. If the check fails, the feature stays available for editing and the workflow identifies the missing or broken preview. Before implementation handoff, a reviewer must inspect the rendered preview for styling and layout defects and return the feature for correction if any are found.
- [ ] When the proposed UI changes during discussion, the preview is updated to match before handoff. A feature with no visible changes can proceed without a preview.
