---
type: feature
id: code-organism-atlas
title: Code Organism Atlas
status: in-progress
owner: Boris Tsekinovsky
created: 2026-12-12
provenance: Created by an AI agent through MarkView from Boris Tsekinovsky, product design discussion, 2026-12-12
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
related: code-organism
updated: 2026-12-12
understanding_notes:
  Problem: Существующая карта показывает группы модулей и возможные связи. Цель атласа — объяснить, почему код объединён в орган, что пересекает его границу и какие шаги конкретного вызова можно восстановить.
  Target Users: Основной пользователь — разработчик, который впервые изучает репозиторий. Разработчик, знакомый с архитектурой команды, также может закрепить границы органов в проекте.
  Primary Workflow: "В X-Ray → Organism предусмотрены три точки входа: открыть орган и его клетки, проследить систему на той же карте или выбрать вызов и пройти по его шагам."
  Permissions: Исследование читает исходники. Разработчик явно применяет изменения группировки к атласу проекта. Симуляция использует заданные данные и моделирует внешние операции без реальных побочных эффектов.
  Failure Scenarios: Критерии различают неизвестную цель вызова, пробел в записи и наблюдаемую операцию без точной привязки к коду. Неоднозначный перенос закреплённого участника требует проверки.
  Data Model: У поведенческой единицы один домашний орган. Выражение может участвовать в нескольких системах, а повторные вызовы одной функции представлены отдельными шагами. Для значений и связей указаны происхождение и точность.
  Notifications: Внешние уведомления для этого сценария не требуются.
  Security: Критерии требуют обозначать скрытые значения и исключать из журналов содержимое приватных документов и заголовки с учётными данными.
  Analytics: Размер кода и связи между органами входят в сам атлас. Сбор статистики использования в объём функции не входит.
  Dependencies: В коде уже есть группировка модулей, анализ рабочего дерева и Git-ревизий, привязка публикаций и подписок к исходникам, воспроизведение и сравнение записей на одном снимке.
  Acceptance Criteria: Черновики REQ-001–022 задают проверяемые результаты для всех четырёх этапов. Например, в сценарии Orders → Risk через NATS передаются байты ID, сумма остаётся в Orders, а наблюдаемое получение требует события записи. Дополнительных вопросов владельцу для подготовки спецификации нет. Статус DEC-001–004 остаётся proposed.
questions_left: 0
---

# Code Organism Atlas

## Idea

Open X-Ray → Organism on an unfamiliar repository. A developer should be able to explain what the application does, what belongs together, how the parts cooperate, what crosses each boundary and what happened to a particular input. The atlas gives the developer three ways into the same code: select an organ for its responsibility, select a system for its participants throughout the body, or select a call for its causal history.

The existing [Code Organism](../code-organism/overview.md) supplies the live source model, working-tree and revision views, protocol channels, message bus analysis and recording playback. Select an organ by its shell, label or outline row. Its cutaway shows behavioral cells and a separate list of source files (REQ-003). Open **Roles in this file** on `services/risk/main.go` to distinguish a registration, handler and publication. In the handler cell, **Update exposure** groups the conversion and call with the write in `ledger/book.go`. **Why here?** lists supporting sites and precision. **Size and coupling** counts unique participants and exposes each contribution. A plus sign marks a lower bound. The 7.44.0 analyzer recognizes direct Go calls and simple package map writes in straight-line code. A conditional or shadowed write stays unresolved. Less precise sites retain function, file or module scope. Independent entry points with separate state and outputs can suggest a split. A call across modules serving one state update can suggest a merge. These previews leave ownership unchanged. The editor keeps display names separate from source identities. The boundary editor (REQ-002) applies project rules to the selected snapshot. See **Edit project boundaries** below. Its ports and internal links refer to the selected snapshot. DEC-001 through DEC-006 are accepted. The historical boundary and recorded payload questions in F-001 and F-002 are resolved by DEC-005 and DEC-006. A primary system label describes a module's role. A signal hop describes reachability. The atlas locates each system in code and reconstructs calls at the available precision.

### Edit project boundaries

Select an organ and choose **Edit boundaries**. Rename it, split out a subset, merge it into another organ, move modules or extract a shared component. A member is a module. Its files, functions and cells move together. Choose **Preview changes** to see the affected groups and connections, including calls that become internal. **Apply** saves that preview. The outline, shells, ports, counts and membership evidence all read the resulting groups.

Open **Saved rules** in the editor to remove one change and preview the current inference. A later move replaces the assignment for the selected members only. Missing module paths stay unresolved even if there is a similarly named candidate. **Review boundary references** lets the developer choose a replacement and preview it. Modules without an assignment keep the analyzer's suggestion.

