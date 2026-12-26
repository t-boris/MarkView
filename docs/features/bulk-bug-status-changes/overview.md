---
type: feature
id: bulk-bug-status-changes
title: Bulk Bug Status Changes
status: in-progress
owner: Boris Tsekinovsky
created: 2026-12-25
provenance: Created from the quick feature intake
understanding:
  Problem: known
  Target Users: known
  Primary Workflow: known
  Permissions: known
  Failure Scenarios: known
  Data Model: known
  Notifications: known
  Security: known
  Analytics: n/a
  Dependencies: known
  Acceptance Criteria: partial
schema: 1
intake: quick
questions_left: 0
ui_change: yes
issue: "#596"
understanding_notes:
  Problem: Пользователю нужно сменить статус группы багов без открытия каждой карточки. Девять — размер текущей группы по SRC-001.
  Target Users: Пользователи MarkView, которые меняют статусы багов активного проекта через Issues → Bugs.
  Primary Workflow: Выбрать отдельные строки или все результаты фильтра, указать один целевой статус и применить его. Сортировка сохраняет выбор. Поиск и фильтры исключают из выбора скрытые отчёты. Для смены статуса предусмотрен отдельный выбор рядом с корзиной Fix with AI.
  Permissions: Действие запускает пользователь. Workflow каждого отчёта определяет допустимость перехода. Исключение оформляется в карточке отдельного бага.
  Failure Scenarios: Каждый отчёт обрабатывается независимо. DEC-001 определяет проверку общей причины и объяснение пропуска. DEC-002 определяет учёт сохранённого изменения при сбое записи истории.
  Data Model: Список уже различает отчёты по файлу. Текущий одиночный переход ищет первый файл по видимому ID, поэтому для массового перехода важно различать отчёты и при записи статуса, и при записи истории.
  Notifications: После обновления списка сводка показывает три счётчика, причины по каждому неуспешному отчёту и предупреждение по отчётам с ожидающей записью истории.
  Security: Действуют существующие проверки участника перехода и обязательных условий workflow.
  Analytics: Сводка описывает результат текущей операции. Отдельная продуктовая аналитика вне объёма функции.
  Dependencies: Функция опирается на текущие фильтры и сортировку Issues, статусы проекта, варианты workflow и журнал переходов.
  Acceptance Criteria: Основные сценарии описаны. В актуальном overview.md общая причина уже учтена. Для завершения критериев достаточно отразить принятое решение DEC-002, поэтому дополнительных ответов владельца не требуется.
---

# Bulk Bug Status Changes

## Idea

Select multiple bug reports in the Issues list and apply one workflow status to them in a single action.

## Problem

When nine bugs need the same status change, the user has to open nine reports and repeat the same action in each one.

## Scope

Add bug selection, Select All for the current filtered results, a Change Status action, and a batch result summary to Issues → Bugs.

## Analysis

MarkView/Views/Lifecycle/IssuesListView.swift filters and sorts bug rows, opens individual reports, and exposes the AI basket control. The basket supports collecting multiple reports for Fix with AI and restricts entry to bugs whose work has not started (MarkView/Models/Lifecycle/BugBasket.swift and docs/features/batch-fix-with-ai-for-multiple-bugs/requirements/REQ-001.md). The individual report's status menu calls LifecycleStatusChange (MarkView/Views/Lifecycle/FeaturePanelBugViews.swift and MarkView/Views/Lifecycle/LifecycleStatusChange.swift). The lifecycle coordinator evaluates each requested transition against the report's workflow variant and gathers required evidence (MarkView/Models/Lifecycle/IssueLifecycleCoordinator+Transitions.swift and docs/features/feature-3/requirements/REQ-003.md).

## Assumptions

Made by the AI where the request left a choice open; correct them in the discussion.

- Под редактированием пока имеется в виду смена статуса. Девять багов — пример, а не ограничение.
- Выбор для смены статуса действует в текущем списке и ведётся отдельно от корзины Fix with AI.
- За одно применение выбирается один целевой статус. Исключения из правил workflow оформляются в карточке конкретного бага.

## Preview

[Open the HTML preview](preview/index.html)

## Acceptance Criteria

- [ ] In Issues → Bugs, the user can select nine bug reports, including nonadjacent rows and reports in different statuses, without opening any report. The list shows the selected count and supports deselecting individual rows or clearing the selection.
- [ ] The user can select all bugs in the current filtered results, choose one target status from the active project's bug workflow, and apply it once to the selected reports. The action is unavailable when the selection is empty. Reports outside the selection keep their status.
- [ ] Sorting preserves selection by report identity. Changing the search or filters removes reports outside the new results from the selection and updates the count. Two reports with the same displayed bug ID can be selected and updated independently.
- [ ] MarkView evaluates each selected report against its own workflow rules and evidence requirements. The user can enter one shared reason for the batch. On Apply, MarkView validates it for each report whose transition requires a reason. Allowed changes persist with per-report lifecycle history, which records the shared reason when the successful transition required it. If a report's new status is saved while its history entry is still pending, MarkView continues processing the remaining reports. If a required reason is missing or invalid for a report, its status stays unchanged and the batch summary identifies the report and the specific reason it was skipped. A report already at the target status is counted separately, and a blocked, stale, or failed report does not prevent other eligible reports from updating.
- [ ] After applying, MarkView refreshes the list to show saved statuses and counts each selected report exactly once as changed, already at the target, or could not be updated. Reports whose new status was saved with a pending history entry count as changed. Within the changed total, a warning shows how many reports have pending history and identifies each affected report. Each report that could not be updated is identified with its reason.
