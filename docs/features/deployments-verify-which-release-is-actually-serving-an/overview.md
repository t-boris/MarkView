---
type: feature
id: deployments-verify-which-release-is-actually-serving-an
title: "Deployments: verify which release is actually serving an environment"
status: in-progress
owner: Boris Tsekinovsky
created: 2026-12-07
provenance: "Created by an AI agent through MarkView from MarkView product research, GitHub issue #498"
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
related: project-operations-deploy-install-restart-buttons-from-x
issues: [498]
understanding_notes:
  Problem: Project Operations присваивает статус `dispatched` после успешного завершения команды удалённого запуска. Cockpit может засчитать опубликованный релиз по тегу, содержащему коммит слияния. Фактически обслуживаемую ревизию должна установить проверка среды. [Project Operations](/Users/boris/github.com/MarkView/MarkView/Models/ProjectOps/ProjectOperationsStore.swift:67) · [Cockpit](/Users/boris/github.com/MarkView/MarkView/Models/Cockpit/CockpitDeliveryProbe.swift:137)
  Target Users: Владелец проекта, которому нужно подтвердить, какая ревизия обслуживает трафик в настроенной среде.
  Primary Workflow: По ответу на Q‑001 при обновлении карточки цель определяет последний зарегистрированный деплой этой среды, в том числе выполняющийся.
  Permissions: Получение фактической ревизии предусмотрено в режиме только чтения.
  Failure Scenarios: Старая ревизия отображается как расхождение, недоступная проверка версии даёт неизвестную фактическую ревизию, а провал smoke-проверки исключает подтверждение.
  Data Model: Определены поля карточки и источники обеих ревизий. Результат smoke-проверки относится к конкретному наблюдению версии среды.
  Notifications: Статус и результат проверки доступны на карточке среды.
  Security: Deployments уже проверяет допустимость настроенных команд при обновлении среды. Для новой проверки версии задан режим только чтения. [DeploymentStore.swift](/Users/boris/github.com/MarkView/MarkView/Models/Deployments/DeploymentStore.swift:241)
  Analytics: Метрики использования в рамках задачи не предусмотрены.
  Dependencies: Первая интеграция использует GitHub Deployments и настраиваемую проверку версии. В Deployments уже есть настраиваемые проверки среды, ручное и опциональное автоматическое обновление. [Проверки среды](/Users/boris/github.com/MarkView/MarkView/Models/Deployments/DeploymentModels.swift:89) · [Обновление](/Users/boris/github.com/MarkView/MarkView/Views/Deployments/DeploymentsView.swift:67)
  Acceptance Criteria: REQ‑001 охватывает смену цели при пересекающихся деплоях, расхождение после отправки, недоступность проверки версии, провал smoke-проверки и передачу подтверждения в Cockpit. По формулировке задачи №498 подтверждение среды добавляется как свидетельство для соответствующего критерия Cockpit. [Задача №498](https://github.com/t-boris/MarkView/issues/498)
questions_left: 0
---

# Deployments: verify which release is actually serving an environment

## Idea

After a remote deployment command exits successfully, Project Operations records it as dispatched. A managed Cockpit run can also credit a release from a tag that contains the merge commit. A project owner still needs to know which revision is serving traffic in the target environment.

## Problem

## Scope