Rules live under `.dde/organism/boundaries/` in the project. A live rebuild matches exact module identities across the production and all-files views. A new local capture keeps a copy of the live rules. A commit or saved capture uses only its own rules. A recording retains its snapshot's rules at import, including an empty set. Older recordings use the rules of their bound snapshot. **Project-defined** and **Inferred** identify each boundary. Select a recorded child span to read the same internal or crossing classification on the map and timeline (DEC-005).

### Read the body at three scales

| Scale | What the developer sees | What selection opens |
| --- | --- | --- |
| Whole application | Solid, labeled organs with their principal boundaries and neighbors. A summary shows production code size, entry points, known external peers, communication mechanisms and analysis coverage. | Select the organ surface or label to see its purpose, members, grouping evidence, inbound and outbound ports, dependencies and state. |
| Open organ | A cutaway with cells arranged inside. Interface sites remain on the perimeter. Related external routes remain identifiable at the edge of the focus. | Select a cell for its trigger, responsibility, internal operations and outputs. Select a port to see what crosses it, who can use it and its source. |
| Inside a cell | Receptors, outgoing ports, private types, state and groups of functions that cooperate on a named job. | Pick a role or an individual expression and open the exact supported source. One file can contribute to several parts. Breadcrumbs lead back to the same context. |

For a team-defined boundary, the developer can inspect an inferred split, merge or reassignment, see its effect on membership and then pin it to the project. Shared infrastructure retains an identity that many organs can depend on. Counts disclose their members so the developer can investigate why a small component has many consumers or why a large one has a narrow interface. [Automatic boundaries](requirements/REQ-001.md) · [Author curation](requirements/REQ-002.md) · [Organ selection and cutaway](requirements/REQ-003.md) · [Cells and internal parts](requirements/REQ-004.md) · [Size and coupling](requirements/REQ-005.md) · [Source evidence](requirements/REQ-006.md)

### Look through the body one system at a time

In 7.46.0, open **Systems** in X-Ray → Organism. Each of the six views lists the participating organs, roles, external endpoints and gaps in the selected snapshot. **Module roles** retains all nine primary classifications. **Arrange by Systems** groups modules by that classification. The overlay controls keep the current arrangement and camera. **Full anatomy** clears the overlays and focus.

Open a copy of the [shop fixture](../../../Tests/Fixtures/OrganismSystems) and select **Transport** → **POST /inventory**. Add **Contracts**. Pick the arrow for the request and response or the diamond for the `OrderRequest` definition, fields and uses. The typed bridge leads to `EditorMessage.AddOrder`. The gRPC client consumes `Result` and the service implementation is unknown. Under **Foundation and contracts**, open **Foundation Backbone** and follow `Normalize` to its two callers. In the checkout cutaway, the `send` cell shows the local `Preview` type. An import or a private type reference alone establishes neither an inter-organ contract nor an execution step.

Open the bundle of four NATS routes. The `stock.*` registration can receive both `stock.new` and `stock.old`. For `stock.new`, the `jobs.fast` group can also deliver to one of `reserve` and `backfill`. The independent subscription has its own branch. The dynamic topic stays unresolved. Each candidate opens the source of its publication, registration and known handler. Observed receipt requires evidence in a recording.

The index recognizes direct Go calls and selected source forms for HTTP, Swift and JavaScript bridge messages, protobuf services, IPC, queues and subscriptions. It marks unresolved peers, handlers, response paths and routing rules. REQ-007 through REQ-010 and REQ-012 are implemented. Protection markers use individual check sites (REQ-015).

The developer selects a system from the atlas and sees its route through organs in their familiar positions. A second selection can superimpose another system, for example the wire contract over its transport. A module can have one primary architectural role while its receptors, calls, data and checks participate in several systems. The system inspector explains the role of each participant and points to the supporting code. [Participation across organs](requirements/REQ-007.md) · [Overlays and selection](requirements/REQ-008.md)

| View in the atlas | How it reads | A question it answers |
| --- | --- | --- |
| Transport · circulation | Directed vessels meet at ports. A bus opens into subjects, senders and eligible subscriptions. HTTP, gRPC, bridge and IPC crossings identify both ends where known. | How does this operation reach the next organ, and who else could receive it? [Crossings](requirements/REQ-009.md) · [Event routing](requirements/REQ-010.md) |
| Control and execution · nervous system | Call lines, switches and separate lanes reveal dispatch, branches, returns, asynchronous work and resumption. | Which operation decides what happens next? [Control paths](requirements/REQ-011.md) |
| Foundation and contracts · skeleton and joints | The backbone shows structural support. A joint shows the contract linking specific organs. Opening a cell reveals its private types. | Who supplies this interface, who depends on it and which data actually fit through it? [Structure and contracts](requirements/REQ-012.md) |
| State and data · storage and exchange | Named resources identify memory, files, caches and tables. Directional read and write markers meet at the resource. | Who owns this value, who changes it and what connects a later read to a particular write? [State and causality](requirements/REQ-013.md) |
| External exchange · respiratory system | Surface ports connect a local organ to a named external participant. | What enters or leaves this repository, in which direction and format, and where does local knowledge end? [External exchange](requirements/REQ-014.md) |
| Protection · immune system | Guards appear at the specific receptor, operation or crossing they protect. | Where is the input validated, the caller identified or access decided? [Protective checks](requirements/REQ-015.md) |

