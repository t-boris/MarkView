---
type: bug
id: BUG-170
title: Copilot Cockpit does not show the agent terminal when a step starts
status: done
severity: high
reporter: Boris Tsekinovsky
created: 2026-12-25
provenance: Created from the bug intake
questions:
  - id: BQ-1
    text: Какое действие вы сделали перед тем, как ожидали открытия шага?
    why: От этого зависит, какой путь запуска нужно воспроизвести.
    options:
      - label: Новый запуск
        text: Утвердил план и запустил его из Copilot Cockpit.
      - label: Запуск с шага
        text: Выбрал конкретный шаг плана и запустил с него.
      - label: Продолжение запуска
        text: Продолжил ранее начатый запуск.
      - label: Кнопка Copilot
        text: Открыл GitHub Copilot из панели агентов.
    status: answered
    answer: Продолжение запуска. Продолжил ранее начатый запуск.
  - id: BQ-2
    text: Что видно в Cockpit и в панели Agents, если открыть её вручную после запуска?
    why: Это поможет отличить скрытую панель или неверно выбранную вкладку от сбоя запуска шага.
    options:
      - label: Терминал нужного шага есть
        text: После ручного открытия панели Agents вижу терминал нужного шага.
      - label: Открыт другой агент
        text: В панели Agents виден терминал другого агента.
      - label: Шаг не запустился
        text: Терминала нужного шага нет, а Cockpit показывает ожидание или ошибку.
    status: answered
    answer: Шаг не запустился. Терминала нужного шага нет, а Cockpit показывает ожидание или ошибку.
  - id: BQ-3
    text: Что показывает Cockpit сразу после продолжения запуска и какой терминал выбран, если открыть Agents вручную?
    why: Это определит, нужно ли исправить открытие панели, выбор терминала или запуск самого шага.
    options:
      - label: Виден терминал нужного шага
        text: Cockpit показывает, что шаг выполняется, и после ручного открытия Agents выбран его терминал.
      - label: Виден другой терминал
        text: Cockpit показывает, что шаг выполняется, но после ручного открытия Agents выбран терминал другого шага.
      - label: Терминала нужного шага нет
        text: В Agents нет терминала нужного шага. Если помните, укажите статус шага в Cockpit.
    status: answered
    answer: Settled in the discussion.
issue: "#589"
schema: 1
ready_to_fix: true
issues: []
updated: 2026-12-26
---

# Copilot Cockpit does not show the agent terminal when a step starts

## Summary

Continuing an existing Copilot Cockpit run reportedly left the expected agent step unstarted and its terminal absent. Source review also found a separate terminal-selection defect when parallel agent steps start during continuation.

## Steps to reproduce

1. Open an existing Copilot Cockpit run that can be continued and has an agent step pending. Hide Agents.
2. Use the continuation action Cockpit offers. Record the control label, the target step status, and any banner or error text.
3. If the step does not start, open Agents manually and check whether the target step's terminal exists. The reporter observed waiting or an error in Cockpit and no terminal for the expected step. The original failure conditions are still unknown.
4. For the separate selection defect, continue a run with multiple pending agent steps in the same parallel group. As each step starts, compare its terminal with the terminal selected in Agents, especially when multiple sessions are created before the shared audit snapshot completes.

## Expected

When a continued run starts an agent step, MarkView opens Agents and selects the terminal belonging to that step. If continuation is blocked or the step cannot start, Cockpit displays the specific reason.

## Actual

The reporter continued an existing run. Cockpit showed a waiting or error state, the expected agent step did not start, and opening Agents manually did not reveal its terminal. The exact status and message were not recorded. In a separate source-confirmed scenario, parallel steps can start while Agents displays a different step's terminal.

## Environment

MarkView on macOS, continuing an existing Copilot Cockpit run. Read-only source review against the local origin/main ref at 3c5ecbf336. No live reproduction was performed. The reporter's installed MarkView version, macOS version, and assigned agent are unknown.

## Suspected code

- `MarkView/Models/Cockpit/CockpitSession+ManagedRun.swift:222` — Managed continuation can stop before dispatch if previous processes remain active, the prior workflow cannot stop, or approval is no longer valid. Whether the reporter used this path is unknown.
- `MarkView/Models/Cockpit/CockpitAgentAttempt.swift:81` — Returns specific failures for an unavailable agent or project tools, a mismatched terminal directory, interruption, or PTY startup failure. It awaits the audit snapshot before revealing Agents and starting the terminal.
- `MarkView/Models/Workspace/AITerminalsController.swift:211` — Selects a terminal when it is created, so another attempt can overwrite that selection before the earlier step starts.
- `MarkView/Models/Workspace/WorkspaceManager.swift:391` — Showing Agents changes panel visibility without selecting a specific terminal.
- `tools/cockpit-temporal/host_step.go:43` — Records a host-step failure as an interruption with a reason. This distinguishes a dispatched startup failure from a continuation that never dispatched the step.
- `MarkView/Views/Cockpit/CockpitPauseHandoffCard+Actions.swift:113` — The conditional live Resume action sends `resume`, which `CockpitExecution.control` rejects. Current handoff producers do not offer this action.

