---
type: feature
id: cockpit-continue-an-approved-run-until-its-success
title: "Cockpit: continue an approved run until its success criteria are verified"
status: in-review
owner: Boris Tsekinovsky
created: 2026-12-07
provenance: "Created by an AI agent through MarkView from MarkView product research, GitHub issue #494"
understanding:
  Problem: known
  Target Users: known
  Primary Workflow: known
  Permissions: known
  Failure Scenarios: known
  Data Model: known
  Notifications: known
  Security: known
  Analytics: known
  Dependencies: known
  Acceptance Criteria: known
schema: 1
related: reliable-unattended-co-pilot-runs
issues: [494]
understanding_notes:
  Problem: "В описании зафиксированы два воспроизведения на v7.26.0. Код подтверждает обе причины: выбор первой непустой альтернативы до проверки истории попыток и поиск признаков авторизации по подстроке. [CockpitRecoveryAndSubstitution.swift](/Users/boris/github.com/MarkView/MarkView/Models/Cockpit/CockpitRecoveryAndSubstitution.swift:265)"
  Target Users: Владельцы проектов, которые утверждают план Cockpit и оставляют запуск работать без наблюдения. Владелец подключается, когда требуется его действие.
  Primary Workflow: Сейчас Temporal завершает исполнение после последнего шага, а проверка формирует отдельный итоговый вердикт. По описанию функции устранимый пробел должен запустить сбор доказательств или разрешённое исправление с повторной проверкой в том же запуске. [workflow.go](/Users/boris/github.com/MarkView/tools/cockpit-temporal/workflow.go:738) · [CockpitReconciliationAndCompletion.swift](/Users/boris/github.com/MarkView/MarkView/Models/Cockpit/CockpitReconciliationAndCompletion.swift:341)
  Permissions: Действуют утверждённый план, текущие разрешения и остаток лимитов. Эквивалентная замена шагов требует явного делегирования. Отдельные подтверждения для QA в production сохраняются. [REQ-002](/Users/boris/github.com/MarkView/docs/features/reliable-unattended-co-pilot-runs/requirements/REQ-002.md:20)
  Failure Scenarios: Согласованы остановка при исчерпании лимита, невыясненных внешних последствиях, реальном запросе авторизации или необходимости нового согласования. Владелец получает причину, перечень попыток и конкретное действие. Сбой необязательного шага допускает продолжение независимой работы. [REQ-002](/Users/boris/github.com/MarkView/docs/features/reliable-unattended-co-pilot-runs/requirements/REQ-002.md:24) · [REQ-003](/Users/boris/github.com/MarkView/docs/features/reliable-unattended-co-pilot-runs/requirements/REQ-003.md:24)
  Data Model: При продолжении сохраняются идентификатор запуска, история и доказательства с исходными привязками к плану и сборке. Результаты, утратившие силу, перепроверяются. [REQ-004](/Users/boris/github.com/MarkView/docs/features/reliable-unattended-co-pilot-runs/requirements/REQ-004.md:25)
  Notifications: Cockpit уже уведомляет владельца о паузах и завершении и учитывает итоговый вердикт. В описании функции дополнительных уведомлений нет. [CockpitRun.swift](/Users/boris/github.com/MarkView/MarkView/Models/Cockpit/CockpitRun.swift:857)
  Security: Внешнюю авторизацию выполняет уполномоченный человек. Перед повтором прерванного действия с возможными внешними последствиями Cockpit сверяет его результат и при сохраняющейся неопределённости ждёт решения владельца. [REQ-003](/Users/boris/github.com/MarkView/docs/features/reliable-unattended-co-pilot-runs/requirements/REQ-003.md:26) · [REQ-004](/Users/boris/github.com/MarkView/docs/features/reliable-unattended-co-pilot-runs/requirements/REQ-004.md:26)
  Analytics: "Черновик задаёт две метрики оценки: подтверждённые завершения без участия владельца и паузы, устранённые одним повтором. [REQ-001](/Users/boris/github.com/MarkView/docs/features/cockpit-continue-an-approved-run-until-its-success/requirements/REQ-001.md:27)"
  Dependencies: Работа опирается на существующие исполнение в Temporal, восстановление, проверку результата и механизм продолжения того же запуска.
  Acceptance Criteria: Черновик уже описывает однократную попытку B с перепроверкой исходного условия, оба исхода классификации авторизации, восстановление после финальной проверки и продолжение того же запуска после ответа владельца. Принятое правило успеха требует доказательств по всем утверждённым критериям, обязательным проверкам и действиям по доставке. [REQ-001](/Users/boris/github.com/MarkView/docs/features/cockpit-continue-an-approved-run-until-its-success/requirements/REQ-001.md:21) · [REQ-005](/Users/boris/github.com/MarkView/docs/features/reliable-unattended-co-pilot-runs/requirements/REQ-005.md:20)
questions_left: 0
---

# Cockpit: continue an approved run until its success criteria are verified

## Idea

An unattended run can hand work back to its owner while a permitted next action remains. Two recovery decisions were reproduced against v7.26.0. With a primary remedy and alternatives A and B, the planner can pause after the primary and A fail even though B and one attempt remain. Given “No credentials are required. The lint check failed.” it can classify the failure as requiring external authorization.

The same gap appears at the end of a plan. The completion verifier can list missing evidence after the workflow has finished advancing steps. Feed actionable items back into the same run while its existing approval and limits allow.

## Problem

## Scope