### Inspect boundary operations

In 7.48.0, open **Systems** → **External exchange** in the [execution fixture](../../../Tests/Fixtures/OrganismExecution). Select the inbound **POST /price**. The port opens the first local handler and lists three early exits. Follow **Accept** through the checks to the outbound request, then open the response read. The quotes service is opaque. The expression, declared input and returned data come from the local client. **GET /preview** has no recognized check. A nearby authentication helper supplies no evidence for that handler.

**Protection** uses predicates and exit sites in a supported straight-line prefix of a handler. The predicate name suggests the category. A check is marked as reached only for a matching instrumented span in the bound snapshot. Other checks remain code context. The [recording profile](../../architecture/code-organism-profile.md#47-optional-check-evidence-for-protection) describes the required predicate name and source location. In the pricing test only `authenticate` has a matching span. The three possible rejections open HTTP 400, 401 and 403 respectively.

Choose **Explore from source** on the price port to enter `price`. The outbound call opens `QuoteRequest` and the JSON expression. The response read opens `Quote` and the response sent to the original client has its own site. The client call also leads back to the inbound port. In the [Orders fixture](../../../Tests/Fixtures/OrganismOrders), open the subscription for `orders.created` in **External exchange**. The receiving function is `onOrderCreated`. **Project bus** groups candidate routes by subject. **External broker connections** lists connection sites and any known addresses. Sharing a protocol does not establish which connection delivered a message.

The index supports selected named and inline handlers, direct UI and command-line events, process and stream calls, file operations, SQL and messaging. Unknown hosts, missing return sites, indirect checks and middleware can leave gaps. A module hint cannot supply a port check. REQ-014 and REQ-015 are implemented. The source and recording tests use local fixtures without calling the remote service.

### Inspect execution and state

In 7.47.0, open **Systems** → **Control and execution** on a standalone copy of the [execution fixture](../../../Tests/Fixtures/OrganismExecution). Choose the `/check` registration and follow **Possible invocation** to `check`. The decision leads to two tasks or to `reject`. The successful `await Promise.all` continuation needs both `quote` and `reserve` to fulfill. Their lanes have no relative completion order. Resumption and the deferred `notify` microtask have separate entries. Open a task, follow its return and go back to the caller. Saved Process graphs retain source-backed transitions when the hashes of all cited files match the snapshot. A recording lists distinct occurrences by span and identifies the recorded parent when available.

In the [Orders fixture](../../../Tests/Fixtures/OrganismOrders), open the callback for `orders.created`. Follow `onOrderCreated` → `ledger.Record` → `exposure`. The map declaration belongs to Risk. The write opens `services/risk/ledger/book.go:6`.

In **State and data**, the execution fixture shows the declaration of `sales.orders`, two writes from Orders, the timer in Worker and two reads. **Model row versions** takes explicit simulation inputs in statement order. Give the insert version `v1`, the update `v2` and both reads `v2`. Only the read of `order_id=42` continues the update. Clear its version or give both writes `v2` to see why the link is unresolved. In an imported run, [row version evidence](../../architecture/code-organism-profile.md#46-optional-row-version-evidence-for-state-and-data) names the writer and reader spans. A SQL commit site does not confirm that a write succeeded.

Coverage includes direct Go calls and package map operations, simple JavaScript and TypeScript functions, named callbacks, timers, local cache bindings, file paths bound to constants and literal SQL on named clients. Static table grouping uses the client and table spelling. The known owner comes from a unique declaration. Computed SQL, aliases and arbitrary asynchronous expressions may lack a binding. The model does not execute application code or contact a database.

REQ-011 and REQ-013 are implemented. In the packaged editor the same sites open in both themes. A local OpenTelemetry test recording with two writes and three reads links only the confirmed update and read of row 42.

### Follow one input

In 7.49.0, open **Explore from source** from a receptor, function, port, subject or internal operation. The causal timeline shows the start, source revision and mode. Choose an occurrence to frame its anatomical site. Use **Causes** and **Consequences** to follow supported relations, or use **Previous**, **Next**, **Play** and **Pause** to navigate display order. Separate lanes show alternatives and parallel work. Select an internal call to collapse or expand its body. The step inspector opens the cited source in the selected snapshot and preserves the selection on return.

Open **POST /price** in the execution fixture and choose **Explore from source**. Select the validation decision. Its true branch returns HTTP 400 and its false branch reaches the identity check. The quotes service is an external boundary with a known request expression and response read. Opening the same port on a commit rebinds the route and source addresses. Under **Control and execution**, `Run` in `services/dispatch/run.go` shows two compatible `Apply` implementations and an unresolved dispatch branch. Local files and supported commit snapshots use the same analysis. **Trace Signal** remains available for reachability.

- **Explore from source** works immediately on local files. It exposes possible paths and conditions. Dynamic dispatch, opaque external implementations and unresolved targets have explicit stopping points. [Code exploration](requirements/REQ-018.md)
- **Simulate** lets the developer supply function arguments and external outcomes. A successful response, absent row, timeout or chosen delivery can select a different modeled branch. The trace of the simulation identifies inputs, derived values, assumptions and unsupported operations. [Controlled simulation](requirements/REQ-019.md)
- **Recorded run** opens a local OpenTelemetry bundle on its source snapshot. Select **Send** or **Receive** to see its time, span, destination, message ID and delivery evidence. Inspect **Before** for received fields and **After** for sent fields. [Profile §4.8](../../architecture/code-organism-profile.md#48-captured-message-fields-atlas-dec-006) describes annotations and project mappings. Reopen a run after editing the rules. Disputed fields show both claims. Metadata remains separate. Select a gap to see the unobserved interval. An unmapped span still has a recorded status. [Recorded evidence](requirements/REQ-020.md) · **Compare** aligns two runs of that snapshot and shows both bindings. [REQ-021](requirements/REQ-021.md)

For example, supply order ID 42 and amount 1500 to submit. The NATS publish site sends the bytes of the ID. A Risk subscriber converts those bytes to a string, updates a process-local counter and publishes risk.approved. On the Contracts overlay the amount ends inside Orders. On the State overlay the counter appears inside Risk. A source match to the NATS subject identifies a possible receipt. A concrete observed receipt requires evidence from the run. [Value inspection](requirements/REQ-016.md) · [Causal timeline](requirements/REQ-017.md) · [Step-by-step fixture](references/SRC-003.md)

The analyzer and editor tests share the [SRC-003 fixture](../../../Tests/Fixtures/OrganismOrders). To try it, open a standalone copy of the fixture in X-Ray → Organism. In Orders, choose **Follow a message** and select `submit → orders.created`. Transport and Contracts open the same publish line. Follow the registration to `onOrderCreated`, `ledger.Record`, `approve` and `risk.approved`. The Risk source file and handler cell also list both directions. A topic match identifies a possible delivery. **Simulate example** supplies ID “42” and Cents 1500 and assumes receipt. The inspector derives the two bytes from ID, marks Cents as omitted and shows the receiver string. This example uses direct Go conversions and calls.

### Simulate a call in 7.50.0

The editable simulation is now available on the source timeline. Choose **Simulate** for a function or external input. Supply JSON arguments, initial memory and boundary outcomes. Use **Opaque input** for unknown types. In the Orders example, **Previous** from the write restores the missing key. In **POST /price**, set all three negated checks to **False** and supply an HTTP 200 quote. **Edit simulation** lets you change it to **Timeout**. The error ends this path without a retry. All effects stay inside the scenario. See [REQ-019](requirements/REQ-019.md).

### Delivery sequence and full acceptance

1. Start with selectable organ shells and one complete Orders → NATS → Risk path. Overlay Transport and Contracts and show the payload narrowing at the boundary.
2. Expand to editable grouping, cell interiors, size and complexity inspectors, and the complete six-view atlas. Cover cell-local roles, shared state, external peers and checks at real boundaries.
3. Complete interactive code exploration and simulation across direct calls, messages, storage and external responses. Exercise success, rejection, timeout, fan-out and unresolved targets.
4. Complete recorded playback and comparison on the same anatomy, and exercise navigation in dense and partially understood repositories. Acceptance includes returning from source to the same selection, inspecting overlapping systems and retaining evidence precision across revisions. [Navigation in complex repositories](requirements/REQ-022.md)

The full feature is accepted against all four stages. The evidence suite includes the Orders fixture, an independent writer and reader on a shared table, paired HTTP outcomes, a recording with gaps and a compatible run with an extra retry. [Additional acceptance scenarios](references/SRC-004.md) · [Shipped building blocks](references/SRC-002.md) · [Product brief](references/SRC-001.md) [Implementation design and verification fixtures](references/SRC-005.md)

## Problem

## Scope
