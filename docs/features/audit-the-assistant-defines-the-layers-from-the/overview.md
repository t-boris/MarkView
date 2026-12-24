---
type: feature
id: audit-the-assistant-defines-the-layers-from-the
title: "Audit: the assistant defines the layers from the code"
status: in-review
owner: Boris Tsekinovsky
created: 2026-12-24
provenance: Created by an AI agent through MarkView from Owner, dictated 2026-12-24
understanding:
  Problem: known
  Target Users: known
  Primary Workflow: known
  Permissions: known
  Failure Scenarios: known
  Data Model: known
  Notifications: n/a
  Security: known
  Analytics: n/a
  Dependencies: known
  Acceptance Criteria: known
schema: 1
related: project-audit-clean-architecture-and-clean-code-check
ui_change: yes
priority: high
understanding_notes:
  Problem: Слои, предложенные по именам папок, часто неверны и дают неверные проблемы архитектуры; ассистент, прочитав код, определяет их правильно.
  Target Users: Владелец проекта, который смотрит экран Architecture в Audit.
  Primary Workflow: Кнопка «Определить слои по коду» → ассистент читает код → предложение с причинами в редакторе слоёв → сохранение → немедленная перепроверка.
  Permissions: Ассистент запускается только по нажатию, читает только папку проекта и не меняет файлы; запись в файл правил — только при сохранении человеком.
  Failure Scenarios: "Нет ассистента, сбой, отмена или непригодный ответ: показывается причина, доступны повтор, черновик по папкам и ручной редактор; существующие слои и результаты не меняются."
  Data Model: Формат слоя в audit-rules.json не меняется (имя, порядок, pure, папки); причины живут только в предложении и не сохраняются.
  Notifications: Уведомлений нет; ход работы виден на экране.
  Security: Только чтение папки проекта, вызов через AIOperation, код не меняется.
  Analytics: Не требуется для этой функции.
  Dependencies: Существующий редактор слоёв и проверка слоёв Audit, файл audit-rules.json, AIOperation, настроенный ассистент проекта.
  Acceptance Criteria: Критерии REQ-013–015 покрывают запуск, просмотр, сохранение, перепроверку и сбои; REQ-014 уточнён по причинам.
questions_left: 0
---

# Audit: the assistant defines the layers from the code

## Idea

Problem: the Audit judges architecture by the layers of the project, and the layers it proposes from folder names are often wrong; wrong layers give wrong architecture problems. The owner corrected them by asking an assistant to read the whole code and rewrite audit-rules.json, which worked, and asks why the Audit does not do this from the start. Scope: when a project has no layers, the Audit shows a "Define layers from the code" action that names the assistant and the model; only after the person presses it (never automatically; and on request later) the Audit asks the project's assistant to read the code and propose the layers: names, order, pure, folders, with the reason for each; the proposal opens in the layer editor for the person to accept or change, and saving re-checks the project at once. No hand-edited JSON and no manual refresh. Out of scope: changing the code.

## Problem

## Scope

## Preview

[Open the HTML preview](preview/index.html)
