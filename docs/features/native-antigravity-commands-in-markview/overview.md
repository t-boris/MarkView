---
type: feature
id: native-antigravity-commands-in-markview
title: Native Antigravity Commands in MarkView
status: backlog
owner: Boris Tsekinovsky
created: 2026-12-07
provenance: Created from the feature intake
understanding:
  Problem: known
  Target Users: known
  Primary Workflow: known
  Permissions: known
  Failure Scenarios: known
  Data Model: n/a
  Notifications: n/a
  Security: partial
  Analytics: n/a
  Dependencies: partial
  Acceptance Criteria: partial
schema: 1
understanding_notes:
  Problem: Нужно сопоставить команды `agy` с текущим поведением MarkView и найти применение неиспользуемым возможностям. Существующее требование к охвату аудита остаётся достаточным.
  Target Users: Пользователи MarkView, которые запускают Antigravity для исследований, ревью или реализации в Cockpit.
  Primary Workflow: Первый выпуск охватывает исследования и ревью, а также утверждённые шаги Cockpit с независимыми частями работы.
  Permissions: Пользователь выбирает Swarm для каждого запуска. В Cockpit действуют утверждение плана, явный старт и разрешения на делегирование.
  Failure Scenarios: Пользователь видит причину сбоя запуска. После прерывания Cockpit ждёт подтверждения остановки участников с правом записи, прежде чем разрешить повтор.
  Data Model: Для спецификации достаточно существующих сущностей запуска и шага. Доску предоставляет Antigravity.
  Notifications: Статус и ошибки отображаются в рамках запуска. Отдельные уведомления не требуются.
  Security: Границы доступа заданы текущими сценариями. Нужно подтвердить, что нативные участники Swarm соблюдают их в обоих сценариях.
  Analytics: Повышенный расход квоты учитывается через явный выбор режима. Новые метрики не требуются.
  Dependencies: Фоновый профиль Antigravity отключает slash-команды. Совместимый профиль, нативный статус и подтверждение остановки участников ещё предстоит проверить сквозным запуском.
  Acceptance Criteria: Критерии аудита и Swarm можно зафиксировать сейчас. Остаётся одно решение владельца после аудита — какие дополнительные действия войдут в выпуск.
questions_left: 1
issue: "#499"
ui_change: yes
---

# Native Antigravity Commands in MarkView

## Idea

Audit the Antigravity CLI capabilities available to MarkView, identify where MarkView already invokes native commands, and use the appropriate native command when it improves an existing workflow. Make `/swarm` the first native integration targeted for the release, supporting eligible read-only research and review work and eligible approved Cockpit implementation steps in each workflow family that passes end-to-end verification.

## Problem

MarkView already uses several native Antigravity commands, but the project has no current inventory that maps the client’s command surface to actual MarkView entry points, equivalent behavior, and integration opportunities. In particular, MarkView currently asks Antigravity to delegate through `invoke_subagent` and has no managed Swarm launch. Google documents `/swarm <task>` as a preview that runs named workers with a shared board and increased quota use. The local `agy` 1.5.25 changelog confirms `/swarm` and `/swarm board`. An end-to-end MarkView Swarm run remains unverified. https://antigravity.google/docs/swarm/

## Scope

In scope. Audit the installed Antigravity CLI and its documented command surface, map current MarkView use, assess every unused capability, and integrate native Swarm in the first release into every existing manually initiated research and review workflow for which the audit confirms that Swarm workers preserve read-only workspace access and existing file, source, and web-access limits, that MarkView can return the result through the workflow’s existing interface, and that the operator can access the run’s native status and `/swarm board`. A research or review workflow whose launch context cannot expose the native board does not offer Swarm. Target native Swarm for eligible approved Cockpit implementation steps as well. Verify both uses end to end under their respective controls before release, and ship Swarm only in the workflow families that pass. An empty list of research and review workflows, or the absence of Swarm in Cockpit, is an acceptable release outcome; the audit records the reason for each family not included. Include the additional native actions the owner approves after reviewing the audit. The local `agy --help` identifies unused top-level candidates such as `acp`, `agent`/`agents`, `conversations`, `plugin`/`plugins`, `remote-control`, `mic-serve`, `install`, `update`, `usage`, `help`, and `changelog`. Candidate uses include session recovery through `conversations list`, release diagnostics through `changelog`, and MCP maintenance through `mcp enable` and `disable`. The audit also covers documented slash commands and checks launch-profile compatibility before proposing direct invocation. Out of scope. Integrating every command, recreating Antigravity’s Swarm board, changing other assistants, and automating desktop-app or IDE-only commands. https://antigravity.google/docs/cli/reference/ https://antigravity.google/docs/slash-commands/

## Existing behaviour

- MarkView uses Antigravity’s native `/goal` for feature handoffs, single and batch bug fixes, and explicit goals sent through `markview_agent_send`. For parallel work it asks the agent to use `invoke_subagent` in the prompt. No MarkView-managed `/swarm`, `/swarm board`, or `/run-workflow` invocation was found. The provider records that `/run-workflow` script approval depends on the permission preset. (`MarkView/Models/AI/Providers/AntigravityProvider.swift:12`)
- MarkView starts interactive `agy` sessions with the selected `--model` when set, `--continue` when resuming, and `--dangerously-skip-permissions` under the existing terminal profile. It does not automatically run `agy update` for Antigravity. (`MarkView/Models/Workspace/AITerminalsController.swift:94`)
- Assistant discovery uses `agy --version`. The sign-in action opens `agy` interactively. Antigravity has no dedicated MarkView authentication status arguments. (`MarkView/Models/AI/AIAssistants.swift:299`)
- Standard background requests use `agy` print mode with streamed JSON input and output, sandbox and permission settings, and `--disable-slash-commands`. The provider can pass model, effort, schema, and additional readable folders for applicable requests. The current Antigravity integration does not use `agy acp`. (`MarkView/Models/AI/Providers/AntigravityProvider.swift:80`)
- MarkView discovers account models with `agy models` and fetches quota with the native slash command `/usage` in a separate bounded JSON print run. It does not use the `agy usage` subcommand. Session activity comes from local Antigravity conversation summaries. (`MarkView/Models/AI/Providers/AntigravityProvider.swift:186`)
- MarkView registers its MCP servers with `agy mcp list`, `add`, and `remove`. It enables and disables servers through Antigravity’s local configuration adapter. The client’s `agy mcp enable` and `disable` subcommands are available candidates for replacing that direct configuration change. (`MarkView/Models/AI/Providers/AntigravityProvider.swift:44`)
- Cockpit already requires plan approval and explicit start for managed implementation. It runs steps in dependency order and permits delegation within an approved step only under the selected profile’s controls. Outstanding delegated work must be accounted for before the step can succeed. (`docs/features/agent-aware-implementation-runs/requirements/REQ-002.md:27`)

## Preview

[Open the HTML preview](preview/index.html)
