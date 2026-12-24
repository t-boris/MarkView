---
type: feature
id: assistant-questions-as-notifications-answered-from-markview
title: Assistant questions as notifications, answered from MarkView
status: in-progress
owner: Boris Tsekinovsky
created: 2026-12-24
provenance: Created by an AI agent through MarkView from Owner, dictated 2026-12-24
understanding:
  Problem: known
  Target Users: known
  Primary Workflow: known
  Permissions: n/a
  Failure Scenarios: known
  Data Model: partial
  Notifications: known
  Security: partial
  Analytics: n/a
  Dependencies: partial
  Acceptance Criteria: known
schema: 1
ui_change: yes
priority: high
understanding_notes:
  Problem: Вопрос фоновой работы без терминала никто не видит; работа ждёт или угадывает.
  Target Users: "Человек, работающий в MarkView с ассистентами: терминал, шаг Cockpit, фоновые вызовы."
  Primary Workflow: Ассистент задаёт вопрос через один инструмент → уведомление в окне (и системное, если окно не на переднем плане) → ответ в MarkView → ответ возвращается ассистенту. Заметки о ходе — одна строка состояния на работу.
  Permissions: Один пользователь, разграничения прав нет.
  Failure Scenarios: Фоновый вызов через 10 минут продолжает по своей рекомендации; терминал и Cockpit ждут без срока. Остальные краевые случаи (поздний ответ, закрытие приложения во время ожидания) — на ревью и исполнителя.
  Data Model: "Вопрос несёт имя работы, рекомендацию (обязательна для фоновых вызовов) и состояние: ждёт / отвечен / решён без ответа. Формат и хранение решает исполнитель."
  Notifications: "Уведомлениями становятся вопрос и завершение работы; заметки о ходе — нет. Факт проекта: завершение работы терминала уже даёт системное уведомление (notifyFinished), если оно включено в настройках."
  Security: Отдельных требований не заявлено; инструмент доступен только вызовам, запущенным самим MarkView (моё допущение, не подтверждено).
  Analytics: Не требуется.
  Dependencies: Опирается на существующий автопилот Cockpit и общий уровень одноразовых вызовов; как именно инструмент подключается к вызову — решение исполнителя.
  Acceptance Criteria: Критерии записаны в REQ-001…REQ-003 и новом требовании о строке состояния.
questions_left: 0
---

# Assistant questions as notifications, answered from MarkView

## Idea

Problem: an assistant working in MarkView sometimes needs to ask the person something or report how it is going, and some assistants run in the background with no visible terminal, so the question is never seen and the work waits or guesses. Scope: one notification mechanism in MarkView: an assistant (a visible terminal, a Cockpit step, or a background call such as the Audit or a presentation being generated) can post a question or a progress note; MarkView shows a question as a notification in the window (and as a system notification when the window is not in front), the person answers there, and the answer is delivered back to that assistant, including one that has no terminal. A question from a Cockpit step with autopilot on goes to autopilot first; what autopilot defers to the owner is parked, the run finishes, and one informational notification says how many items wait and opens the finished run (it has no answer field; a deferred item is answered by reopening the parked steps as a new plan). Also: long background work reports from time to time that it is alive and what it is doing, as a single status line per work in the MarkView window that each new note replaces, not as a notification; the completion of a work that posted a progress note or asked a question is a notification (finished, failed with the reason, or cancelled, each a distinct kind); a call that did neither ends silently. Settled: every one-shot background call can ask; a question from a background call without a terminal, unless it is marked owner-only, waits a configurable time (10 minutes by default), then the assistant proceeds on the recommendation it sent with the question and the assumption is shown in the notification and in the result; questions from a visible terminal or a Cockpit step without autopilot wait for the person with no time limit; items deferred by autopilot do not block the run; a question marked owner-only from a background call needs no recommendation and waits for the person with no time limit, the work staying paused until the person answers or dismisses it; MarkView gives an assistant two tools, ask and progress note; a question carries its text, an optional list of options and a recommendation, and MarkView determines the asker type itself. Open: how the owner-only mark is expressed in the ask tool, how MarkView recognises input in the terminal or step conversation as the answer to a pending question.

## Problem

## Scope

## Preview

[Open the HTML preview](preview/index.html)
