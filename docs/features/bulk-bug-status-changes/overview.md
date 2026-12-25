---
type: feature
id: bulk-bug-status-changes
title: Bulk Bug Status Changes
status: ready
owner: Boris Tsekinovsky
created: 2026-12-25
provenance: Created from the quick feature intake
understanding:
  Problem: unknown
  Target Users: unknown
  Primary Workflow: unknown
  Permissions: unknown
  Failure Scenarios: unknown
  Data Model: unknown
  Notifications: unknown
  Security: unknown
  Analytics: unknown
  Dependencies: unknown
  Acceptance Criteria: unknown
schema: 1
intake: quick
questions_left: 0
ui_change: yes
issue: "#596"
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
- За одно применение выбирается один целевой статус. Допустимые переходы выполняются, а для остальных показывается причина. Исключения из правил workflow оформляются в карточке конкретного бага.

## Preview

[Open the HTML preview](preview/index.html)

## Acceptance Criteria

- [ ] In Issues → Bugs, the user can select nine bug reports, including nonadjacent rows and reports in different statuses, without opening any report. The list shows the selected count and supports deselecting individual rows or clearing the selection.
- [ ] The user can select all bugs in the current filtered results, choose one target status from the active project's bug workflow, and apply it once to the selected reports. The action is unavailable when the selection is empty. Reports outside the selection keep their status.
- [ ] Sorting preserves selection by report identity. Changing the search or filters removes reports outside the new results from the selection and updates the count. Two reports with the same displayed bug ID can be selected and updated independently.
- [ ] MarkView evaluates each selected report against its own workflow rules and evidence requirements. Allowed changes persist with per-report lifecycle history. A report already at the target status is counted separately, and a blocked, stale, or failed report does not prevent other eligible reports from updating.
- [ ] After applying, MarkView refreshes the list and reports how many bugs changed, were already at the target, or could not be updated. Each unsuccessful report is identified with its reason.