## Likely causes

- The reported failure to start remains unconfirmed at the code-path level. A continuation can stop before dispatch, and a dispatched step can fail before it obtains a usable PTY. The available report does not identify which stage was reached.
- The parallel terminal-selection defect follows from the launch order. Each new terminal becomes selected at creation. The attempt then awaits the audit snapshot, during which another attempt can change the selection. When the first attempt resumes, it opens Agents without reselecting its own terminal. This explains a wrong terminal after a successful start, but does not explain the reporter's missing terminal.
- If a live Resume button is available, it sends a command that the execution layer rejects before forwarding it to the coordinator. Current source does not produce the handoff action that displays this button, so its availability in the reported run is unverified.

## Missing information

- The exact continuation control used and the status or banner text shown immediately afterward. These would distinguish a continuation blocker from an agent startup failure.
- The installed MarkView version, assigned agent, and whether the target step was part of a parallel group.

## Agreed

Agreed with the reporter in the discussion; where it differs from the sections above, this list applies.

- The fix covers resuming an existing Copilot Cockpit run.
- When a resumed run starts an agent step, MarkView opens the Agents panel and selects that step's terminal.
- If the agent step cannot start, Cockpit displays the reason.

## Validity check

**Outcome:** Still present on main (checked 2026-12-25).

**Verified against:** `origin/main` @ `3c5ecbf336` (2026-12-25) — Merge pull request #582 from t-boris/feat/ci-performance

**Reason:** A resumed run opens Agents when an agent step starts, but it can still show the wrong terminal when resuming parallel steps. `AITerminalsController.swift` selects each terminal when it is created. `CockpitAgentAttempt.swift` then waits for the shared audit snapshot before opening the panel and starting the terminal. Another step in the resumed group can change the selection during that wait, and opening the panel does not restore the starting step's selection. Cockpit surfaces startup failures, but the cause of the reporter's original failure to start remains unconfirmed.

## Clarifications

**BQ-1** Какое действие вы сделали перед тем, как ожидали открытия шага?
→ Продолжение запуска. Продолжил ранее начатый запуск.

**BQ-2** Что видно в Cockpit и в панели Agents, если открыть её вручную после запуска?
→ Шаг не запустился. Терминала нужного шага нет, а Cockpit показывает ожидание или ошибку.

## Discussion

### Boris Tsekinovsky · 2026-12-25

**BQ-1** Какое действие вы сделали перед тем, как ожидали открытия шага?
→ Продолжение запуска. Продолжил ранее начатый запуск.

### AI · 2026-12-25

Понял. Ошибка возникает при продолжении ранее начатого запуска Copilot.

**Questions:**
- BQ-3 Что показывает Cockpit сразу после продолжения запуска и какой терминал выбран, если открыть Agents вручную?

### Boris Tsekinovsky · 2026-12-25

**BQ-2** Что видно в Cockpit и в панели Agents, если открыть её вручную после запуска?
→ Шаг не запустился. Терминала нужного шага нет, а Cockpit показывает ожидание или ошибку.

### AI · 2026-12-25

При продолжении запуска шаг не стартовал, и его терминала не было даже при ручном открытии панели Agents. Точная причина пока неизвестна. При проверке исправления нужно убедиться, что при успешном старте открывается терминал нужного шага, а если шаг не может стартовать, Cockpit показывает причину. После вашего подтверждения баг можно передать в разработку.

## Original description

Я запускаю Copilot, и он должен меня открыть в каком-то шаге агента, и он вообще не открывает это. То есть так меня выполняет датя.

## "Lifecycle blocker"

Resolved on 2026-12-26. BUG-170 was fixed in merged pull request 593 (commit 3159ed43) and released in v7.82.0; its GitHub issue #589 is closed as completed. The normal in-progress -> done transition was retried once after BUG-173 was merged (pull request 603, merge commit 0152ed6b) and released in v8.3.1, and the running MarkView (8.3.0, without that fix) still refused it because it reads the shared Validity check baseline "pull request #582" as a linked GitHub issue. On the supervisor's decision the status is written directly as done, with this reason; the Validity check section is unchanged.
