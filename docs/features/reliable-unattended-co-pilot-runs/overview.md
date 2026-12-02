---
type: feature
id: reliable-unattended-co-pilot-runs
title: Reliable Unattended Co-Pilot Runs
status: in-progress
owner: Boris Tsekinovsky
created: 2026-12-02
provenance: Created from the feature intake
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
  Acceptance Criteria: known
schema: 1
understanding_notes:
  Problem: "В журнале BrokerFabric подтверждены два события: шаг 11 остановился из-за недостающего подтверждения, а продолжение началось с шага 1. Причина возврата не установлена."
  Target Users: Владельцы проектов, запускающие Cockpit на несколько часов или на ночь без наблюдения.
  Primary Workflow: Проверка перед стартом, утверждение плана с возможностью делегировать замены, восстановление, проверка результата или пауза с продолжением того же прогона.
  Permissions: Ответ B разрешает явное делегирование равноценных замен. Действующие отдельные подтверждения сохраняют силу, включая утверждение точного плана для QA в продакшене.
  Failure Scenarios: Требования покрывают недоступные предпосылки, неудачные попытки восстановления, потерю актуальности подтверждений и неизвестные последствия прерванного шага.
  Data Model: Cockpit хранит план, утверждение, состояние шагов и хронологию. Для замены достаточно определить, что она и основание для неё сохраняются в истории того же прогона.
  Notifications: Cockpit уже показывает паузы и результаты в хронологии и уведомлениях macOS. REQ-003 определяет, какую информацию получает владелец при паузе.
  Security: Замены подчиняются действующим ограничениям шага и правилам подтверждения. Делегирование не расширяет полномочия.
  Analytics: Критерии проверяют поведение отдельных прогонов. Сбор метрик в объём функции не входит.
  Dependencies: Предварительная проверка учитывает разрешения, инструменты, рабочую копию и предпосылки. Выполнение при закрытом приложении или спящем Mac вне рамок функции.
  Acceptance Criteria: Сценарии различают выданное и отсутствующее делегирование, проверяют границы замены, сохранение результатов и завершение по исходным критериям.
questions_left: 0
issue: "#484"
---

# Reliable Unattended Co-Pilot Runs

## Idea

Co-Pilot должен доводить длительный запуск до проверенного результата, пока владелец проекта недоступен. До старта он сверяет план с разрешениями и доступными ресурсами. При сбое он сам использует допустимые способы восстановления, а при реальной зависимости от человека сохраняет прогресс и показывает, что нужно для продолжения.

## Problem

Co-Pilot может принять план, выполнимость которого выясняется только на позднем шаге, и передать владельцу проблему, которую мог бы решить в пределах уже выданных разрешений. В BrokerFabric журнал подтверждает две разные проблемы: шагу 11 не хватило обязательных подтверждений, а при возобновлении Co-Pilot вернулся к шагу 1. Возможное объяснение повтора — проверка основной рабочей копии вместо утверждённой рабочей копии запуска. Код допускает такое расхождение, но журнал не подтверждает, что именно оно вызвало повтор. Запрет на создание багов в этом запуске не сработал: создание было разрешено.

## Scope

Входит: обычные и управляемые прогоны Cockpit, проверка выполнимости до старта, автоматическое восстановление, понятная пауза и продолжение того же прогона. Вне рамок: расширение разрешений без утверждения, изменение обязательных критериев, прямые сессии в терминале и выполнение при закрытом приложении или спящем Mac.

## Existing behaviour

- The planner receives the run controls and is instructed to flag unavailable outcomes, find alternatives, and avoid depending on a person mid-run. It supports bounded prerequisite recovery, but the approval path has no general check that each required action is feasible under the effective controls. (`MarkView/Models/Cockpit/CockpitPlanning.swift`)
- Cockpit enforces bug filing, bug fixing, and deployment controls on MarkView tool calls. Shell edits are audited after the step in `CockpitStepAudit.swift`. Managed implementation, repair, and verification steps have distinct source-write rules. (`MarkView/Models/Cockpit/CockpitStepPolicy.swift`)
- The supervisor answers questions raised by step agents using read-only project access. Its answers stay within the approved plan and controls. The run records those exchanges. (`docs/features/copilot-cockpit/decisions/DEC-026.md`)
- A failed prerequisite can run its configured bounded recovery and be checked again. A failed non-prerequisite is recorded and the workflow continues. A recovery attempt that itself fails can pause the run with attempts remaining. CI already has a dedicated recovery path under BUG-129. (`tools/cockpit-temporal/workflow.go`)
- The live failure screen can show the agent's requested input, submit it and retry, or open Plan. Interrupted runs offer continuation choices. The existing run timeline and macOS notifications surface pauses and outcomes. (`MarkView/Views/Cockpit/CockpitRunScreen.swift`)
- Managed runs resume at the first step unsupported by current evidence. `CockpitSession.swift` checks for surviving delegate processes before resuming. `CockpitDeliveryProbe.swift` reads the checkout supplied to it, and the branch prerequisite compares that checkout's current branch with the approved branch. (`MarkView/Models/Cockpit/CockpitManagedRun.swift`)
- On 2026-12-01, the managed run failed at step 11 of 22. The step requested authorization for read-only broker qualification or equivalent redacted evidence. Bug filing and fixing were enabled. The history then records a continuation from step 1, re-verification of earlier work, and a stop while step 8 was running. Step reports distinguish the approved feature worktree from the main checkout. The saved run does not record which branch the resumption probe observed. (`/Users/boris/github.com/broker-fabric/.dde/cockpit/runs/482EC492-94D4-4BD8-B8D3-EA5CD4C86BA9.json`)
