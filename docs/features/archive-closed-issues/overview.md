---
type: feature
id: archive-closed-issues
title: Archive Closed Issues
status: in-progress
owner: Boris Tsekinovsky
created: 2026-12-25
provenance: Created from the quick feature intake
understanding:
  Problem: known
  Target Users: known
  Primary Workflow: known
  Permissions: n/a
  Failure Scenarios: known
  Data Model: known
  Notifications: n/a
  Security: n/a
  Analytics: n/a
  Dependencies: known
  Acceptance Criteria: known
schema: 1
intake: quick
questions_left: 0
ui_change: yes
issue: "#597"
understanding_notes:
  Problem: Владелец подтвердил, что накопившиеся закрытые issues мешают просмотру списка, и попросил возможность убирать старые записи в архив.
  Target Users: Пользователи панели Issues в MarkView, где вместе отображаются задачи и баги проекта.
  Primary Workflow: Черновик задаёт ручное архивирование одной или нескольких закрытых записей из Current. В Archive запись можно найти, открыть и вернуть в Current. Возраст записи пользователь оценивает сам.
  Permissions: Для действий в панели Issues отдельные роли и права не предусмотрены.
  Failure Scenarios: По черновику, когда MarkView обнаруживает переоткрытие, запись возвращается в Current. После повторного закрытия она остаётся там до явного архивирования.
  Data Model: Критерии требуют сохранять принадлежность к Archive отдельно для каждого проекта между запусками, сохраняя ID, путь, статус и ссылки записи. Хранение архива как локальной настройки указано в черновике как допущение AI. У панели уже есть такой прецедент для фильтра и сортировки.
  Notifications: Уведомления за пределами панели не входят в сценарий.
  Security: Функция меняет видимость записей в списках панели. Прямые ссылки остаются доступны на прежних условиях.
  Analytics: Для функции не заданы метрики или события аналитики.
  Dependencies: В коде панели закрытость определяется по роли статуса в workflow проекта, а для статусов без роли действуют правила по имени. Поиск и сортировка уже есть. GitHub Sync получает все записи проекта независимо от фильтра панели.
  Acceptance Criteria: Черновик покрывает Current и Archive, одиночное и массовое архивирование, восстановление, перезапуск, переоткрытие, прямые ссылки и GitHub Sync. Требования можно оформить без дополнительных вопросов.
---

# Archive Closed Issues

## Idea

Let users move selected closed issues out of the main list and find or restore them in a dedicated Archive view.

## Problem

As closed issues accumulate, browsing the Issues sidebar takes longer. The Closed filter still shows the entire closed backlog, including records the user rarely needs.

## Scope

Add Current and Archive views to the Issues sidebar, single-item and bulk archive actions for closed records, and a restore action. Reuse the project's existing closed-status rules and the sidebar's search and sorting.

## Analysis

The Issues sidebar lists project features and bugs from Markdown and applies text, status, type, and sort controls. Its default filter includes closed records, and Closed has no separate archive view. The existing feature status `archived` counts as closed, while the bug workflow uses `fixed` and `closed`. The sidebar also runs GitHub Sync against the full project inventory. See `docs/features/issues-panel-status-filters-sorting-status-display-and/requirements/REQ-001.md`, `MarkView/Views/Lifecycle/IssuesListView.swift`, `MarkView/Models/Lifecycle/IssueListing.swift`, and `MarkView/Models/Lifecycle/FeatureStore.swift`. The Git tab has a separate GitHub Issues list in `MarkView/Views/Git/GitHubIssuesView.swift`.

## Assumptions

Made by the AI where the request left a choice open; correct them in the discussion.

- Issues means the MarkView project sidebar and covers both features and bugs.
- Users decide which closed records are old enough to archive. The first version uses manual selection with no age threshold or automatic archival.
- Archive membership is a local, per-project preference independent of the record's lifecycle status.

## Preview

[Open the HTML preview](preview/index.html)

## Acceptance Criteria

- [ ] The Issues sidebar opens in the Current view. Both its default list and its Closed filter exclude archived records. Existing records remain in Current until explicitly archived.
- [ ] A user can archive one closed feature or bug from its row, or archive multiple selected closed records together. A bulk action affects only the selected eligible records. Open and in-progress records cannot be archived.
- [ ] The Archive view lists archived features and bugs in their respective sections. Users can search, sort, open, and restore records there. Restoring a record returns it to Current with its existing lifecycle status.
- [ ] Archive membership survives an app restart and is scoped to the current project. If MarkView detects that an archived record has reopened, it returns the record to Current. Closing it again requires an explicit Archive action to hide it.
- [ ] Archiving and restoring preserve record IDs, Markdown paths, lifecycle statuses, and links. Archived records remain available to direct links and are included in the existing GitHub Sync.
