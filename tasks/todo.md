# Ollama: a model server as an assistant (2027-01-02)

Status: **built and verified on branch `feat/ollama-provider`, version 9.5.0**. Boris, `/goal` 2027-01-02: "Add support for Ollama (we have
10.0.0.217:11434)". He chose the shape: a native HTTP provider (not Codex `--oss`, not `ollama run` in a terminal).

## Decision and why

- Ollama is a **model server**, not an agent: it reads no files, runs no tools and sees no images. So it answers **one-shot requests
  whose text carries its own context** (translating a document, for one). It has no terminal and is no Cockpit agent.
- `AssistantProvider` gets one optional capability, `server` (`AssistantServerSupport`: `chat`, `listModels`, `version`); Ollama is its first
  real caller. `CLITool.isAgent` / `CLITool.agents` is what terminals, Cockpit, the control tools and the "default terminal" read.
- `CLIToolLocator.resolve` answers "where the assistant is": for a server it is the address set in DDE Settings → AI CLI Tools (the
  existing per-tool override, no new settings key), or nil while none is set, so every availability gate and model refresh works as
  for the CLIs.
- **No default address in the code** (the repo is public): Boris enters `10.0.0.217:11434` once in the Ollama row of the settings.
- **No default model**: Ollama has none. An empty model is an error that says so; the picker's first row is "Choose a model".
- **A request that needs files or images is refused before anything is sent** (`readableFolder`, extra folders, images): never answered
  from a prompt without them. About 52 call sites set `readableFolder` (X-Ray, audit ...), so they fail with a clear message when a
  project's assistant is Ollama; a project keeps a CLI agent for those.
- The server cuts a prompt past `num_ctx` **silently**, so the client reads the model's context (`/api/show`), estimates the prompt,
  refuses one that does not fit, sizes `num_ctx` to it, and treats `done_reason == "length"` or a stream that ends before `done` as
  errors, not answers.

## Acceptance

- [x] Debug build passes (strict concurrency complete), `architecture-lint.sh` holds (3 violations found and fixed), SwiftLint ratchet 0.
- [x] Against the real server (`deepseek-coder:latest`, 1 small request): a structured answer streams as NDJSON, the last line carries
      `done_reason` and both token counts, `/api/show` gives `llama.context_length`.
- [x] `ollama-server-tests` (hosted, a real HTTP listener on loopback; 11 checks, each must run and pass): address forms, context sizing, structured answer + usage,
      cut answer, early end, server error, too-long prompt, model list, unreachable address, and a run through `CLICompletion`.
- [x] The existing suites that counted five assistants still pass (they now expect Ollama in `allCases`, not in `agents`):
      `testAssistantProvidersAndOperationPipeline`, `testProjectAgentToolsAndSockets`, `CockpitModelChoicesHostTests`, `testProviderExtension`;
      and the GUI suites `--changed --tier gui --jobs 1`: 5 passed, 0 failed (ollama-server-tests, project-ai-choice-tests,
      cockpit-runtime-integration-tests, qa-web-fault-tests, ui-studio-session-tests). `--tier pure` 11/11, `swift test` on the core package green.
      Not run: the live suites (they need real assistants).
- [ ] Not verified: a chat with `qwen2.5-coder:32b` (see below), the macOS Local Network prompt on first use, the settings row by eye (the app probe cannot press the shifted shortcut that opens DDE Settings).

## Review

- My first probe, a structured `/api/chat` on `qwen2.5-coder:32b`, timed out after 180 s and the server then stopped answering for
  about 19 minutes (ping and port closed, then back, version 0.40.26). The cause is unknown (the 32B model loading is the likeliest).
  I sent nothing heavy after that. The 32B model is therefore **untested through MarkView**; expect a long first answer while it loads.
- A plain-HTTP address on the LAN needs the macOS Local Network permission; the app has no `NSLocalNetworkUsageDescription`. Unverified.

# AI usage ledger: every assistant call counted, by project, task, model and type of work (2026-12-30)

Status: **approved, being built**. Boris, 2026-12-30: "Yes to all the questions, build it to the end." Feature record
`docs/features/ai-usage-ledger` (REQ-001..009, HTML preview `preview/index.html`), status in progress.

Boris: "How do I make every AI call counted and accumulated? Whenever we call X-Ray, analyze, whatever, we must count
these calls and tokens. I want to see how many tokens I spend by project, task, model and so on, with the type of the
spending: coding, design, code analysis, research. Propose a redesign."

## What exists today (read from the code and from the app's own call log)

Four accounts, none complete, none by task or type of work:

1. **One-shot calls** (X-Ray, Audit, QA, UI Studio, intake, the Cockpit supervisor: everything through `AIOperation` /
   `CLICompletion`) are already written, one line per call, to `Application Support/MarkView/ai-calls.jsonl` (since
   2026-09-30, 43,321 lines) and a second time to `ai-operations.jsonl`. Nothing shows them; only `usualSeconds` reads them.
   Gaps in what a line holds:
   - the work is a free text label set in 172 places (67 different kinds; 981 calls have none); nothing says what type of
     work it is, and the screen of a work is found by the label's prefix (`AssistantWork.screen(of:)`);
   - no task: the feature, bug or run is not recorded (sometimes it is the end of the label);
   - 1,253 calls have no project and 1,033 no model (the default model is not resolved);
   - a call that failed, was cancelled or timed out is recorded with 0 tokens (453 calls);
   - input tokens are one number: fresh input, cache writes and cache reads together.
2. **Agent terminals** (the AI panel, Implement / Fix with AI, Cockpit steps, agents started through the control tools):
   MarkView records nothing. Their usage is only in the assistants' own logs. Since 9.3.0 a Cockpit attempt counts its own
   sessions (BUG-200); everything else is uncounted. One Cockpit step used 15M tokens where an X-Ray call uses about 0.2M,
   so this is likely the larger part of the spending.
3. **The usage chips** (`AgentUsageTracker`) show the limits of each assistant for the whole Mac.
4. **The Cockpit panel** sums its attempts.

One-shot calls keep no session on disk (`--no-session-persistence`, `--ephemeral`) and terminal sessions do, so the two
sources do not overlap.

## Proposal

**One ledger.** An append-only store of usage entries for the whole app; every figure anywhere is a sum over it (the rule of
BUG-200: accounting only accumulates). An entry holds:

- when and how long; the assistant, the model as resolved (never empty), the effort;
- tokens split into fresh input, cache write, cache read and output; requests; the outcome;
- the source: a one-shot call, or a terminal session with its session id;
- the context: project; the operation; the task (feature, bug, Cockpit run and step, QA run, document) when there is one;
- the type of work.

**Context is declared, never read from text.**

- *One-shot calls:* a typed registry of operations replaces the label strings: one entry per operation with its id, its name
  for people, its type of work and its screen. A call names its operation and passes its task as data. A label literal
  outside the registry fails a lint (count = 0).
- *Terminals:* MarkView knows why it opened each one (a Cockpit step, a handed-off feature or bug, a person's own chat). When
  the terminal's program names its session (the read 9.3.0 added), the session is registered with that context, and its calls
  are read from the assistant's log by session through the one incremental reader. A chat nobody attached to an issue is
  "Not assigned" until `markview_attach_issue` or the person assigns it.

**Types of work** (one list for the whole app; `CockpitWorkCategory` becomes it): Requirements and planning, Design, Coding,
Testing, Review, Fixing, Delivery, Code analysis, Research, Documents, Conversation, Not stated.

**Kept for good.** The assistants delete their own logs; the ledger keeps what it read. The existing `ai-calls.jsonl` is read
into the ledger once (its labels map to operations by a table written for that one migration), so the history since
2026-09-30 stays.

**One screen** ("AI Usage" tool): the period's total against the one before; one switch for the breakdown (project, task,
model, type of work, tool); a chart over time stacked by it; a table that opens down to the calls of one task; the largest
spenders named in a sentence. The same ledger gives the figure on a feature's and a bug's card and the Cockpit panel.

**Deleted by it:** `ai-calls.jsonl` and `ai-operations.jsonl` as stores, `AICallLog`, the label strings,
`AssistantWork.screen(of:)`, Cockpit's own measurement of usage (it asks the ledger).

**Time** (Boris, the same day: "I also want to see the information by time"). Read both ways, and the entry holds what both
need (its start and how long the assistant worked):

- *time as a measure:* how long the assistants worked, beside tokens and requests in every breakdown (project, task, model,
  type of work). For a terminal session it is the time the assistant was answering, not the time the tab stayed open; the
  time it waited for the person is kept apart, as in Cockpit;
- *time as an axis:* the spending by day, week and month, with the period chosen on the screen and compared with the one
  before.

## Decisions for Boris

1. Sessions started outside MarkView (a plain terminal, an IDE) in a project's folder: count them for that project, shown
   as "Outside MarkView" (recommended: otherwise the totals never meet the chips), or leave them out?
2. The list of types of work above: is it the right one?
3. Calls without a task (a chat, an X-Ray of the whole project): one "Not assigned" row per project (recommended)?
4. Figures in tokens, requests and time, with no dollars (assistants run on subscriptions; recommended)?
   "By time": both readings above, or only one of them?
5. The ledger lives in Application Support (it spans projects), keyed by the project's folder: a moved folder starts anew.

## Decisions (Boris, 2026-12-30: yes to all six)

1. Sessions started outside MarkView (a plain terminal, an IDE) in a project's folder are counted for that project,
   shown as "Outside MarkView".
2. Types of work: Requirements and planning, Design, Coding, Testing, Review, Fixing, Delivery, Code analysis, Research,
   Documents, Conversation, Not stated.
3. Calls without a task go to one "Not assigned" row per project.
4. Figures in tokens, requests and time; no money.
5. Time in both readings: a measure (how long assistants worked, waiting for the person apart) and an axis (day, week,
   month, against the period before).
6. The ledger lives in Application Support, keyed by the project's folder.

## Facts checked before building (2026-12-30)

- Claude Code's logs here: 4,628 files, 319,299 usage lines, 147,667 distinct calls (message id + request id); the same
  call is repeated on several lines of one file 171,632 times and appears under two different sessions 0 times. So a
  call's identity is (message id, request id), and counting by session cannot count a call twice.
- One-shot calls keep no session on disk (Claude `--no-session-persistence`, Codex `--ephemeral`), so they and the
  sessions read from the logs do not overlap; a run that keeps its session names it (`RunSession`) and is left out of the
  reading.
- Every one-shot call goes through `AIOperation` (`CLICompletion.run` outside it = 0): 39 operation sites, 73 request
  sites, about 45 places that write a label string, 277 references to labels in the hosted tests.
- A Codex rollout names each turn (`task_started` / `task_complete` with `duration_ms`, `turn_context` with model, effort
  and folder); a Claude Code log has the prompt line, the assistant lines with model, usage, folder and time.

## Design as built (kept current)

- **The ledger** (`UsageLedger`, Core, SQLite through `SQLiteSchema`, `Application Support/MarkView/ai-usage.sqlite`): table
  `entries`, one row per model call. Identity `key` (unique): a one-shot call's own id; a session call's
  `claude:<message id>:<request id>` or `codex:<response id>`. Columns: when, working seconds, seconds waited for the
  person, project folder, operation, detail, type of work, task kind and id (and its part: a Cockpit step), assistant,
  model, effort, input tokens in all, cache read, cache write, output, requests, outcome of the run, acceptance of the
  answer, source (call, terminal, cockpit, outside), session, turn, folder. Writing a key again only raises its figures
  (a call's later lines state more); the context of an entry (task, type of work, source) is set when its session is
  registered or assigned. A run that used more than one model has a part entry for each further model (`run` = the
  run's key: tokens only, no request and no time).
- **Operations** (`AssistantOperation`, an enum, `Models/AI/`): the id that is stored, the name for people, the type of
  work, the screen. `AIOperation` takes an operation, not a name; `CLICompletion.Request.label` and
  `AssistantWork.name(of:)` / `screen(of:)` are deleted. A request carries its task (`UsageTask`) as data.
- **Sessions** (`SessionLogReader`, `SessionUsageIntake`; the pure part is `SessionLogFold` in Core): one reader of the
  assistants' logs, newest file first, from where the last reading of each file stopped (offsets and the fold's state
  are kept in the ledger). A format (`SessionLogFormat` of a provider) says what a line states; a line whose usage the
  reader does not know is a problem shown for that assistant, never a call of no tokens. Rules, each measured on the
  logs of this Mac:
  - a call is one entry whatever number of lines it is written on (1 to 8), with the largest figures its lines state;
    a session continued in a new file repeats the lines of the old one, and the key makes them one call;
  - a subagent is a thread of its own (`detail = subagent`), in the session of its parent;
  - the type of work of a turn nobody declared is what the turn did, from the tool calls in the log: changed files =
    Coding, searched the web = Research, only read = Code analysis, no tool = Conversation; a turn that only ran
    commands or tools of an MCP server is Not stated (the log does not say what a command did). A later call raises
    the type of its whole turn;
  - the project is the innermost project MarkView knows that contains the session's folder; otherwise the folder;
  - an entry is "Outside MarkView" until MarkView says what the session is (`ledger.attribute`, applied to the entries
    that began at or after the moment it names);
  - a kept one-shot Codex session (a run that reads files): its own calls are the run's entry already, and Codex's
    stream leaves out the tokens of the subagents the run started (measured: 105,219 input in the stream, 88,541 more
    in the subagents' rollouts), so the reader files those as parts of the run, and the logs are read before
    `codex delete` removes them;
  - what somebody waits for (a Cockpit attempt, a kept session about to be deleted) is read ahead of the history, also
    while the reading of the history is stopped;
  - Antigravity, Copilot and Cline keep no log this reader knows: their sessions are not counted.
- **Time**: a one-shot call = start to end without the time its question waited for the person. A session call = the
  model's own time (from the prompt of its turn, the end of a tool or the call before it, to its last line) and the
  time the tools before it ran, where the log states they ran without the person: Claude Code says since 2026-10 who
  allowed a tool (`permissionDecision.source`: the settings or a hook, or the person's own answer, which also marks a
  question the assistant asks), Codex says how long a command and an MCP tool ran (`duration`). The person's answer is
  the call's `waited`. Where the log does not say, the time is nobody's (older Claude Code: a command that ran cannot be
  told from one that waited to be allowed). A wait for a subagent or for background work is not counted (the subagent
  counts its own time). The summary of a compacted conversation carries a time that is not its own (45 to 57 minutes
  early on 51 measured): the `compact_boundary` line is the moment.
- **The chips and Cockpit** read sums of the ledger; their own log readers (`AgentUsageLogs.swift`) are deleted.
- **Whose session it is** (`TerminalSessionUsage`, `Models/Terminal/`): MarkView tells the ledger which session the
  assistant of each of its terminals holds, and what it knows about it. A tab: its project, source "terminal". A Cockpit
  step: run, step and the step's stated type, source "cockpit". A hand-off (Implement with AI = coding, Fix with AI =
  fixing) and `markview_attach_issue` (a bug = fixing, a feature = what the turns show): the task from that moment on.
  The session is read from the assistant's own store for the processes under the terminal's shell: Claude Code writes
  `~/.claude/sessions/<pid>.json` (measured here: 3 of 3 live, named by pid, start within 1.2 s of the process), Codex
  keeps its rollout open. Choices made while building, to confirm:
  - a hand-off counts for the conversation the terminal holds then; a conversation started anew in the same terminal
    (`/clear`, a new chat) is a new chat with no task, and a conversation continued after a restart keeps its task
    for good (also when the person later talks about something else in it);
  - several bugs handed over together are "Fixing" under "Not assigned": nothing says which call was for which bug;
  - the agent of a Cockpit step that attaches itself to a feature stays the step's (the run is the task);
  - an assistant started outside MarkView that calls `markview_attach_issue` gets the task and stays "Outside
    MarkView"; it is found by the nearest ancestor process of the call that holds a session;
  - a folder terminal (a plain shell tab) where the person starts an assistant by hand is "Outside MarkView";
  - Cockpit's planner is offered ten types of work instead of six, and Cockpit shows the ledger's names
    ("Design & Planning" is now "Design" and "Requirements and planning", "Fixes & Recovery" is "Fixing").
- **The screen**: tool "AI Usage" (see the preview): the sentence, what deserves a look with its action, tiles, a chart
  over the calendar stacked by the breakdown, the table that opens down to the calls, chats with no task and Assign.

## Plan (one version bump and one release at the end)

- [x] 1a. The ledger and the declared operations: PR #661 (merged).
- [x] 1b. Every one-shot call is written to the ledger; `ai-calls.jsonl` read in once; the label strings deleted: PR #662
      (merged).
- [x] 1c. A call says what it was made for (its task): PR #663 (merged).
- [x] 2a. Sessions are read into the ledger; the chips and Cockpit attempts read it; the old readers deleted (REQ-004,
      REQ-009 and the reader of REQ-003): PR #665 (merged). On the way: the unused-import step of CI analyzes at most 10
      changed files (PR #664, merged; the analyzer timed out on a 4-worker batch).
- [x] 2b. The money figures of the chips and Cockpit deleted (decision 4): PR #666 (merged). A fallback limit saved in
      USD is not read (a limit is in tokens).
- [x] 2c. `CockpitWorkCategory` became the one list of types of work: PR #667 (merged). MarkView registers the sessions
      it opens: tabs, hand-offs, `markview_attach_issue`, Cockpit steps with run, step and category (REQ-003): PR #668
      (merged).
- [x] 3. The screen (REQ-007, REQ-008): the tool "AI Usage" with the reading's progress and assigning a chat: PR #669
      (merged). The usage line on features and bugs and the Cockpit panel's own calls: PR #670 (merged, with the batch's
      one version bump, 9.4.0).
- [x] 4. Checks on fixtures with the real assistant, release v9.4.0, records, report. The check of the person's own
      ledger by counts follows the install.

## Review (2026-12-31)

**Built.** Ten pull requests, all merged, one version bump (9.3.0 to 9.4.0):

| PR | What |
|---|---|
| #661 | The ledger (`UsageLedger`, SQLite in Application Support) and the list of declared operations |
| #662 | Every one-shot call is an entry; `ai-calls.jsonl` read in once; the free-text labels deleted |
| #663 | A call says what it was made for (feature, bug, Cockpit run and step, QA scenario) |
| #664 | CI: the unused-import step analyzes at most 10 changed files |
| #665 | Sessions are read from the assistants' logs into the ledger by one reader; chips and Cockpit attempts read it |
| #666 | The money figures of the chips and of Cockpit deleted |
| #667 | One list of types of work (`CockpitWorkCategory` became it) |
| #668 | MarkView registers the sessions it opens: tabs, hand-offs, `markview_attach_issue`, Cockpit steps |
| #669 | The tool "AI Usage": verdict line, chart over time, breakdowns, calls, chats with no task |
| #670 | The usage line on a feature and a bug; the Cockpit panel adds the supervisor's and the planner's calls |

**Checks.**

- Core package: 526 tests, 0 failures, built from nothing with no compiler warning (the `build` job of CI was red after
  #669 on a `@Sendable` capture in a test; fixed in #670, and the local check now cleans the package first).
- Hosted tests of the last step: 143 tests, 0 failures (Cockpit runtime, managed runs, usage parsing, sessions, the
  screen, hand-offs, registry and routing).
- A clean Debug build, the build-warning check, the architecture lint (every count 0), the SwiftLint ratchet (0), the
  pure tier, unused imports (0 in 27 files).
- The real app, invisible, on made-up data: the screen in its three measures and four breakdowns; a task's row opens its
  feature; the line on a feature equals the ledger's sum and opens the screen filtered to it; the Cockpit panel with
  MarkView's own calls.
- Live, once each, on a fixture with the real assistant: a planner call through the app's path (one entry: operation,
  type of work, task, model, tokens, requests; filed under the run that took the plan; the feature's line shows it), and
  Claude Code in a terminal of the app (the first turn is a chat with no task; after a hand-off the next turn is the
  feature's, type of work Coding; the first turn stays where it was).

**Acceptance criteria: 31 of 33 ticked.** Open:

- REQ-003, criterion 1: the attempt of a Cockpit step is not part of the ledger's registration of a session. Which
  sessions an attempt had is in the run's record (`CockpitRun.attempts`); the panel asks the ledger by those sessions.
  Nothing reads an attempt from the ledger, so no column was added for it. To decide: correct the criterion, or add it.
- REQ-004, criterion 3: the progress of the first reading ("N of M files", Pause, Continue) is built and its pause,
  continue and restart are tested, but the line was never seen on a real first reading: the probe's home has no logs.
  To look at on the first launch of 9.4.0.

Ticked with a remark: a timed-out call keeping its tokens is asserted in a test, a failed and a cancelled one share that
code path (REQ-001.2); an entry whose model nobody named stores an empty model and the screen names it "The assistant's
default model" (REQ-001.3); a call needs an operation at `AIOperation`, the one way to make a call, and the direct way
is closed by the `clicompletion` lint (REQ-002.1); the Cockpit panel's requests and tokens are ledger sums, its time
stays the clock time of the attempts (REQ-008.2).

**Not checked.** `markview_attach_issue` called by a real assistant; a real Cockpit run from start to end; Codex in a
terminal; the app's own reading of the person's real logs (there is no ledger file until 9.4.0 runs: the first reading
takes minutes of one core); on the screen: the light theme, the Dates popover, the tooltips of the chart.

**Decisions (mine; to be confirmed by Boris).**

1. A Cockpit run made for a feature counts for the feature (a link in the ledger, not a name), so such a run is no row
   of its own in the Task breakdown. The planner's calls are filed under the run that takes the plan.
2. The Cockpit panel's requests and tokens include MarkView's own calls (supervisor, planner); its time stays the
   agents' time; the chart by category stays the steps' breakdown.
3. A hand-off counts from the hand-off on: the earlier turns of that chat stay without a task. A chat can be assigned by
   hand only to a task of the window's own project.
4. A new conversation in the same terminal is a new chat. Several bugs handed over together are "Fixing" under "Not
   assigned". A Cockpit step's agent that attaches itself to an issue stays the step's.
5. An assistant started by hand in a folder terminal, and any session outside the app, is "Outside MarkView"; one that
   attaches itself with `markview_attach_issue` gets the task and stays "Outside MarkView".
6. The screen: filters apply to the whole of it; "New input" is input without cache reads; period "All" starts in
   weekly bars; breakdowns fold after 40 rows and chats after 30; seven colours and "Other"; own dates that include
   today are compared with the same part of the earlier stretch; the calendar is this Mac's.
7. Not counted: sessions of Antigravity, Copilot and Cline (no local logs to read), the time an assistant waited for its
   subagents or background work, who allowed a tool in older Claude Code logs.
8. A fallback limit saved in USD is not read (a limit is in tokens). Dollar texts left outside this feature: QA
   (`QARunViews`), UI Studio's `recordUsage(..., cost)`, Insight's `SemanticUsage`, `CLICompletion.Result.costUSD`.

**Release.** v9.4.0, published 2026-12-31 (https://github.com/t-boris/MarkView/releases/tag/v9.4.0) from `main` at
24640fe1: the app says 9.4.0, `codesign --verify --deep --strict` passes (hardened runtime), `spctl` accepts the DMG as
"Notarized Developer ID" and the staple validates. Not installed. The first attempt, at 01:43, stopped at the script's
first check: `notarytool` found no credentials for the profile `markview-notary` while the Mac's screen was locked;
nothing was built. The release ran when the profile could be read again, three hours later. CI of pull request #670
(14 checks) and of its merge commit (CI, Build & Release, Copilot Cockpit Checks) is green. I set the feature to
`in-review`; MarkView moved it to `done` a minute later by its own rule (every pull request in a published release),
with the two criteria above still open.

**Installed** 2026-12-31 07:44 on Boris's word ("reinstall"): 9.2.0 to 9.4.0, the app quit by itself in 4 seconds, all
6 windows came back, the process stayed up, no colour variables in its environment, no launchd job. One agent was at
work when the app quit (an Antigravity terminal in another project's window).

**The real ledger after the first launch, by counts only.** The first reading of the assistants' logs took about four
minutes of one core and ended by itself; the file is 118 MB. The entries read from the earlier call log equal its lines
one for one. No key occurs twice; no figure is negative; no call is longer than a day. Every session of the history is
"Outside MarkView" with no task, as designed: MarkView registered no session before this version. 39% of the entries
have no stated type of work. New calls arrive while the app runs. Not looked at: the screen itself on real data (no
pictures of real data are taken), so REQ-004 criterion 3 stays open unless Boris saw the progress line.

**Left outside the repository.** The live terminal check made Claude Code add one trust entry for a deleted temporary
folder to `~/.claude.json`.

# BUG-200: Cockpit statistics lose what earlier attempts spent and count other sessions (2026-12-30)

Boris: "after a stop and a restart of a flow in Cockpit we reset the statistics: this is a bug. Check again how we count
at all." Then: "restarts must only accumulate: we must know exactly what we spent and how much on what."

Measured on the run he restarted (26 steps, 6 passed), from its saved record and the assistants' own logs:

- **Time.** The sum of the steps' times on the panel is 97 minutes; the agents worked 158 (the run's own clock). The step he
  gave to another agent after the stop shows the 6 minutes of the second agent: the 30 minutes of the first one are in no
  figure. A step retried after a plan change shows 2.6 of its 35 minutes.
- **Tokens and requests.** A step shows 26.5M tokens and 127 requests. Its agent's own session made 92 requests with 15.2M;
  the rest (43%) are sessions of the same assistant in other projects that worked in the same minutes. Another step: 9.7M
  shown, 3.4M its own. The tokens of the first agent of the restarted step are in no figure.
- **Bugs.** 83 "filed" are shown; 58 different bugs are named in the run. A step that fixes the 25 bugs of the step before
  it counts them again.

Four causes (the fourth was found while the fix was written):

1. **A step has one time window and one saved snapshot.** Every new attempt (a retry, continuing after a stop or an
   interruption, a revision, a substitution) writes `startedAt` again; the figures are measured from that one window. The
   snapshot is written only when a result arrives (a stop writes none), is merged with `max`, never added, and names the
   step's agent of today, so the work of an earlier agent has no owner.
2. **Usage is found by time alone.** `AgentUsageTracker.localEvents(for:from:to:)` returns every call of that assistant on
   this Mac in the window. A `UsageEvent` does not know its session.
3. **Totals add what steps list.** `bugsFiled` is the number of bugs a step names in its reports; the run's total is the sum
   over the steps.
4. **Counts are read from logs that forget.** Reports, refusals and supervisor questions were counted from the run's
   timeline (its latest 1,000 events) and the log of questions (its latest 200).

Looked at and left as it is: the run's own clock (`activeSeconds`, the time limit) is right, 158 minutes against the
timeline; the count of supervisor questions is right (31 exchanges, 31 events). To ask Boris: a fix cycle is counted per bug
moved into fixing, so a step that fixes 25 bugs in one pass uses 25 cycles (56 in this run, no limit set).

## Decisions (mine; to be confirmed by Boris)

- **The unit is an attempt, and the run keeps every one of them.** `CockpitRun.attempts`: each time a step's agent ran, with
  its step, agent, model, stated category, start, end, the agent's own session ids and what it used. The list only grows: a
  revision that changes or removes a step keeps its attempts. Every figure is their sum: a step's, an agent's, a category's,
  the run's.
- **An attempt begins and ends where the host begins and ends it** (`stepBegan`, `stepEnded`: every attempt passes them,
  whatever started or ended it). An attempt the app did not see end (it was closed) ends at the run's last sign of life when
  the run is loaded.
- **Usage belongs to a session.** A `UsageEvent` carries the session of its call (Claude Code: the line's `sessionId`, which
  a subagent's line shares; Codex: `session_meta.session_id` of the rollout, the parent's for a subagent). An attempt counts
  the calls of its own sessions inside its time. The session is the one the terminal's own process holds (what the tab title
  and BUG-199 already read). An attempt whose session was never seen shows no usage: nothing is guessed from the time.
- **What an attempt used is saved when it ends**, so the figure outlives the assistant's logs; while it runs, and for an
  attempt that ended without the app, it is read from the logs.
- **A bug counts once in the run,** for the step that named it first.
- **A run saved before this change** is read as one attempt per step from its window and its saved snapshot (figures as they
  were saved; they cannot be made exact afterwards). The stored layout only gains an optional field: no schema bump.

## Plan

- [x] `UsageEvent.session`; the Claude Code and Codex log formats fill it (a Codex rollout's session comes from its first
      line).
- [x] `ActivityRead.session` replaces `own` (BUG-199): the session id of the terminal's own log.
- [x] `CockpitRun.attempts` with open, close and note-a-session; written by `stepBegan` / `stepEnded` and the step pulse;
      closed on load; kept by revisions. `recordStepTelemetry`, `snapshotStep`, the window-based `CockpitStepMeasurement`
      and `CockpitUsage.resolved` are deleted; a saved run without attempts is converted when it is read.
- [x] `CockpitRunTelemetry.build` adds attempts up: per step, per agent, per category, the run. Bugs and fixes once.
- [x] The step cards read the new figures (a step that ran more than once shows a row per run with its agent and figures).
- [x] Tests on the app's path: stop and continue with another agent keeps both attempts and adds them; a removed step's
      attempts stay in the totals; another session's calls in the same minutes are not counted and a subagent's are; two
      parallel steps of one assistant count their own; a run saved before the change; bugs once.
- [x] Pull request #660 with the batch's one version bump (9.3.0), checks, release v9.3.0; review and lessons.

## Review (2026-12-30)

Delivered in pull request #660 (merged), released as v9.3.0 together with BUG-199 (#659).

What was added to the plan while writing it:

- **The attempt has an identity the host gives it.** A session is saved while the step goes on, in the background; addressed
  to "the open attempt of the step" it could land on the step's next attempt. `CockpitStepClocks` keeps the running
  attempt's id and sessions; the saved note names the attempt.
- **Counters on the attempt.** Reports, refusals and supervisor questions are counted when they happen (cause 4).
- **Waiting is kept apart.** The seconds an agent waited for the person's answer are not its attempt's work.
- **One reader of the logs.** What an attempt used is read through `AgentUsageTracker`'s incremental reader
  (`readLocalEvents`), not a fresh reader: a fresh one read every log of the day again, 4 to 5 seconds per ended step on
  Boris's Mac; the incremental one takes 0.35 s.
- **Attempts the app did not see end** are measured from their saved sessions when the run goes on in a window.

Evidence:

- Clean Debug build, build-warnings, architecture-lint, SwiftLint ratchet, `swift test` of the core package, pure tier,
  unused imports: all exit 0.
- Hosted tests: 134 executed, 0 failures, 1 skipped (the provider extension test, which then passed in its isolated host).
- The app's own measurement, run once on the real logs of the reported run: the first step's three attempts made 92
  requests and 15,187,222 tokens (the panel showed 127 and 26.5M); the attempt the restart had dropped made 30 requests and
  2,852,809 tokens in 30 minutes. Both equal a count made by hand from the log files.
- Found by that check: the first step's window held three attempts (the step, a bounded recovery, the step again), each
  with a terminal and a session of its own. The plan had assumed one.

Not checked: a live run in the installed app from start to end; the step card with several runs on a real screen.

Not covered, and said to Boris:

- What a run saved before 9.3.0 already lost is not restored: its figures stay as they were saved.
- The calls MarkView itself makes for a run (the supervisor's answers, planning, verification) are not in the token
  figures; only their number is counted.
- An attempt that ended before the pulse first read its terminal's log (20 seconds) has no session, so no usage.
- Assistants that keep no logs MarkView reads (Antigravity, Copilot, Cline) show time only, as before.
- A report or a question that arrives after its attempt has ended is not counted on any attempt.

To ask Boris: a fix cycle is counted per bug moved into fixing (56 in the reported run); the decisions above.

# BUG-199: Cockpit waits on an agent whose program refuses to answer (2026-12-30)

Boris pasted the terminal of a Cockpit step in another project: the agent (Codex) answered every message, his own "proceed"
and Cockpit's reminder included, with its provider's notice "This content can't be shown". Then: "change the Copilot plan so
that everything passes".

What the records show. Codex wrote the refusal into its own session log five minutes into the step: the turn ended
(`event_msg` / `task_complete`) with an `error` object, `codex_error_info: "cyber_policy"`. Cockpit saw nothing: no call to
MarkView for 20 minutes, so it typed its reminder into the same conversation, and it would have waited 20 more, interrupted
the step and started it again with the same agent. The tab and `markview_windows` showed the terminal as idle.

Two gaps:

1. **Nobody reads the fact.** `AgentActivityParser.codex` reads `task_complete` as "Waiting for you" and drops its `error`.
2. **The remedy exists and is not reached.** `CockpitRecoveryPlanner` gives a step to another agent on the cause
   `agent_unavailable` (delegated substitutions: validated, limited, recorded). The cause is named only by the agent itself,
   which a refused agent cannot do, and `followUpOutcome` routes a failed step to recovery only when it is a prerequisite.

## Decisions (mine; to be confirmed by Boris)

- **The fact is the agent's own log**, never the text on its screen: a turn that its program ended with an error and no
  answer. No list of codes or wordings: any such error means this agent does not answer in this conversation.
- **The attempt ends at once** (the next check, within 20 seconds) as a failed result with the cause `agent_unavailable` and
  the program's message. No reminder is typed into a conversation that cannot answer.
- **Another agent takes the step, whatever kind of step it is,** through the existing delegated substitution. Where the
  approval does not delegate substitutions, or the limit is used up, the step fails as it does today for its kind (the run
  goes on after an ordinary step, pauses at a prerequisite), now with the real reason.
- **Codex only in this change:** it is the log with the evidence. The same rule for the other assistants needs their logs.

## Plan

- [x] `AgentActivity.turnError` (code, message, date); the Codex parser fills it from `task_complete.error`; the list of
      agents says "stopped" with the message.
- [x] `CockpitStepPulse.noteTurn` / `unavailability` (an error from before the attempt began is another session's);
      `CockpitAgentAttempt` reads its terminal's log off the main thread at every check and ends the attempt.
- [x] `followUpOutcome`: a step failed with `agent_unavailable` is offered to substitution before anything else.
- [x] Tests on the app's path: the parser on lines of the real shape, the pulse rule, the planner for an ordinary step, the
      workflow applying a substitution that arrives while an ordinary step fails.
- [x] Pull request #659 (merged, no bump: it ships in one release with BUG-200), checks.
- [ ] The release of the batch; lessons.

## Review

- Delivered in pull request #659 (merged 2026-12-30). Checks on the final code: clean Debug build, build warnings,
  architecture lint, SwiftLint ratchet, core tests, pure tier, unused imports: all exit 0; `go test ./...` passes; hosted
  93 tests, 0 failures. The app's parser was run once on the real session log of the blocked step: code `cyber_policy` read,
  the attempt marked unavailable.
- Added while building: the error is taken only from the log the terminal's own process holds open (the newest log of the
  folder may be another terminal's), and a member of a parallel group is not handed over (the workflow would run the later
  members of the group again).
- Not checked: a live run with a real refusal after the change. Not covered: the other assistants' logs.

# BUG-198: the supervisor's answer to a step's agent is cut (2026-12-30)

Boris, quoting an agent of a running Cockpit step: "The supervisor answered all six blocks, but three answers are cut off at
the end. I will ask them again." His question: do we cut the supervisor's answer?

Yes. `CockpitSupervisor.parse` cuts the answer at `textLimit` (2,000 characters) before the agent receives it. The limit is
documented as "what the run's log keeps of a question or an answer": a limit of the log is applied to what is said. The
question is cut the same way on its way to the supervisor: at 3,000 characters in the tool and in the prompt, its proposed
answer at 1,000, each option at 300, and options after the tenth are dropped. Nothing tells the agent or the supervisor that
a text was cut, and the same question asked again returns the remembered, cut reply.

Measured in the saved runs: 36 of 421 answers end at the limit; in the run he quoted, 3 of 10. 34 questions are cut in the
log (2,000), so some were longer than the 3,000 the supervisor read.

## Decisions (mine; to be confirmed by Boris)

- **What is exchanged is passed whole.** The agent receives the supervisor's whole answer; the supervisor reads the whole
  question with its options and its proposed answer. The run's log keeps what was exchanged.
- **One bound, and it is never silent.** 20,000 characters for a question with its options and proposed answer, and the same
  for an answer: ten times the old limit, there so that a runaway text cannot fill the run's record. A longer question is not
  passed on and the agent is told its length; a longer answer ends with how many characters were cut.
- **Not changed here** (other readers, each a decision of its own): a question of a run without a supervisor is shown to the
  person cut at 2,000 characters; a note of the person to a run is cut at 600; in the person's conversation with the
  supervisor a message is cut at 6,000 and a decision at 400 (neither limit has been reached in the saved runs).

## Plan

- [x] `CockpitSupervisor`: `textLimit` deleted; `exchangeLimit`, the refusal of a question over it, the mark of an answer
      over it; the prompt carries the question, its options and its proposed answer whole.
- [x] `CockpitAgentAttempt.supervise` checks the size before the supervisor is asked (both tools that ask go through it); the
      log keeps the whole question. `askCockpitSupervisor` no longer cuts.
- [x] Tests on the app's path: a long question and a long answer arrive whole and are logged whole; a question over the bound
      is refused without a call; the parse rule.
- [x] Pull request, checks, one release; review and lessons.

## Review

Status: delivered in 9.2.1, pull request #658 (merged, 052639c7), release v9.2.1 (signed, notarized), 2026-12-30. Not
installed: the running app is 9.2.0, so its runs still cut until the new version is installed.

- Count: uses of `CockpitSupervisor.textLimit` = 0 (deleted); cuts of a question or an answer between a step's agent and the
  supervisor = 0 below the bound of 20,000 characters, and at the bound the text is refused or marked, never shortened
  silently.
- Found on the way and fixed in the same change, because it is the same exchange: in a run without a supervisor a question
  over 2,000 characters was shortened to 2,000 plus an ellipsis, which is one character over the limit of the person's
  question card. The card refused it, the person never saw it, and the agent was told "the question was taken back". It is
  now refused with the card's rule, as for every other asker. More than eight options are refused the same way (they were
  dropped silently).
- Checks: hosted `testAStepsQuestionAndItsAnswerAreNeverCutSilently`, `testCockpitSupervisorUsesCurrentStepChoiceAndLiveCut`,
  `testCockpitPolicyAndControls` and the Cockpit classes together (83 tests, 0 failures); clean Debug build, build-warnings,
  `architecture-lint`, SwiftLint ratchet, `swift test`, pure tier, unused imports: all exit 0.
- Not checked: no Cockpit run with real assistants was made after the change, so no real supervisor answer over 2,000
  characters has been seen arriving whole in the installed app. The checks of pull request #658 were still queued when it
  was merged.
- To confirm with Boris: the bound of 20,000 characters; the refusal (instead of a shortened card) of a long question to the
  person; whether the person's question card (2,000) and the note to a run (600) should grow too.

# Cockpit runs that cannot end (2026-12-30, Boris: "it went through every step and said fail at the end")

Boris: the last Cockpit run of one of his projects passed every step and ended as failed; he cannot get a plan that runs from
start to end and ends well: it must be restarted, or it ends and says it did not succeed. Explain, and fix what is wrong.

Status: delivered in 9.2.0 (pull requests #651 to #657, release v9.2.0). Not installed; no live run from start to end was made.

## What the run did (read from its record, `.dde/cockpit/runs/<id>.json`)

- 04:13–08:10: the 19 planned steps passed: the work, two reviews, the fixes, the pull request, CI, the merge and the
  release to production.
- 08:10: final verification found a real defect in one requirement. The supervisor changed the plan by itself: a regression
  bug, its fix, a second pull request, a patch release. All of it passed by 09:03. This part worked as designed.
- 09:03–10:21: the second final verification never passed. 18 changes of the last step and 37 failed attempts in 78 minutes,
  until the supervisor reached its limit of 20 decisions in a run. The run then waited for the owner as failed.

Of 31 saved runs of all projects, 11 finished (5 with every step passed), 14 were stopped and 6 are paused; four of the
paused ones stand on their last step.

## Causes

1. **A failed step that a change of the plan removed stays a failure of the run for ever (BUG-192).**
   `CockpitCompletionVerifier.collectFailures` counts every failed result of the run. A result is resolved only when the same
   step passes later, so a step that an approved revision replaced can never be resolved, and final verification fails
   whatever it reports. In a run of this repository (2026-12-26) the last step reported 7 of 7 criteria met and failed on
   "Unresolved failure in Step 9". Every further change of the step adds one more such failure.
2. **MarkView reads the pull request of a commit from the words of its subject (BUG-193).**
   `IssueEvidenceCollector.pullRequest(in:)` knows "Merge pull request #N" and "title (#N)". The second pull request was
   merged with the subject "Merge PR #N: …", so its merge commit counted as a commit made straight on main:
   "this project requires a merged pull request". The feature stayed `building`, and the criterion about the feature's
   records could not be met. GitHub knows which pull request brought a commit.
3. **Cockpit reads the cause of a failure from the words of the report (BUG-194).**
   - `requiresExternalAuthorization` (200 lines of patterns) turns a report into "needs an outside login" and the pause card
     says "Complete the required authentication for <step title> (<first line of the report>) and retry." Two runs of other
     projects stand on exactly this text; one of them had typed its cause as `needs_input`.
   - `isCIGap`/`referencesCIOrChecks`, `transientCIRemedy`, `buildOrTestRemedy` and `isLintSignal` start a CI, lint or
     build repair when the report only mentions those words ("13 checks passed", "lint 21/21"). In the run above every
     failed final verification was followed by a "CI recovery" assignment that had nothing to recover.
   A step already names its cause (`failureCause` of `markview_cockpit_complete_step`).
4. **The supervisor's limit of two decisions on a step is counted by the step's id (BUG-195).**
   A change that replaces the stopped step by a new one (a new id) starts the count again, so the step was never parked;
   only the limit of 20 decisions in a run ended the circle.
5. **A run whose last step waits for the owner cannot end (BUG-196).**
   The supervisor parks a step by taking it out of the remaining plan. For the last step MarkView refuses that ("It leaves
   no step to run"), and the workflow has no way to finish from a failed step. So a run that did everything it could and
   needs the owner for the rest (a confirmation only a person gives, a process only they start) stays paused as failed.
   Related, in the same place: the last step is the read-only final verification by its position, and the supervisor is not
   told so; it put steps that write there and MarkView refused their writes.

6. **A fix of a review finding that was verified before the merge counts as unresolved after it (BUG-197).**
   Found while checking the first fix on the saved runs. `CockpitCompletionVerifier.reviewGaps` asks which findings block at
   the revision of the last step, with the rule of the merge and release gate ("verified at this very revision") and without
   the gate's knowledge of revisions that hold the same source. After a merge the revision is always another one, and no
   later step may verify a finding. The run Boris reported listed 25 fixed findings as unresolved at each of 17 final
   verifications, the first one included. None of the 12 saved runs made for a feature finished.

Seen and not part of this work: the deployment control compares the plan's target ("production") with the name of the
registered environment ("…-prod"), and refused a read-only call; and a managed run asked for a status change that only a
person may make. Both to be looked at separately.

## Decisions (mine; to be confirmed by Boris)

- **A failure belongs to the plan in force.** A failed result of a step the plan no longer has is not judged: an approved
  change replaced that step. The parked-step and substitution special cases become this one rule.
- **The pull request of a commit is GitHub's answer** (`associatedPullRequests` of the commit, read in batches with the
  descriptions). The subject of the commit is not read. With GitHub off no pull request is known, as nothing else about
  GitHub is.
- **The cause of a failure is the typed one.** The word patterns for authentication, CI, lint, transient and build or test
  failures are deleted. A failure without a typed cause is handled as one: the agent's own needed input is shown, and the
  supervisor, who reads, decides.
- **The supervisor's limit counts decisions without progress**: decisions taken since the last step passed. Two such
  decisions, and the stop must be parked, whatever id the step has now.
- **Completion asks whether a finding is settled, not at which revision.** A finding is unresolved at the end when it is open
  or its fix was never verified. Which revision a fix was verified at stays the question of merge and release.
- **Leaving the last step to the owner ends the run.** The step stays in the plan as it ended, with its report, and is listed
  in what waits for the owner; the run is finished and shown as "Finished · waits for you", not as failed. The criteria the
  step was to meet stay unmet until the owner does what it waits for. The workflow takes a `finish` command while it waits
  on its failed last step. When that stop must be parked (two decisions without a passed step), MarkView ends the run itself
  and asks no model.

## Plan

One pull request per cause, merged without a version bump; the last one bumps once.

- [x] BUG-192: the verifier judges the failures of the plan in force (pull request #651, merged). Hosted tests: the new one
      for a replaced failed step, and the 53 of the reliability, runtime and conversation classes. Run over the saved runs.
- [x] BUG-197: completion counts the findings that are open or whose fix was never verified (pull request #652, merged).
      Hosted test for a fix verified before the merge; the 31 tests of the managed runs.
- [x] BUG-193: the collector asks GitHub for the pull request of each mainline commit; `pullRequest(in:)` deleted (pull
      request #653, merged). Hosted tests with the scripted transport, a custom merge subject included; GitHub's real answer
      for 40 mainline commits of the reported repository read by the app's parser (the two merges of the run resolve to
      their pull requests). With GitHub off no pull request is claimed from a commit's text: the question stays unknown.
- [x] BUG-194: the cause is the one the step names (pull request #654, merged). `CockpitRecoveryPlanner+Authorization.swift`
      deleted; readers of a cause from the words of a report in the recovery planner, post-verification and the pause card:
      0. New cause `agent_unavailable` replaces the words "mcp", "quota", "rate limit". 85 hosted tests of the Cockpit classes.
      Left as they are, because they do not decide the cause: the choice among a plan's own alternates by shared words
      (`CockpitFreshEvidence`, `mentionsLint`), tool names read in a plan's recovery assignment, the feasibility phrase lists.
- [x] CI: `testCockpitPlanningParser` failed since pull request #650 (the schema requires `category`, the test did not expect
      it); pull request #655, merged.
- [x] BUG-195: the supervisor's limit counts the decisions since a step last passed (pull request #656, merged). When the
      stop must be parked, a change that keeps the stopped step or puts a new step in the remaining plan is refused. 19 hosted
      tests of the conversation class. The rule replayed over the times of the reported record: the stop 20 minutes after
      the last passed step, and every later one, had to be parked.
- [x] BUG-196: a run left at its last step ends as finished (pull request #657, merged). `finish` in the workflow and the
      control tool (Go), `CockpitRun.finishLeavingLastStep`, the supervisor's empty change at the last step, the run ended
      without a model when the stop must be parked, "Finished · waits for you" in the run list. Go test, two hosted tests on
      the autopilot's path, one through the packaged runtime; 93 hosted tests of the Cockpit classes.
- [x] One release: v9.2.0 (one minor bump for the seven pull requests), signed, notarized, published.

### Review (2026-12-30): pull requests #651 to #657, release v9.2.0

- Six causes, one pull request each, and one pull request for a test that an earlier change had left failing. Each fix
  deletes what it replaces: the substitution special case of the verifier, the reading of a pull request from a commit's
  subject, the 200 lines of authentication patterns and the word readers for CI, lint and build causes, the count of
  decisions by a step's id.
- Checked: the hosted tests named above for each pull request; `go test ./...` of the workflow; on the final state a clean
  Debug build, build-warnings, architecture-lint, the SwiftLint ratchet (0), the core package tests, the pure tier and the
  unused-import check, all exit 0. The first fix was run over the 31 saved runs, which is how BUG-197 and the loop of
  BUG-195 were found. GitHub's real answer for 40 mainline commits was read by the app's parser.
- Not checked: a Cockpit run with real assistants from its first step to its end; the collector asking GitHub from inside
  the running app; the reported run itself (it is paused in a window of the installed 8.17.1 and is his to continue).
- CI: the hosted shard 4 of pull requests #651, #652 and #653 failed on `testCockpitPlanningParser`, the test pull request
  #655 fixed. The results of #654 to #657 and of the runs on `main` were not complete when this was written.
- For Boris to confirm: the decisions above. Not built: an action of the owner's own to end a run at its failed last step
  (without a supervisor the owner has Retry, Edit plan and Stop there).
- The reported run stays paused on its last step with the supervisor's 20 decisions spent. After 9.2.0 is installed, Retry
  on that step runs final verification under the new rules; whether it passes then was not tried.

# Three requests of 2026-12-30 after the audit rules: Cockpit switches, one folder, Cockpit learns the models

Sent by Boris while the audit rules were in work. One release, 9.0.0, carries the audit rules (pull request #646), the switches
(#647) and the folder (#648); major because the folder move changes the layout of the stored data. The learning of the models is
a release of its own after it.

## A. Cockpit remembers its switches

Boris: "Every time I start Copilot I have to explain to it that the status of a switch must change, and it still does not
understand. Something better is needed." Asked what he means, he chose "the switches of Cockpit": the settings of a run must be
remembered and need no explaining at every start.

Cause: every new plan starts from `CockpitControls.newPlan` (Fix bugs off, Build off, deployment disabled), in a card that is
folded. The planner is told the controls and may not change them ("Controls always come from the person"), so writing "fix the
bugs" in the goal changes nothing.

Decision: a project remembers the switches of the plan the person last approved (`.dde/cockpit/controls.json`), and a new plan
starts with them. The card says so and offers the defaults back. A production deployment still asks for its own confirmation at
every start, as before. Not done here: the planner flipping a switch from the words of the goal; a switch is the person's
permission.

- [x] `CockpitControlsMemory` and its path; a new plan and a new feature draft start from it; an approval writes it.
- [x] The card of the controls says where the switches come from and offers "Use the defaults" and "As last approved".
- [x] Hosted tests on the session's path; the plan screen drawn off screen in four states.

### Review (2026-12-30): pull request #647, merged

- What he meant was not in his words. "The status of a switch" could be the status of a feature (my first reading) or the
  switches of a run. One question with both readings, each with what the code does today, settled it in one answer.
- Remembered at: the approval of a feature draft, the start of a plan of the person's own, an accepted change of a running
  plan. Read when the window opens (off the main thread) and used while nothing was chosen yet; a draft made earlier keeps
  the switches it was made with.
- Checked: `CockpitControlsMemoryHostTests` (3), the package's path test, CI's checks; the plan screen as four pictures.
- Not checked: the screen in the installed app, a real run started with remembered switches.
- Mine, to confirm: the memory is per project (not per window and not for all projects); the deployment environment and
  the limits are remembered with the rest; two windows of one project see each other's approval at the next opening.
- Not done: the planner turning a switch on from the words of the goal. If the goal asks for something a switch forbids, a
  one-click suggestion on the plan screen would be the next step; it was not asked for.

## B. One folder: `.markview` moves into `.dde`

Boris: "Why do we have .dde and .markview? Change this. As I understand, .markview is what the studio keeps. Move it into .dde,
it is not tracked either."

What is there: `.markview/operations.json` (project operations), `.markview/qa/` (QA scenarios and workflow links),
`.markview/studio/` (UI Studio's environment and scenarios), `.markview/preview.json` (the project's own dev server). It was
meant as the part a team may commit. On this machine 15 of 28 projects have the folder, one of them tracks it in git (21
files), 7 ignore it.

- [x] Read every reader and writer; choose the new paths under `.dde` without a clash with what is there.
- [x] Move an existing `.markview` when a project opens; say what happens to a project that tracks it in git.
- [x] Tests, the words shown to people and agents, the docs.

### Review (2026-12-30): pull request #648, merged, version 9.0.0

- The same relative path under `.dde`: no name of `.markview/qa` or `.markview/studio` was in use in `.dde/qa` or
  `.dde/studio` in the 15 local projects that have the folder. `ProjectPaths` names each place once; the literal `.markview`
  is left in one constant, used by the move and by three lists of folders that are not the project's sources.
- The move (`ProjectPaths.adoptLegacyFolder`) runs when a project opens, before the tree is read, and for an application
  folder's `preview.json` where it is looked for. A file `.dde` already has is not replaced: both copies stay and the log
  names it. A link is not followed.
- Found on the way: **Remove MarkView data** and **Rebuild** delete `.dde` whole, so after the move they would have deleted the
  scenarios and the operations. They now leave what came from `.markview` (`ProjectPaths.isKeptProjectFile`), and the
  confirmation says so. This is the reason the two folders existed; it is now a rule in code with a test.
- `.dde/qa` and `.dde/studio` keep themselves out of Git, so the scenarios are no longer seen by `git status`. Three local
  projects track `.markview` in Git: there the files show as deleted after the first opening.
- Checked: 7 package tests of the move and of the removal, the hosted test that opens an earlier project and reads it through
  the four stores, 376 hosted tests of the classes that use the moved files (one failure, the closed-window test that fails
  on `main` on this macOS), CI's checks, and the real app opening such a project without a visible window.
- Not checked: a project with real scenarios in the installed app; UI Studio and QA opened on it by a person.
- Mine, to confirm: the major version; the scenarios leave Git's sight; `.markview-insight` (the Insight pages) stays a
  folder of its own; a single file opened without its folder moves nothing.

## C. Cockpit learns which models the person puts into a plan

Boris asked whether Cockpit can learn from the changes he makes to its plans, approved the four points below ("do not forget")
and said what he changes: "mostly the models that will be used in the plan". While it was in work he saw the table and
added: one model is not always right for all the coding; sometimes models are better alternated, so a round-robin mode
(one model, then the other, in turn) would be convenient. Status: merged as pull request #649 (merge commit bb9e6471),
released as 9.1.0; not installed.

### What is there now (read in the code and in the 31 saved runs of this Mac)

- The planner is given the agents and their models and one general rule. It knows nothing of what the person chose before.
- The planner's proposal is overwritten by the person's edits (`CockpitSession.editPlan`), so nothing can be compared.
- In a feature's plan MarkView writes the delivery steps itself (`CockpitManagedRun.compose`): they get the implementer's or
  the reviewer's agent and no model. In the saved runs they are set by hand to the same pair again and again.
- Implementation steps of one plan are spread over three or four pairs of agent and model, so one model per kind of work
  would be wrong; what repeats is the replacement of what was proposed.
- A step already has a closed list of what it is for (`CockpitWorkCategory`: design, coding, testing, review, fixing,
  delivery), used by the run's telemetry, but it is guessed from words of the title. A step of MarkView's own has a kind.
- A run records each step's attempts and whether it passed (`CockpitStepTelemetry`, `StepResult`).

### Decisions (mine, to confirm)

- **The nature of a step** is stated, never guessed: the kind of a step MarkView wrote (branch, version, tests, review, fix,
  …), or the category the planner names for a step it wrote (a new required field of its answer, the six of
  `CockpitWorkCategory`). The telemetry uses the stated category too. A step with none (added by hand, a plan saved
  before) takes no part in the learning.
- **What is recorded.** The planner's proposal is kept beside the plan. When a plan is approved, one record is written: for
  each step its nature, what was proposed and what was approved, and what the person changed in the plan (models, agents,
  steps removed, added, rewritten). When the run's step ends, how it went (at once, retried, failed) joins its record.
- **A rule** is counted from the last 5 approved plans that have such a step: "for [nature], [what was proposed, or
  anything] becomes [agent, model]". It is stable when the same choice was made in at least 2 of those plans and on at
  least two thirds of their steps. The exact proposal is looked at first, the nature alone second.
- **A stable rule is applied to a new proposal by MarkView itself** (not by asking the planner), and the step says "by your
  earlier choices" with what the planner proposed. It is not applied when its agent or model is not offered now, when it
  would make the plan invalid, or when more than half of at least 3 finished steps of that choice failed; the table says
  which. The planner is also told the person's usual choices by category, so its proposal starts nearer.
- **The table** ("Models you choose", on the plan screen under the controls) fills by itself: a row per rule with its
  count, its results, a switch, the replacement as a menu, and Delete. A replacement seen once is listed, switched off. A
  row the person switches on, edits or adds by hand is theirs: it applies at once and counts are not asked of it.
- **For the person, not for a project**: the choices are about models, and the same ones are used in every project. The
  file is in Application Support. (The switches of 9.0.0 are per project: they are about what a project allows.)
- **Several models in turn** (Boris, while it was in work). A rule holds one choice or up to four taken in turn: the steps
  the rule decides get them one after another, and the next plan goes on where the last approved one stopped (proposing
  a plan again before it is approved gives the same). A choice not offered now is passed over. Choices the person spreads
  over several models (each in 2 plans, together two thirds of the steps, none stable alone) are offered as such a rule,
  switched off: taking turns is never started by MarkView itself.
- Not in this step: rules drawn from rewritten assignments (they need the assistant's reading; a second step).

### Plan

- [x] 1. `CockpitStep.category` named by the planner (schema, prompt, parse); telemetry reads it. The proposal kept beside
      the plan and with a draft; the record written at each approval (`start`, `approveDraft`; not `revise`, see Review).
- [x] 2. `CockpitModelChoices`: the records, the rules counted from them, applying them to a proposal; the mark on a step.
- [x] 3. A step's result joins its record when the session takes the project's runs; a choice that mostly failed is held back.
- [x] 4. The table on the plan screen: switch, edit, delete, add; the line of what the person changes.
- [x] 5. A rule with several choices taken in turn; the spread of choices offered as such a rule.
- [x] Tests on the session's path with a fake planner; pictures of the table; one real plan through the real planner.
- [x] CI's checks, version (minor), pull request, merge, release, records.

### Review

- Delivered: pull request #649, 9.1.0, https://github.com/t-boris/MarkView/releases/tag/v9.1.0 (signed, notarized, stapled).
- Checked: `CockpitModelChoicesHostTests` 9 tests (the rules, the turns, the session's path with a scripted planner twice
  approved and the third plan prefilled, a refinement keeping the first proposal); 11 Cockpit hosted classes, 60 tests, 0
  failures; clean build, build-warnings, architecture-lint, swiftlint, package tests, pure tier, unused imports: all 0.
  One plan through the real planner on a fixture: every step came with a category, and after two recorded approvals the
  second proposal's coding step carried the person's agent. The table drawn off screen at 860 and 560 points.
- Not checked: the table and the step's mark in the installed app by hand; a real run feeding results back (the results
  are covered by the value tests only); a turn over real plans.
- Mine, to confirm: the choices are the person's (all projects), not a project's; the numbers (2 plans, two thirds, the
  last 5 plans, 30 records, at most 4 in a turn); a choice that mostly failed is held back, but a rule of the person's
  own never is; the turn moves when a plan is approved, by the steps of the rule's nature in it; `revise` of a running
  plan is not recorded (there is no proposal to compare with); steps added by hand take no part.
- The guess from the words of a title is deleted (Boris: "yes, make this change"): pull request #650, 9.1.1. A step with
  no stated category has none (`CockpitWorkCategory.stated(for:)` is nil): the run's "Where resources go" counts it in a
  row "Not stated", its heading shows no category chip. Checked by a test of the run's telemetry (a hand-added step with
  a telling title; reads back the same), 65 tests of five Cockpit classes, CI's checks. The row was not looked at in a
  picture. What earlier runs measured stays in their files as written, so an old run still shows the guessed category.
- Left: rules from rewritten assignments, the second step.

# The project's own audit rules sit in the table of rules (2026-12-30)

Boris, with a picture of Project Audit, Rules: "The personal rules look a little lonely, not like the others. I think that when
you add a rule it should be added as a project rule and shown the same way as the other rules: enabled or disabled. It can be
deleted, edited and so on. In general, make the work with rules a little prettier." And while it was in work: "A rule that
is on must run during the usual checks even if it is a personal one, like any other rule." Status: merged as pull request #646
(merge commit d24e804e), released as part of 9.0.0 with the two requests above it.

## What is wrong now

- The person's rules are a panel of their own under the table ("Your rules"): a checkbox, a line of text, a tag, a trash
  can. The built-in rules above are a table with a switch, why the rule matters, its limit, the open places and today's move.
- The form for a new rule (a picker and two or three text fields) is always on the page.
- A rule cannot be edited: only deleted and written again.
- "Checked" is one flag for all the rules. A rule added after the check says "No place" without having been looked at, and
  when the assistant fails every rule in words says "No place" too.
- The picker says "A pattern, checked at once", and a pattern is looked for only when Check is pressed.

## Decisions

- The rules of the project are the last group of the table "What the audit looks for", named "Project rules": the same
  switch, the name, what the rule says, how it is checked, the open places, and Edit and Delete at the end of the row. My
  reading of "shown the same way": one group of their own, not spread over Safety, Architecture and the others, which would
  need a group chosen for every rule.
- The group's own line carries Add a rule…, Check and when the rules were last checked. Adding and editing happen in a sheet
  (kind, name, the rule, folders), so the form leaves the page.
- Each rule knows whether it was checked as it is written now (`checked`: rule id → what was checked). A rule that was
  changed, or never looked at, says "not checked" and not "0". A pattern is looked for at once, with no assistant call, when
  it is added, changed or turned on, and when the screen finds one that was not looked for. A rule in words waits for Check.
- When the assistant fails, the rules in words keep the places and the state they had.
- The file in the project (`audit-custom-rules.json`) keeps its format. The saved results (`.dde`, a cache of the check) gain
  the checked state; results saved by 8.18.0 are read as "not checked" until the next Check.
- The panels "Where a built-in rule is not checked" and "Ask the assistant about the rules" stay as they are.

## Plan

- [x] Core: what of a rule is checked (`AuditCustomRule.checkedText`), with its test.
- [x] Host: the state of each rule, patterns looked for at once, the merge of a check into what is there, the date of the
      last check; hosted tests on the host's path (add, edit, turn off and on, delete, the assistant fails).
- [x] Views: the group in the table, the sheet, the places under a row; the old panel and its form deleted.
- [x] Pictures off screen in three widths, and the real app through the invisible probe on a fixture project.
- [x] CI's checks, pull request #646, merge; released with the two requests above as 9.0.0 (8.19.0 was never released).

## Review (2026-12-30)

- Added while in work, on Boris's word: a project rule that is on runs with the usual check. A full check
  (`AuditHost.start`) checks every rule that is on, patterns and rules in words; the watch after a save looks for the
  patterns again, and leaves the rules in words to the next full check, since each of them is a call to the assistant.
- Checked: 4 package tests, 21 hosted tests of the audit host (3 new), CI's checks, pictures at three widths, and the real
  app without a visible window on a fixture: a pattern written in the sheet showed its 2 places at once; a rule in words
  was "not checked yet", then "being checked", then 1 place with Fix, with the real assistant.
- Not checked: the installed app in a person's hands; a large project with many rules in words.
- Mine, to confirm: the places of project rules are shown on the Rules screen only (not among Problems, in the feed or as
  marks in the editor); the rules are one group of their own; Delete asks nothing; results saved by 8.18.0 read as "not
  checked" until the next check.

# BUG-191: a feature made in the background shows no progress (2026-12-30)

Boris, after installing 8.17.1 (the first time he saw 8.15.0's background making): "You moved the making of a new task out of
the main flow into the background. That is good, but now I do not see what is going on: whether the process advances, how long
it takes and so on. I need some progress shown." Status: delivered as pull request #645 (merge commit 708cdf90), released 2026-12-30 as v8.18.0.
Not installed.

## Cause

BUG-188 closed the sheet with Create and left, as the only sign of the work, a dot of 7 points on the toolbar's "+" and a line
in its menu whose time is taken when the menu opens. The data for a real progress was already there and not shown: the call's
live activity (`FeatureAssistant.actions[key].stage`), its start, its assistant and model, and the log of past calls
(`ai-calls.jsonl`: `intake:feature` 77 calls, median 92 s; `intake:bug` 43, median 50 s; `intake:quick-feature` 14, median 51 s).

## Decisions

- Where (Boris chose "a strip under the toolbar"): one line per item across the window, under the top bar. It is seen from
  every tab, covers nothing and goes when the item is made.
- What a line says: the kind and the first words of the request; the step ("Step 1 of 3 · Reading the project and writing the
  specification"); what the assistant is at now (reading files, thinking, writing); a clock that runs; how long this step
  usually takes, from the log of past calls of this project (of every project when this one has too few); Stop. A thin line
  under it fills by the steps done and the usual time of the running one. An item that was not made stays as a red line with
  the reason, Open Again and Dismiss.
- The steps are the real ones: the assistant's call, then (a feature) the request and files kept as sources, then the GitHub
  issue when the integration files one. The assistant tells the making which step it is at.
- The dot on "+" and the list in its menu go: the strip replaces them (Stop, Open Again and Dismiss move to it).
- No percentage: nobody knows how long a call will take. The usual time is said as what it is.

## Plan

- [x] `IntakeStep` and the steps of a kind (`FeatureAssistant.intakeSteps`); `newFeature` and `newBug` tell the step they reach.
- [x] `AICallLog.usualSeconds(of:project:)`: the median of the recent calls that ended well, read from the end of the log, off
      the main thread.
- [x] `IntakeMaking` carries its steps, the running step, when it began and the usual time; `FeatureFlowCoordinator.progress(of:)`
      is what the window says about it.
- [x] `IntakeMakingsStrip` under the top bar; `IntakeMakingsMark` and `IntakeMakingsMenu` deleted.
- [x] Hosted tests on the flow's path: the step and the activity while the assistant works, the step after its call, the usual
      time from a log, the texts of the clock. The strip drawn off screen and looked at; one run in the real app with the real
      assistant through `tools/tests/app-probe`.
- [x] CI's checks, one pull request, version 8.18.0 (minor: a new part of the window), release, records.

## Review (2026-12-30)

What was built

- `IntakeStep` (`writing`, `sources`, `issue`) and `FeatureAssistant.intakeSteps`: the steps of a kind in this project.
  `newFeature` and `newBug` tell the making the step they reach (`onStep`). A quick feature has one step here: it is shown as
  soon as its specification is written, and its preview is told on the feature's own panel.
- `AICallLog.usualSeconds(of:project:)`: the median of the recent calls of a work that ended well, this project's when it has
  three, else every project's; nil with fewer. It reads the last 4 MB of the log, off the main thread.
- `IntakeMaking` carries its steps, the running step, when it began and the usual time; `FeatureFlowCoordinator.progress(of:)`
  gives `IntakeProgress`: the title, the step, the assistant's activity and name, the clock's text and the filled part.
- `IntakeMakingsStrip` under the top bar (`ContentView.windowLayout`). In a narrow window the wording shortens
  (`ViewThatFits`): first the assistant's name goes, then the step's name, the step's number stays.
- Deleted: `IntakeMakingsMark` (the dot) and `IntakeMakingsMenu` (the list in the "+" menu).

Checked

- Hosted: the step, the activity and the assistant while the call runs; the usual time the log gives; the next step after
  the call; a stopped making; the clock, the "about" wording and the filled part; `usualSeconds` on a log the test writes.
  13 tests with the other intake, preview and GitHub checkout tests, 0 failures.
- The strip drawn off screen at 1280, 820 and 620 points with four items in different states, and looked at.
- The real app, invisibly, with the real assistant (`tools/tests/app-probe`, a tiny fixture project): three bugs and a
  feature; "Analysing the problem — Searching project", "Step 1 of 2 · Writing the specification — Reading project files",
  the running clock, and for a fourth bug "0:06 · usually about 15 s" from the app's own log, the line filled to match.
- Clean Debug build with 0 warnings; unused imports 0 in 7 files; architecture lint and SwiftLint clean; pure tier 11 suites.

Not checked

- The strip looked at by a person in the installed app; a making that takes minutes on a large project.

My decisions, to confirm with Boris

- No percentage: the usual time is said as what it is, and the line never fills a step before the step ends.
- Stop is offered only while the assistant's call runs: after it the item exists and its last steps are short.
- The right panel's Tasks still shows a card for the same call while it is open on another item: two places with Stop.
- The other background work of the window (the AI tool jobs' card in the corner) was not changed.

Side effect of the record: `regression_of: BUG-188` in BUG-191 made the app reopen BUG-188 (status `ready`, DEC-009).

# BUG-190: a site in a browser tab cannot show notifications (2026-12-29)

Boris: "The MarkView browser cannot get notifications. It is a bug that must be fixed, so the browser works with
notifications." Status: delivered as pull requests #643 (merge commit aa13618a, v8.17.0) and #644 (merge commit c6c50499), released
2026-12-29 as v8.17.1. Installed 2026-12-29 18:31 on his "reinstall" (5 of 5 windows).

## Cause (measured, macOS 27.3, a plain `WKWebView` as the tabs use it)

- A page has `Notification` and reads `permission` as "default". `Notification.requestPermission()` answers "denied" at once:
  WebKit puts the question to the app through an interface that is not public, the app does not answer it, nobody is asked.
  After that `new Notification(...)` fires `error`.
- With the permission forced to "granted" through the private delegate method, `new Notification(...)` fires neither `show` nor
  `error`: the app has nothing that shows a page's notification either. Both halves are missing.
- `navigator.permissions.query({name: 'notifications'})` rejects with NotSupportedError; `PushManager` does not exist.

## Decisions (mine, to confirm with Boris)

- Public interfaces only. The tab gives its pages MarkView's own `Notification` (a page script, as the console capture and the
  provenance script are), answered by the app; no private WebKit interface, which an update of macOS may change.
- The question is a bar in the tab: "<site> wants to show notifications", Allow / Don't Allow / close. Allow and Don't Allow are
  remembered for the site (scheme, host, port), for the whole app, as cookies and saved passwords are. Closing the bar decides
  nothing and the site may ask again.
- A bell in the tab's toolbar while the shown site has an answer: allowed or not, with the commands to change it or to forget it.
- A page an agent is driving gets no question (nobody may be at the screen); the stored answer still holds. A tab nobody
  watches (a QA player) keeps today's refusal.
- A notification names its site under the title, so a page cannot pass for MarkView or for another site.

## Not possible here (stated, not hidden)

- Web Push: a notification while no page of the site is open in a tab. `PushManager` is absent in an embedded WebKit and the
  push service is not open to apps. A site whose notifications are push only keeps saying they are not supported.
- A notification a service worker shows by itself; icons, pictures and action buttons of a notification.

## Plan

- [x] The page side: `Notification` (permission, requestPermission with a promise and a callback, the constructor, `close()`,
      `show`/`click`/`close`/`error`, `tag` replacing), `navigator.permissions.query` for notifications, and
      `ServiceWorkerRegistration.showNotification` called from a page.
- [x] The answer per site in `Settings` (two keys), read synchronously by the page through the tab.
- [x] The question bar, the bell with its menu, and the note when macOS itself does not let MarkView notify.
- [x] macOS notifications through `UNUserNotificationCenter`; a click brings the window and the tab to the front and reaches
      the page as `click`; dismissing reaches it as `close`.
- [x] Hosted tests on the app's path, with the system's notification centre replaced at its boundary: the question, each
      answer, the remembered answer in a new page, a shown notification and its events, a frame of another site, an agent-driven
      page, a tab nobody watches.
- [x] A real site's page drawn invisibly; the checks of CI; one pull request, version 8.17.0 (minor: a new bar and a new
      toolbar item; the plan said 8.16.1).

## Review (2026-12-29)

What was built

- `BrowserNotificationScript`: the page's `Notification`, in the page's world at document start, in every frame. The
  permission is read synchronously through the tab's `prompt` channel (the provenance script's way; 0.06 ms a read, so
  nothing is cached and a changed answer is seen at the next read). A request, a notification and a `close()` go through
  the `markviewNotifications` reply handler; `click` and `close` come back through `__mvNotificationEvent`.
- `BrowserNotifications`, one per tab: the question (`question`), the person's answer, what is on show for the tab
  (at most 50), the note that macOS refuses (`blockedBySystem`). It decides by `frameInfo.securityOrigin` only.
- `SiteNotificationRules`: a site is scheme, host and port; the answers are two `Settings` keys
  (`browserNotificationAllowedSites`, `browserNotificationRefusedSites`), for the whole app.
- `SiteNotifying` is the boundary to macOS; `SystemSiteNotifications` is the app's (`UNUserNotificationCenter`, the site's
  name as the subtitle, a category with the dismiss action). The app's one notification delegate
  (`ProjectOperationNotificationRouter`) hands a click or a dismissal back.
- `BrowserNotificationBars` (the question, the macOS note) and `BrowserNotificationBell` in the tab's toolbar.
- `BrowserSession` takes its notifications at construction; `BrowserHost` gives every tab of a window one, a QA player none.
  `BrowserHostWindow.hostWindow` and `BrowserSessionHost.browserSessionBringToFront` bring the window and the tab forward.
  A popup of a page answers the tab's channel too (`BrowserPopup.init(... channelAnswer:)`).

Checked

- Hosted: `BrowserNotificationsHostTests` 10 tests and `EditorHostTests.testAWindowsTabComesToTheFrontForItsNotification`,
  0 failures; the other browser and router suites 28 + 12 tests, 0 failures.
- A real page, MDN's "To-do list with Notifications", in a tab outside the screen: its Enable button asked, the question
  named `mdn.github.io`, after Allow the page hid its button, and a task due now produced the page's own
  `new Notification("To do list", { body: 'HEY! Your task "Probe task" is now overdue.' })` at the boundary.
- The bars and the bell drawn to pictures off screen and looked at.
- Core package 484 tests, 0 failures; pure tier 11 suites passed; clean Debug build with 0 warnings; unused imports 0 in
  14 files; architecture lint and the SwiftLint ratchet clean.

A second release the same evening (8.17.1, pull request #644)

- Reading the merged change once more after 8.17.0 was out, I saw that with MarkView as the app in front a page's notification
  was presented as a banner with a sound only, so nothing stayed in Notification Center once the banner had gone.
  `ProjectOperationNotificationRouter.presentation(for:)` now decides the presentation by the kind of the notification (a
  page's: banner, sound and Notification Center; a Cockpit notice and a question as before; a project operation none), and a
  test checks the three kinds. 8.17.0 is superseded by 8.17.1.

CI

- Pull request #643: 13 of 13 checks pass. `WelcomeScreenHostTests.testWelcomeScreenMotionAndFrames` failed in the first run
  ("every bug in motion faces the way it moves (0 of 0, 21 bugs)": no bug had moved between the frames) and passed when its
  lane was run again on the same tree.
- `main` at aa13618a: `UIStudioSessionHostTests.testAuthenticationAndRecovery` went over its 10 minutes at its first check
  ("Sign-in always passes in the mock-up") in lane 1; the same test passed in the pull request's run of the same tree. The run
  was then cancelled by the next push to `main`. Neither test reaches the browser tab's code. Both are worth a bug of their
  own; asked Boris.

Not checked

- The macOS banner itself, its sound, the click on it and the dismissal in the signed, installed app: the tests replace the
  notification centre at its boundary, and the test host would have asked Boris for the permission on his screen.
- The question bar and the bell pressed by a person; a site Boris uses (he did not name one).

My readings, to confirm with Boris

- The answer is per site and for the whole app, not per window or project.
- A notification is shown whatever is in front, also while its own tab is being looked at: the page decides when to notify.
- A site may ask without a click of the person (Safari requires one); the bar is not modal, so a page that asks at load
  costs one bar.
- A page an agent is driving gets no question and the answer "default"; an allowed site still notifies from such a tab.
- Closing a tab takes its notifications off the screen.
- No list of all sites with an answer: the bell changes the answer for the site that is shown.

# Close Browser, and the console's tab commands (2026-12-29)

Boris: "In the main window Close Documents closes the documents well. Add Close Browser there, to close all the browser
windows: the browser itself or GitHub inside it, all of them. Only what opens by default from the top buttons stays. And for
the console, where every tab is shown separately: close all to the left (to the left, not to the right), moving left and right
when there are many tabs, close inactive, close, close all." Status: merged (pull request #641), released with 8.16.0.

## What exists

- The editor's tab menu (`TabBarView.closeItems`): Close, Close Others, Close Tabs to the Right, Close Documents, Close All.
  Close Documents closes the file tabs and keeps the tool tabs. Browser pages are `.browser` tabs, GitHub items `.github` tabs.
- The tab strip shows ‹ › only while the tabs do not fit.
- The console (`AITerminalPanel`): a strip of terminal tabs in a plain horizontal scroll view, a cross on each tab, no menu and
  no arrows. Closing a terminal ends what runs in it, without a question. A tab shows whether its program ended (grey dot) and
  whether its assistant works now.

## Decisions

- Close Inactive closes the terminals whose program has ended and those whose assistant does not work now; the shown tab and
  the working assistants stay (Boris: "Завершённые и простаивающие").
- A command that would end an assistant that works now asks once, for all of them (Boris: "Спросить один раз").
- Close Browser closes every browser tab and every GitHub tab, whichever is shown; the tool tabs and the documents stay
  (my reading of "the browser itself or GitHub inside it").

## Plan

- [x] `TabsController.closeBrowser()` and "Close Browser" in the tab menu, beside Close Documents; disabled when there is
      nothing to close.
- [x] The console's tab menu (right click): Close, Close All to the Left, Close Inactive, Close All.
- [x] One question before a command ends something that works now: which terminals, End or Cancel.
- [x] ‹ › on the console's strip while the tabs do not fit, the editor strip's own arrows (one implementation for both).
- [x] Hosted tests on the app's path: what each command closes and keeps, which tab is shown afterwards, the question asked
      once and Cancel closing nothing.
- [x] The real app, invisibly: the strip with more terminals than fit shows the arrows and they move it.

One pull request; the release (8.16.0) is shared with the contact points below.

## Review (2026-12-29)

Merged as pull request #641 (merge commit 796a61c8), no version bump: it is released with the contact points as 8.16.0.

What was built

- `OpenTab.isWebPage` (a `.browser` or a `.github` tab) and `TabsController.closeBrowser()`: the sites are stopped
  (`BrowserSession.close()`), the pages go, the active tab passes to the nearest tab that stays. Nothing is asked: a page has
  nothing to save.
- `AITerminalsController.Closing` (`leftOf(id)`, `inactive`, `all`), `isInactive(_:)`, `terminals(closedBy:)` and
  `closeAITerminals(_:)`. A terminal is inactive when its program is not running, when it is back at its shell
  (`shellInForeground == true`), or when its assistant's own session says it is idle. Everything else counts as at work,
  an unknown state included.
- The console's strip uses `TabStripScroller`, `TabStripScrollHook` and the new `TabStripScrollButton`, moved from
  `TabBarView.swift` to `Views/Shared/TabStripScrolling.swift`; the editor strip uses the same three, its private arrow button
  is gone. The shown terminal is kept in view.

Where the result differs from the plan, and my readings (to confirm with Boris)

- "Each disabled when it would close nothing" holds for Close All to the Left (the first tab). Close Inactive is offered
  whenever there are two terminals or more: whether a terminal is inactive is not a value the panel observes, so a disabled
  item could be stale; chosen with nothing inactive, it closes nothing.
- The question is asked when any terminal to be closed is at work, a shell with a running command included, not only an
  assistant. The cross and "Close" close one terminal without a question, as the cross did before: his answer was about the
  commands that close several.
- Close Inactive also closes a terminal that was never started (restored with the folder and not shown yet): no program runs
  in it.
- Close Browser keeps the documents as well as the tool tabs; "only what opens from the top buttons stays" could also be read
  as closing the documents too. Close Documents is there for those.

Checked

- Hosted: `testConsoleTabCommandsCloseTerminals` (new; real terminals and a stand-in assistant at work),
  `testTabsControllerLifecycle` with the new `closeBrowser` check, `testClosingAWindowAsksBeforeStoppingItsAgents`,
  `testRealAITerminalsLifecycleAndPersistence`: 4 tests, 0 failures.
- The real app, invisibly (app probe): nine shells in the console, ‹ › appear, the left one moves the strip and the right one
  brings it back and is dimmed at the end; the editor strip, with eight tool tabs in a narrow window, still shows its arrows
  and they move it.
- Clean Debug build 0 warnings; SwiftLint 0; architecture lint exit 0; unused imports: 1 warning in 6 files, the one already
  allowed for `DocumentState.swift`; `swift test` 474 tests, 0 failures; pure tier 11 passed.

Not checked

- The right-click menus themselves in the real app (a pop-up the probe cannot hide), and a real mouse wheel over the
  console's strip. The commands behind the menu items are the ones the hosted test runs.
- `gh pr merge` answered 504 while the merge went through; the remote branch was deleted by hand afterwards.

# A project declares how it reaches AI, a database or a cache (2026-12-29)

Boris, 2026-12-29: yes to "may a project declare its own contact points?" (the question left open by BUG-186).
Status: delivered as pull request #642, release 8.16.0 (2026-12-29), together with the tab commands above. Not installed.

## Why

Since 8.13.0 X-Ray reads AI, Database and Cache from facts of the code: a known library that is imported, a service address,
an SQL statement, `session/prompt`, an assistant's program that is started. A project that reaches the resource through a
wrapper of its own has none of these facts where the wrapper is used. MarkView is such a project: every assistant call goes
through `AIOperation`, and its own map shows AI in 11 blocks (the six places that hold an address or send `session/prompt`),
where about 130 places run an operation. Putting MarkView's names into the generic rule would be the guessing by name that
BUG-186 removed. The owner of the project knows the wrapper; the project says it.

## What exists

- The facts are read in `Packages/MarkViewCore` (`LivingResources`, `ResourceLibraries`): a fixed table of libraries per
  language, names bound by imports, names given to what those make. Swift, Go, Rust, C and Ruby do not follow a name from one
  project file to another; TypeScript and Python do.
- A block's evidence is a short text (`touchSigns`: "client (anthropic)", "api.openai.com"); the Living page shows it as the
  "why" of the AI, Databases and Cache lists.
- The index already knows every declaration of the project (`StaticSymbol`: name, container, kind, file, lines) and the calls
  it could resolve to one declaration.
- Per-project files the person edits: `audit-rules.json` and `audit-custom-rules.json` in the project root, committed with the
  code, each with an editor in the Audit tab; `.dde/living-groups.json` (local) for regrouping from the Living page, with a
  count of rules that no longer match.
- Nothing lets a project say anything to `LivingResources`.

## Proposal

- A file in the project root, committed with the code: `xray-contact-points.json`. Each entry names one declaration of the
  project (a type, a function or a method by its qualified name, with its file when two share a name), the resource it reaches
  (AI, database or cache) and an optional note.
- An entry is checked against the index: it must be a declaration of the project. An entry that matches none is shown as
  stale, with its text, and marks nothing. No pattern, no part of a name.
- A block touches the resource when it uses the declared declaration: it calls it, calls a member of a declared type, or holds
  a value of a declared type that it uses. The evidence names the declaration and says it is declared by the project
  ("AIOperation · declared by the project"), and leads to the entry.
- The Living page: a block's or a type's details offer "This is how the project reaches…" (AI / Database / Cache), and the AI,
  Databases and Cache lists show the project's declarations with Remove and the stale ones. The file can also be edited by
  hand; the page follows it.
- MarkView declares its own (`AIOperation`, `ACPAssistant`, `CLICompletion`) in its repository as the first real use.

## Decisions

- How it is made: from the Living page and by hand (Boris: "Из картинки Living и файлом").
- How far it reaches: only the blocks that use the declaration directly (Boris: "Только прямые").
- Where it lives: the project root, committed with the code, like `audit-rules.json` (my choice, not asked).
- Which resources: AI, Database and Cache, the three he chose for BUG-186 (my choice, not asked again).

## Plan

- [x] Measure first, on MarkView and on one TypeScript project (numbers in the review; the samples were read).
- [x] The file, its schema and its store (`xray-contact-points.json`, versioned, written atomically), read with the map.
- [x] Entries resolved against the index's declarations; stale entries counted and listed.
- [x] `LivingResources` takes the resolved declarations: uses within a file and from other files. Not for every language the
      index reads (see "Deviations"). The evidence names the declaration.
- [x] The Living page: declare from a block or a type, the list with Remove, the stale ones.
- [x] MarkView's own `xray-contact-points.json` (`AIOperation` and `ACPAssistant`; `CLICompletion` left out, see the review).
- [x] Package tests on small sources (Swift, TypeScript, Python): a declared wrapper marks its users and nothing else; a stale
      entry marks nothing; a second declaration of the same name in another file is not taken for the first.
- [x] The real app's page, invisibly: MarkView's own map shows the assistants' callers under AI, each with its evidence.

Acceptance: on MarkView the AI list holds the blocks that run an operation (the number measured in the first step, each with
the declaration as its evidence), and no block is marked that does not use a declared declaration. One pull request, version
8.16.0.

Not included: the Security group and the other places still decided by words (listed under BUG-186), and declarations of
things outside the project (a library the table does not know): that is a line in `ResourceLibraries`.

## Review (2026-12-29)

Delivered: pull request #642 (https://github.com/t-boris/MarkView/pull/642), merged; release 8.16.0
(https://github.com/t-boris/MarkView/releases/tag/v8.16.0), one bump for #641 and #642.

Measured (the counts are of blocks of the Living map):

- MarkView, 20,949 blocks, with `AIOperation` and `ACPAssistant`: AI 7 -> 110 (82 by `AIOperation`, 22 by `ACPAssistant`, the
  rest by facts of the code as before). Classification 6.6 s -> 6.9 s. Blocks whose lines hold a declared name and stay
  unmarked: 3, all right (the word in a string of `SourceEffects.swift`, twice in `tools/lint/architecture/count_rules.py`).
- MarkView with `CLICompletion` as well: AI 251. The extra 140 mostly pass `CLICompletion`'s data types on (which assistant
  is chosen, a result handed further) and do not call a model; every call goes through `AIOperation` (the `clicompletion`
  lint keeps it so). So MarkView's file declares two, not the three the plan named. One click adds the third.
- A TypeScript project (4,712 blocks), the function that opens its database and the one that asks its model: database
  228 -> 262, AI 2 -> 4; nothing with either name left unmarked.

Deviations from the plan, all mine and to be confirmed:

- An entry names a top-level type or function. A method or a nested type is not an entry: its users are found through the
  type. The plan said "a type, a function or a method by its qualified name".
- "Every language the index reads" is not met. A use in another file is found where the index resolves it: a type reference
  to the one declaring file (Swift, Java, Kotlin, Scala, C#, Dart, Objective-C) and the import chain of TypeScript, JavaScript
  and Python. Go, Rust, C and Ruby, and a Swift free function called from another file, stay unmarked rather than guessed.
- A function of the declared type itself is marked too (`ACPAssistant.parseJSON` is under AI): the type is the way to the
  resource. Types nested in it are not, unless their lines name it.
- The lists: the plan put the declarations into the AI, Databases and Cache lists; they are at the head of those lists of
  the whole program only. A level below shows the marked blocks with the reason, without the declarations.
- A declaration the code does not hold is refused when made from the page; one written by hand stays in the file and is
  shown with its reason. The app never rewrites a file it could not read.

Found on the way and fixed in the same pull request, because the declarations multiplied them:

- A prompt kept apart from its call was tied to it through a project-wide table "name -> the first prompt of that name". With
  a hundred AI blocks naming `system`, each showed the first `system` of the project (the Book's prompt under the audit's
  call). Now the name ties only inside the file, and only while the file has one prompt of that name.
- The scan kept the entry scenarios per generation of the index, so a declaration made under unchanged code would never have
  reached them. They are kept per generation and declarations now.

Checked: `swift test` 484 tests, 0 failures (10 new); hosted `LivingPageHostTests` and `XRayContentHostTests` 21 tests, 0
failures; MarkView's own picture drawn invisibly from its index with its two declarations and read (the AI list with the
declarations at its head, a block of `AuditSemanticPass` with its own prompt, `AIOperation.execute` with "declared as the
project's way to AI: 82 blocks"); clean Debug build 0 warnings; SwiftLint 0; architecture lint; unused imports 0;
`check:editor`; pure tier 11 suites.

Not checked: the buttons pressed by a person in the installed app (the page was driven by script in the app's test host);
a declaration in a Java, Kotlin, C# or Dart project (covered by the same resolved references as Swift, not run on a real
one); entry scenarios follow a declaration made on the page at the next Rescan, not at once.

# BUG-189: UI Studio starts a project's server on a port that cannot be bound (2026-12-29)

Boris, 2026-12-29: yes to filing the unstable CI test (`UIStudioSessionHostTests.testServerOfAnotherProject`, "Address already
in use", pull request #638). Status: delivered as pull request #640, release 8.15.1.

- [x] Read the CI log (run 52541704968, job hosted-tests (4)): the project's own server, started beside another project's,
      ended with `OSError: [Errno 48] Address already in use` on the port MarkView gave it.
- [x] Cause in the app, not in the test: `WebAppPreview.freePort(after:)` called a port free when nothing accepted a
      connection on the loopback interface. A socket that is bound and does not listen holds the port and refuses the
      connection. Measured with eight kinds of holder: the connection test saw three, a bind test refuses all eight.
- [x] `freePort(after:)` binds the candidate on every address, IPv6 and IPv4, without marking it for reuse, and lets it go.
- [x] A check that holds the next port without listening and starts a session: failed before with the CI's message, passes
      now; the session suite (17 tests) and the lifetime suite (38) pass.

## Review

- Which process held the port on the runner is not in the log, so "the same cause" is shown by the same message from a holder
  of the same kind, not by the runner's own holder.
- Not closed: a port taken between the test and the server's own bind (the server's start time).
- macOS hands out the system-chosen ports in a row. A test that takes one for "another project's server" makes the next
  number the port most likely to be given to anyone a moment later; real projects expect 3000 or 5173, far from that range.

# Making a new feature must not hold the window (2026-12-29)

Boris: "When I create a new feature the app analyses it for a long time and blocks the screen. Move this to the background:
create the feature, let the app prepare it in the background, and when it is ready open the feature's right panel. Until then I
must be able to move around the app; now it is completely blocked." Status: delivered 2026-12-29 as BUG-188, pull request #639, release 8.15.0 (approved by Boris the same day: "several at
once", "all three"). Not yet tried by Boris. The review is at the end of this section.

## What was found

- The work is already off the sheet: `FeatureFlowCoordinator.submitIntake` runs it in the window's `TaskBag`. What holds the window
  is the sheet itself. `IntakeSheet` is a window sheet (`WorkspaceWindow+Events`, `.sheet(item: $requests.intake)`); after Create it
  stays open with "Analyzing…", Cancel is disabled, and the flow closes it only when everything is made.
- For New Feature "everything" is one assistant call that reads the project (`intake:feature`, minutes), then the sources and the
  GitHub issue. New Bug waits the same way (`intake:bug`). Quick Feature already closes after its first call and finishes the rest
  behind the window, but that first call is also minutes.
- The right panel's Feature tab already shows a card for every running assistant call (title, stage, time, Stop) and keeps a
  failed one. Nothing outside that tab says that something is being made.
- A second Create is refused while one runs (`sheetAwaitsIntake`, and the call's fixed key).

## Plan

- [x] Create closes the sheet at once. The flow keeps what is being made as a list of its own (kind, the person's text and files,
      when it started, running or failed with the reason); `sheetAwaitsIntake` and the sheet's `working` state are deleted.
- [x] While something is being made the "+" button of the toolbar carries a mark (a blue dot; red when something was not made),
      and its menu names what is being made (first words of the text, the time, Stop). The card in the Feature tab stays as it is, with a title of its own ("New feature").
- [x] When the feature is made: the right panel opens on it (Feature tab, Explore stage; Build for a quick feature) and the Issues
      list selects it. The document open in the editor is not replaced: the person may be writing there.
- [x] A bug: the right panel shows a bug only while its report is the open document, so the report opens in the editor as today.
- [x] When it fails nothing is lost: the mark turns red, the menu says why, and "Open again" brings the sheet back with the text,
      the files and the reason. Closing the folder or the window ends the work, as today.
- [x] One path for New Feature, Quick Feature and New Bug (one sheet, one `submitIntake`); "I Need to Understand" and "New
      Research" already close at once.

- [x] Several may be made at once (Boris: "several at once"): every making has a key of its own, the menu lists them all, and the
      panel opens on the one that was made last.

## Checks

- [x] Hosted tests of the flow (`FeatureFlowIntakeHostTests`, rewritten for the new behaviour): the sheet's request is gone as
      soon as Create returns while the assistant still works, and the window's tabs and panels are as they were; when the answer
      comes the panel is on the feature and no document was opened over the person's; a failure keeps the text and the files and
      "Open again" returns them with the reason; closing the folder leaves no feature behind.
- [x] The real app, invisibly (`tools/tests/app-probe`), with the real assistant on a small project: Create, the Git tab opened
      while the feature was made, the right panel open on the feature under a minute later.
- [x] Build, `swift test`, lints, pure tier, the changed suites.

## Delivery

One pull request, version 8.15.0 (minor: a noticeable change of behaviour), release.

## Review (2026-12-29)

Pull request #639, version 8.15.0.

- Create closes the sheet at once (`FeatureFlowCoordinator.submitIntake`); what is being made is a list of the flow
  (`IntakeMaking`), drawn by the toolbar's "+" (`IntakeMakingsViews.swift`).
- Several are made side by side: a call key per making; a bug's number is held until its report is written
  (`FeatureStore.takeBugID`), which also closes the same race with `markview_create_bug`.
- Found in the real app, not by the tests: the code that "showed" a made feature set the panel's column (`showTOC`) and never
  opened the right panel (`terminalVisible`). On a window with the panel closed nothing appeared. It now opens.
- Found on the way: the attachments of a bug report that was not written stayed in `docs/bugs/assets`, and the next try, which
  took the same number, could not copy its own and dropped them from the report. They are removed with the failed try.

Done differently from what a reader of the request might expect, to confirm with Boris:

- A feature made in the background does not open its overview in the editor and does not switch the left panel to Issues: the
  person may be writing elsewhere. Before, both happened. A bug still opens its report (the panel shows a bug by its report).
- What is not made does not bring the sheet back by itself (it would take the keyboard): the "+" turns red and "Open Again" in
  its menu returns the text, the files and the reason.
- While a bug report is the open document the right panel stays on that bug; the new feature shows when the report is left.

Not done:

- Nothing survives quitting the app while something is being made (as before: the request is lost with the process).
- The making is not announced outside the window (no system notification).

Checks: `testRealFeatureFlowIntakeSubmission` (five scenarios), `EditorHostTests` + `FeaturePreviewHostTests` +
`ControlToolRunnerTests` 308 tests with one failure that `main` has too on macOS 27.3
(`testAClosedWorkspaceWindowLetsGoOfItsView`, BUG-138's open holder; not part of this change); clean Debug build 0 warnings;
SwiftLint 0; unused imports 0; architecture lint; `swift test` 474; pure tier 11 suites.


# BUG-187: the Living form below the top level cannot be read (2026-12-29)

Boris, with a screenshot of broker-fabric (risk > "Position risk and closing capacity" > Service): "Completely useless
Living Display". Status: delivered 2026-12-29 as pull requests #635, #636, #637, #638 and release 8.14.0 (approved by Boris the same
day: "all three parts"). Not yet seen by Boris in the app. The review is at the end of this section.

## What was found (reproduced on a copy of broker-fabric, same picture as his)

- **A level holds any number of parts; the picture is made for about thirty.** That level has 203 bodies: six columns
  of 34 rows, a body is a dot of about 3 px, 40 names are drawn over each other. 41 of the project's 194 class levels
  hold more than 40 parts (10 over 100, the largest 517); 72% of its functions are behind such a level. The top level
  (27 bodies) is readable.
- **One type is drawn as many parts of one name.** 63 of the 203 bodies are called "Service": one Go type, one part
  per file, because `classes()` joins the files of a type only when its name is declared once in the whole project.
  53 types are drawn as 532 bodies.
- **A chosen part says little**: the rest stays as faded names over each other, two lines are drawn, everything else
  is "Rest of the program".
- **Two counts under one name**: 221 on the picture (functions), 111 in the list (parts).
- Not from 8.13.0: the map and the form are the same in 8.10.0.

## Plan

### A. One type is one part (core)

- [x] `SourceIndexSnapshot.classes()`: a part of a type written in another file belongs to the declaration of its own
      package. For Go the package is the folder of the file: a method's receiver is always a type of the same package
      (a fact of the language, not a guess from the path). Other languages keep today's rule.
- [x] Test through the map (`LivingMap.make`): two services, each with a `Service` in three files, give two parts.
- [x] Count on broker-fabric: risk's level 203 -> 140, no name repeated in it. (The count "532 -> 53" was not
      taken again; see the review.)

### B. A level never holds more than the picture can show (core, needs the owner's decision)

- [x] A level of more than 40 parts is divided again by the calls between its own parts (`SourceCommunities`, the same
      detection that divides a system today), as often as needed. Trial on broker-fabric: risk's 140 parts become 8
      groups (40, 23, 21, 9, 7, 5, 2, 2) and 31 parts that call nothing inside the level; levels over 40 go from 34
      to 11, and those 11 are only such parts.
- [x] The parts of a level that link to nothing inside it are one body, "Not linked inside this part". Built
      differently from this line: it opens as a picture of its own (laid out by part C), not as a list in the panel.
- [x] A group is named by its most used type ("Around <type>"). Naming by the assistant is not built.
- [x] The path above the picture and the panels follow a depth that is no longer fixed at three.

### C. The picture of one level (page)

- [x] `layout` takes its columns and its spacing from the room between the side panels and the count.
- [x] A name is drawn where it has room or not at all (it shows under the pointer); no name covers another.
- [x] With a part chosen: the chosen part and what it is linked with keep their names, the rest has none.
- [x] The ends count what the list beside them counts, and say what is counted (in the hint of the number).

### Checks

- [x] A hosted test on a generated project of 200 parts: every drawn name is free of every other, every body is
      at least 6.5 points on screen (3.5 before). "No level over the limit" is not reached; see the review.
- [x] Pictures of the levels of broker-fabric before and after, looked at before the release.

### Delivery

One pull request per finding (A, B, C), one release, one bump.

## Review (2026-12-29)

Four pull requests, one version bump (8.13.0 -> 8.14.0), one release:

- **#635 (A)** one Go type is one part however many files hold its methods: `classes()` joins the files of a type
  inside its package (the folder). The reported level: 203 bodies -> 140, no repeated name.
- **#636 (found while testing B)** a reference to a type or to what it keeps was counted as a link to the first class
  of the file. Every declaration a class owns now leads to that class (broker-fabric: 8,342 -> 8,409 links).
- **#637 (B)** `LivingMap.sections` (`LivingSections.swift`): a module of more than 40 drawn classes is divided by the
  calls between its own classes, and a group again while it is too large; a move rule of the person's grouping finds
  the groups again. The page opens a group as a step of its own between the module and the class.
- **#638 (C)** layout from the room between the side panels and the count; labels placed in turns (what must be read,
  names, numbers on lines); a chosen part keeps its own name and those of what it is linked with; the ends show the
  number of the list.

Measured on the copy of broker-fabric (drawn invisibly at 1840 x 1040, looked at):

- The reported level (risk > Position risk and closing capacity): 203 dots -> 9 named groups (40, 23, 21, 9, 7, 5,
  2, 2 classes and 31 not linked); its largest group opens as 40 named classes; its ends read 10 and 77, as the list.
- Pictures of more than 40 bodies: 35 of 189 levels -> 14 of 566 pictures; of more than 100: 11 -> 3; largest 493 ->
  184.
- The two largest pictures left (184 and 170 bodies) fill the room between the panels with names free of each other.

Not done, or done differently from the plan:

- **Levels over the limit remain: 14.** Ten are groups of classes that call nothing inside their level (170, 76, 52,
  47 and smaller), four are levels the calls do not divide (184, 49, 45, 41). The code gives no reason to divide
  them; part C makes their picture readable instead of dividing them by something that is not in the code.
- **The unlinked classes open as a picture, not as a list in the panel** (the plan said a list).
- **A group is named by the code only** ("Around <most used class>"); the assistant does not name groups yet.
- **The count "532 bodies of 53 types -> 53" was not taken again** after #635; after it 194 bodies of the project
  still share a name with another body of their level, and what they are was not looked into.
- The panel of a group says "6 classes" where its picture has 40 bodies: the panel counts types, the picture counts
  types and files of free functions. Not changed.
- In a small window with both panels open a level of 200 bodies draws its smallest body 7 points across.
- Not seen by Boris in the installed app; the pictures were drawn by a temporary hosted probe on a copy of his project.

Checks: `swift test` 474 tests; `LivingPageHostTests` 7 tests (two new, the one for part C fails on every assertion
against the page code before it); clean Debug build 0 warnings; SwiftLint 0; architecture lint; unused imports 0;
editor type check; `editor.bundle.js` equal to its sources; pure tier 11 suites. CI of #635, #636, #637: 13 of 13.


# Two conclusions drawn from text instead of the fact (2026-12-28)

Boris: "fix two fundamental problems, they can affect much else": UI Studio still does not start his project
(`servicing_portal_frontend`, screenshot: "Starting `npm start`" with no end), and X-Ray "finds some AI" in that project
("AI · 39"). Status: done. Boris chose "read the ports of the processes" and "AI, Database and Cache", and added:
"never decide a type by a name alone, and never by a substring". BUG-185 (PR #633) and BUG-186, one release 8.13.0.

## What was found (both reproduced on a copy of his project)

1. **UI Studio.** `npm start` runs a zx script that runs `next dev -p 8080`. zx prints the child's error stream only, so
   the output never holds "Local: http://localhost:8080". The server listens on 8080 within seconds. MarkView learns an
   address two ways: a local URL in the output, or one of the ports it guessed from the script text and the framework
   (here 3000 and 3001, the defaults of Next). Neither holds, so it waits three minutes beside a server that is up.
   Same output here as on his screenshot; `lsof` shows the group listening on 8080 (page), 9229 and 9230 (Node debugger).
2. **X-Ray.** `LivingResources` marks a function as "AI" when a line matches a word list; one alternative is
   `\w*(?:LLM|Llm|_llm)\w*`. `INSTALLMENT` contains `LLM`. All 193 matching lines of the project are INSTALLMENT(S) and
   ENROLLMENT; the project has no AI. That alternative was itself the patch for an earlier false hit (`fillMode`).

The common defect: a conclusion is taken from text that happens to match, where the fact itself can be read.

## Plan

### A. UI Studio: the address is read from the processes, not from text (bug record to file)

- [x] The address of a server the session started is a TCP port its own processes listen on (the process group it
      started and their descendants, read with libproc as `WebAppPreview.listeners` already does). The printed URL and
      the declared ports only choose among those ports; they are no longer the only way to learn one.
- [x] A debugger's port is never the page. Done differently from the plan: the port is read from the start flags of
      the process that listens on it (`--inspect…`, `--inspect-port=` in its arguments or `NODE_OPTIONS`), not from the
      `ws://` line of the output, which is text again.
- [x] Several ports left and nothing chooses: the one that answers with an HTML page; none or several: say which ports
      listen and ask for `.markview/preview.json`.
- [x] Reuse of a server that already runs: any port a process started in the project's folder listens on, not only the
      guessed ports (today a `next dev` running in a terminal on 8080 is missed and a second one is started).
- [x] Delete what this replaces: the every-fourth-round probe of guessed ports in `awaitAddress`.
- [x] Tests (hosted, the session's own start): a server that prints nothing and listens on an undeclared port, with a
      second "debugger" listener; a running server of the project on an undeclared port is reused; two page servers.
- [x] Real run: the copy of his project through `tools/tests/ui-studio-live-run.sh … load` before and after.
- Known and not in this plan: his script replaces `NODE_OPTIONS`, so MarkView's Node preload (the scenario's clock in
  the server process) is not loaded in that project. To report, not to fix here.

### B. X-Ray: a resource is touched when the code uses it, not when a word matches (bug record to file)

- [x] AI: a function touches AI when its lines use a name its file imports from a model library (per-language list of
      packages), name the address of a model service, or start an assistant's command-line program. No word list; the
      MarkView-only names (`AIOperation`, `CLICompletion`, `mcp…`, `codex…`) leave the generic rule.
- [x] No spreading along calls: the parts that hold the contact points link to AI, the rest reach them by the call
      lines the picture already draws.
- [x] One source: `SourceEffects` (kind `.ai`, the "consciousness" role) and `EntryScenarios` use the same reader.
      Acceptance: word lists that decide "AI" = 0.
- [x] Scope (Boris): AI, Database and Cache. Evidence, the same for the three: a name the file's imports bind to a
      library of that kind (`ResourceLibraries`: the exact registered name per ecosystem), a name the file gives to what
      such a library makes (also across the files of the project that import it), an SQL statement, the address of a
      model's service (the whole host), a request of an assistant's protocol, the start of an assistant's program.
- [x] Tests (package): his project's shapes (INSTALLMENT, ENROLLMENT, a person named Claude in mock data) give no AI;
      an import of an SDK, a service address and a CLI start give AI; MarkView's own providers still do.
- [x] Real run: the map of the copy of his project shows no AI; MarkView's own map still shows its assistants.

### Delivery

One release for both (one bump, minor), two pull requests, after the suites and the two real runs.

## Review

- **A (PR #633).** `WebAppPreview+Processes.swift` reads the listening sockets of the started process group and of the
  processes in the project's folder. On the copy of his project the address is found on 8080; 9229 and 9230 are left
  out by the start flags of the processes that hold them. Hosted: 2 new tests, lifetime 38, session 17, web QA suite,
  0 failures. The page itself does not compile here (the private packages of his company are not installed), so the
  run proves the address and the first load only.
- **B.** `LivingResources.swift` + `ResourceLibraries.swift` replace the word rules for AI, Database and Cache;
  `SourceEffects` holds no word that says "a model". Counts (blocks that touch the resource, before -> after):
  his project AI 78 -> 0, Database 1 -> 0, Cache 11 -> 2 (React's `cache`, imported from `react`);
  MarkView AI 1115 -> 11, Database 512 -> 140, Cache 457 -> 4. `classify` of MarkView: 9.9 s -> 9.5 s. Package tests 471.
- **What the new reading does not see.** A project's own wrapper: MarkView starts its assistants through
  `provider.binaryName` and its own `Subprocess`, so the blocks that call `AIOperation`/`CLICompletion` are no longer
  "AI" (they were by MarkView's own names in the generic rule). The blocks that hold a service address or send
  `session/prompt` are. Open for Boris: a project may declare its own contact points; not built.
- **Still decided by words, counted and not changed (outside the approved scope):** the Security group
  (`LivingResources.guards`, 214 blocks in his project), `SourceEffects` kinds, roles and layers (11 patterns),
  `OrganismFunctionExtractor` (9), the Neon and MCP checks of the deployment discovery (substring).
- Languages without an import reader (Java, Kotlin, C#, PHP) show a database only by an SQL statement.

# UI Studio: a change that is made files no record (2026-12-27)

Boris: "Do not create an issue automatically when the fix is already made. It takes very long to close it afterwards."
DEC-017 supersedes DEC-008 and REQ-012.

- [x] Deleted: `UIStudioSession+Tracking.swift`, `UIStudioTracking.swift`, `UIStudioTrackingLine.swift`, the `Tracking` and
      `ChangeKind` types, the assistant's repair/change classification (prompt, schema, plan), `FeatureStore.bugClosingStatus`.
- [x] Tests: the record suites are gone (`UIStudioTrackingHostChecks`, `UIStudioChangeTrackingTests`); the session flows now
      check that an applied, an undone and a context change leave no feature and no bug report, and that Export is the only
      feature of the project.
- [x] Hosted: session 4, other UI Studio suites 34, 0 failures; architecture lint (silent-decode allowance 56 -> 55).
- [ ] Open (Boris to choose): how UI Studio hands the changes to git: commit to main, a pull request, or one open pull
      request that collects the session's changes. Not built.

# BUG-179: the Audit's external tools in a repository of several applications (2026-12-27)

- [x] `AuditTool.plan(in:)`: where a tool runs; `notSetUp` when the project has nothing for it.
- [x] Runs per folder, merged; the folder's own `node_modules/.bin`; nvm's global tools found; `node` on the script's PATH.
- [x] Findings are problems of four new rules, kept through re-checks, only in the project's own files.
- [x] Tools section: install command with Copy, folders, a tool that is on can be turned off; Rules notes.
- [x] Package tests 13, hosted 18, the real tools on a clone of the reported project (released in 8.9.0).
- [ ] Not done: built-in results before the tools end; Periphery for an Xcode project without `.periphery.yml`.

# Living form: side panels and a wider picture (2026-12-27)

Boris: the panels "take either too little room or too much"; then, on the pictures, "the elements stand too close,
spread them"; and "the picture need not stay between the panels".

- [x] Both panels are dragged by a strip on their inner edge (double click: the usual width) and fold away; the sizes
      are kept per project (`markview-living-panels.js`).
- [x] The picture has the whole view, the panels lie over it; it is fitted to what the header and the bars leave free
      and centred in what the panels leave free.
- [x] The parts stand wider apart and the rows use the height of the room.
- [x] Hosted test: drag, limits, fold, another project, back (released in 8.9.0). Pictures of the real MarkView project.
- [ ] Not built: moving a panel to another place. Asked Boris whether he wants it.

# Living without the Layers mode (2026-12-27)

Boris: "I see no use in Layers in Living, remove them altogether". The layers of the Audit are another thing and stay.

- [x] Mode list: Living form, Deployment, Applications.
- [x] Deleted with it: the floors layout, its lines, colours and hover, the legend of block kinds, the call flows of a
      search result that only that picture drew (page and `LivingSearch`).
- [x] Hosted test: three modes, each shows its own picture (released in 8.9.0).

# BUG-178: X-Ray overlays on the Code view (2026-12-27)

Boris: "the overlays in Code seem not to work, fix them all".

- [x] Looked at every overlay on the real MarkView project, one picture each (Darcula).
- [x] Size: boxes sized and coloured by lines of code, in the layered Code view too.
- [x] Freshness: compares the boxes on screen, middle file of a box, warm to grey.
- [x] Overlay colour fills the box; one short fact in a layer's title; the map is fitted again.
- [x] `XRayOverlayHostTests`: 7 failures before the fix, 0 after; 619 hosted tests pass (released in 8.9.0).
- [ ] Not checked: the pull request overlay with a real pull request.

# BUG-175 part 6: slow X-Ray opening and application map (2026-12-27)

Approved by Boris: "yes, do both".

- [x] Links shown application by application; code analysis beside the map (hosted test).
- [x] Opening: layer of each file read once, entry points after the screen, Living map 4x faster (8.6.6).
- [ ] Not done: loading only the open view (would save about 1 s); first cold read of the index (about 7 s).

# BUG-175 part 5: names and the application map for projects of any size (2026-12-27)

Approved by Boris: "fix: names and map for projects of any size".

- [x] The size cap holds back code analysis only; names and the map run when the project is opened.
- [x] Names before the map; index read back off the main thread.
- [x] Hosted test on a project above the cap (8.6.5).
- [x] Faster application map and X-Ray opening: approved, done in part 6 below.

# Living code: systems from links, a 3D view of functions, classes and systems (2026-12-25)

Boris approved the third preview: "implement it, with diving into a cloud, a module, a file". A class is an object of its own
(state, methods, relations) between the module and the function. Kept features of Code Organism: revision comparison, scenario
simulation, security layer, boundary editing. Dropped: trace import and recordings. Branch `feat/living-code`.

The rules: the brick is a function; grouping uses resolved links only (no folder, name prefix or manifest signal); every
language goes through the same code above its parser.

- [x] 1. Systems from links (Core). `SourceIndexGroups` forms components from communities of files over resolved calls and
      references; widely used files join the system that uses them most; files without links stay unassigned. The name-prefix,
      Go-package and script-entry grouping is deleted. Organism organs, boundary editing and the Code view follow.
- [x] 2. Classes (Core). Every parser reports the type that owns a function, its stored properties and its supertypes; computed
      properties are bricks; parts of one type in several files are one class; class-to-class relations.
- [x] 3. The view. Three arrangements of the same bricks: living form, layers, deployment; dive organism > system > module >
      class > function; open source at a line; WIP marks, comparison, security and simulation on the new scene. The old
      `markview-organism-*` view, its CSS, its tests and trace import are deleted. Version 8.0.0.
- [x] 4. Names and meaning. The assistant names systems and modules, writes the one-line description and the deployment
      picture, each claim with a `path:line`; without it the view says "unnamed" and shows evidence only.
- [x] 5. Links the index misses (JavaScript globals, the Swift-to-page bridge, callbacks), measured as the share of functions
      with no link: 25% on MarkView today.
- [ ] 6. Book view (Boris, 2026-12-25: "very bad, little text, no pictures, diagrams, visualizations"). Study how
      it is generated, show a preview of one chapter, then rebuild it. Not part of the Living view change.

# Links read rightly, layers with reasons, a useful Logical view, assumptions in results (7.79.0, 2026-12-24)

Boris: the layers of the Audit must reflect reality and say why; then "fix all the bugs, urgently". One pull request, one release.

- [x] BUG-163: one reader of the links between files (`SourceLinks`, Core) for the X-Ray, the Audit and the Code Organism; the four
      older readers and the app's `ImportResolver` are deleted. New: tsconfig aliases, workspace packages, nested Go modules, Go/Rust/Ruby
      in the Audit, nested types, Swift modules, regex literals.
- [x] The Audit says on how many source files the layers were checked; no green 100 % while a part is unread.
- [x] The reason of each layer is saved in `audit-rules.json` and shown in the layer editor (DEC-009 proposed, replaces DEC-003).
- [x] BUG-160: "Read layers again"; a file edited outside the editor is noticed when the screen is shown, the app comes back or the watch runs.
- [x] BUG-161: sibling connectors are one type; a package is named by its own folder, not by `src`.
- [x] BUG-162: the Logical view shows the parts of the system; the layers of one part (`Models/QA`, `Views/QA`) are never divided.
- [x] REQ-002 of assistant questions: assumptions are shown over the result of every work that asked (criteria 4 and 12).
- [ ] Release v7.79.0, installed on Boris's word.

Review (numbers from the Audit's own code on the real projects):

- MarkView: 31 violations before, 22 now. The 9 that went were false (`Decoder`, `Write`, `Handle`); no link from the package to the app is left.
- vivaa-platform: 0 before, 18 now: 17 from app logic to app UI and one from app UI to the app shell, all through `@/` imports.
- broker-fabric: 0 before and now, but on 2,892 of 2,936 source files; its Go files were not checked before.
- Reading the links takes 0.8 to 1.3 s per project (6.7 to 8.5 s before the files were read in parallel, on a loaded Mac).

# Audit layers from the code, and assistant questions answered from MarkView (2026-12-24)

Boris: bring both features to production level. Two pull requests, one release.

- [x] Audit: "Define layers from the code" reads the project folder and opens a proposal in the layer editor; nothing is saved
      before the person saves; refine or start anew when layers exist (PR #575, 7.77.0, merged).
- [x] Every one-shot call can ask the person (`markview_ask`) and tell its progress (`markview_note`) through an MCP server of its
      own; the inbox rules are a value in Core (`AssistantInbox`), the time limits stand still while a question waits.
- [x] Terminal agents and Cockpit steps without a supervisor ask in the same place; the first answer counts, wherever it is given.
- [x] Notifications, the bell's list, status lines, the step's card, the wait in Settings.
- [x] Release v7.78.0 (both features), signed and notarized; installed on Boris's word, because the install ends the running agent sessions.

Review:

- Checked with real assistants through the app's own command lines: Claude Code, Codex, Antigravity and Copilot (see the pull request
  for each result). Cline is not signed in on this Mac: its path is covered by the ACP tests only.
- Checked in the hidden real app: question, answer, dismissal, the wait that ran out, the completed and failed cards, a Cockpit step's
  card (`cockpit-e2e` S9, rewritten: a run without a supervisor used to refuse the question).
- An assumption taken without an answer is shown on the notification of every work; in the result itself it is shown by the audit, by
  a feature's own list of assumptions and by every text answer. Other structured answers have no place for it.
- Differs from the preview: a completed card has no "Open result"; cards can be kept under the bell; at most three cards at once.

# Project Audit: Clean Architecture and Clean Code check for any project (2026-12-22, all five stages merged, 7.71.0, awaiting Boris)

Boris, 2026-12-22, after the manual audit of 7.66.2 (docs/architecture/clean-code-audit-2026-12.md): fix nothing and open no
bugs now; make the audit a function of MarkView so that he runs it on every project, MarkView first. Earlier answers: on
demand, local tools only, conventional thresholds, pragmatic Clean Architecture, per finding the choice report / record / fix.
Boris, same day, on the plan: the audit is needed not only for the whole code but also by module and by pull request
(REQ-010 added, DEC-002 now five stages, preview extended with the three scope states).
My six design questions got no separate answer; I took my own recommendations (built-in measurement, a tab of its own,
semantic pass by button, stages). They are recorded as proposed decisions DEC-001..003, not accepted ones.

Feature: project-audit-clean-architecture-and-clean-code-check (REQ-001..009 draft, DEC-001..003 proposed, HTML preview with
16 states in the feature folder).

Found while reading the code:

- The AI menu already has "Codebase Audit" (WorkspaceManager+AIToolRuns.runAudit): the assistant writes documents into
  docs/generated-architecture. It measures nothing. DEC-003 leaves it alone; renaming or folding it in is Boris's call.
- MarkViewCore already strips comments and strings (StaticDependencyTracer.stripCommentsAndStrings) and gives function line
  ranges (StaticSymbolIndex / StaticSymbolExtractor) for Swift, JS, TS, Python, Go, Rust and the C family. Nothing computes
  per-function complexity or parameter count from them. ArchitectureScanner.functionComplexity counts words in unstripped
  text and returns totals only.
- No `git log --numstat` anywhere; ArchitectureScanner.gitHistory (private) is the closest reader of commits per path.
- Adding a tool changes pinned hosted tests (WorkspaceAppearanceHostTests tool lists, WelcomeScreenHostTests tile order).
- A Models/Audit folder may name Shared, AI and other feature domains, never Workspace; the host follows DiscussionsHost.

Process:

- [x] P1 Feature, requirements, decisions and preview recorded through the MarkView tools.
- [x] P2 Boris approved the preview and the stage order ("Согласен - выполняй", 2026-12-22); REQ-001..010 approved,
      DEC-001..003 accepted (the tab is Audit, the old Codebase Audit command is untouched).

Stage 1, measurement and the tab (REQ-001, 002, 003, 009, saving of 007; minor bump, one pull request):

- [x] 1.1 MarkViewCore `CodeMetrics`: per function length, cyclomatic complexity, parameter count from stripped lines and
      symbol ranges; per file and per type size; thresholds as one table. Tests: one fixture per language with expected
      numbers, decision words in comments and strings, nested functions.
- [x] 1.2 MarkViewCore `AuditHistory`: parse one `git log --name-only` output into commits and bug-fix commits per path for
      a period; hotspot score = commits x summed complexity. Tests on recorded log text; no git, deleted tracked file.
- [x] 1.3 MarkViewCore `AuditRun` (the saved result: commit, dirty flag, totals per language, functions over a threshold,
      hotspots, skipped files with reasons) and `ProjectPaths.auditFolder`; the path-table test gets its row.
- [x] 1.4 App `Models/Audit/AuditHost` (after DiscussionsHost): lists files as git does, measures off the main thread with
      stages and cancel through TaskBag, saves with SchemaVersionedStore, re-ranks hotspots on a period change without
      measuring again.
- [x] 1.5 App `Views/Audit/AuditView`: empty, running, Summary, Hotspots, Functions; rows open the file at the line.
- [x] 1.5a Scope (REQ-010, project and module): scope switch, module picker (folders; X-Ray modules first), per-module
      table in the whole-project Summary, runs saved per scope.
- [x] 1.6 Tool registration: ToolID `audit`, descriptor, builder, router opener and lifecycle hooks; the pinned hosted tests
      updated; four pbxproj entries per file, `plutil -lint`.
- [x] 1.7 Verify: build, `swift test`, pure tier, `--changed`, architecture lint, SwiftLint ratchet; the real app through
      app-probe on a fixture project and on MarkView itself, numbers compared with the lizard counts of the manual audit
      and the differences explained. Then release.

Review of stage 1 (PR #557, merged, 7.67.0):

- Done as planned, with these differences. The history is counted per period at run time (four numbers per file), not kept
  as raw commits, so the period switch re-ranks the saved run. A module is a view over one whole-project run, not a run of
  its own; modules come from the folder structure (a folder holding more than a quarter of the code is split, to four
  levels). Not done: offering X-Ray's modules first (REQ-010 criterion 2, second half) and the "All functions" switch of
  the preview (only functions over a threshold are listed; all are saved).
- Checked: 12 package tests with numbers counted by hand per language; the host over a real folder (on demand, saved, read
  again, cancel keeps the previous run, damaged file reported, writes only under .dde/audit); the pinned tool lists; the
  real Debug app through app-probe on a fixture repository (empty state, run, Summary, Hotspots, Functions, a row opens
  the file at its line, a module row narrows the scope). Not looked at: the Hotspots screenshot and the module pop-over.
- MarkView measured by itself: 825 source files in 2 s. Swift 12,343 functions (lizard 11,765), complexity over 10: 1,161
  (1,111), over 25: 288 (209), length over 50: 892 (510). JavaScript 1,855 functions against lizard's 5,057, because a
  nested function counts toward the one that contains it (createScene: complexity 1,699). Hotspot order equals the manual
  audit's. Known gaps of the reader: Swift deinit and subscript, a one-line class body in JavaScript.

Also on 2026-12-22, BUG-158 (browser: camera and microphone blocked for every site; Boris named userinterviews.com): PR #556,
7.66.3. The site itself opens in 7.66.2 (checked in a background tab: page loads, devices listed, permission "prompt"); what
was refused is the device request. Not checked in the installed app: the question and the camera after Allow.

Stage 2, semantic pass and the three choices (REQ-005, 006), PR #558, 7.68.0:

- [x] 2.1 Core `AuditFindings`: finding, rubric of eleven principles, slices by module (five files), accepted and dropped
      answers, verdicts, identity (principle + file + enclosing function), merge across passes, measured items as findings.
- [x] 2.2 `AuditSemanticPass`: prompts and schemas, two `AIOperation` calls per slice, read-only on the project folder.
- [x] 2.3 `AuditHost`: plan before start, pass side by side (three slices), cancel, failed slice, findings saved in
      `.dde/audit/findings.json`; keep, record (bug or feature, `audit_key`), fix through `sendToAssistant`.
- [x] 2.4 `AuditFindingsView` and "Make a finding" in the Hotspots and Functions tables.
- [x] 2.5 Tests: 7 package tests, the hosted test with a scripted assistant, one real pass, the probe.

Review of stage 2:

- Real pass by Claude Code on the fixture repository (5 files, 5 slices, 83 s with three side by side): 25 findings, all
  answered by the second call, all confirmed, none dropped, no project file changed. The verifier corrected one detail in
  its reason, which shows it read the code and did not repeat the claim. Not run: a pass on MarkView itself (30 hotspots,
  about 12 calls on large files): that is Boris's first run.
- Known gaps. Two slices can report the same cross-file duplication as two findings (F-015 and F-024 in the real pass).
  A finding whose first evidence lies outside the files a pass read never becomes "gone". A finding from a dependency
  violation waits for stage 4. The fix request goes to the window's shown assistant terminal; the "assistant it went to"
  is that terminal's name. Recording a feature makes it the window's active feature (what `createFeature` does everywhere).
- Not hand-checked in the installed app: the running pass with its slice list and Cancel, the last-pass line with failed
  slices, Record as feature, Fix with assistant into a real terminal, Open BUG. The probe covered the plan box, Make a
  finding from both tables, Keep and Record as bug.

- [x] Stage 3, pull-request scope (REQ-010), PR #559, 7.69.0: a pull request, a branch or this checkout's change against
      the default branch; the other revision read through git (no checkout); changed files and functions before and after;
      introduced versus was there; semantic pass on the change with pre-existing findings marked; each change keeps its own
      audit and findings under `.dde/audit/changes/`.
- [x] Stage 4, dependency rule (REQ-004), PR #560, 7.70.0: `audit-rules.json` in the project root (the approved preview
      names it); a proposal from folders and imports until the person accepts or edits it; dependencies that go outward,
      pure layers that use UI, storage, network or process frameworks, cycles, unassigned files, languages not covered; a
      violation becomes a finding; the audit of a change marks a violation introduced or was there.
- [x] PR #561, 7.70.1: stage 3 set the Audit's GitHub repository from `WindowComposition.connect()`, which built the tool
      tabs of every window at start; the Audit host now asks for the repository when it lists pull requests.
- [x] Stage 5 (rest of REQ-007, REQ-008), PR #562, 7.71.0: every Summary card shows its change since the previous run
      (a module against the same folder); "Export report…" writes one Markdown report; Tools section with jscpd, Periphery,
      SwiftLint and ESLint, off by default and per project, run through `Subprocess` with a timeout.

Review of stages 3 to 5:

- Checks on every stage: package tests (303, then 310, 0 failures), hosted `AuditHostTests` (6 tests, the manual live pass
  skipped), Debug build, architecture lint, SwiftLint ratchet at 49, pure tier (11 suites), and the real Debug app driven
  invisibly on a fixture repository. Stage 3: one real pass by Claude Code over a branch (1 slice, 5 findings, all
  confirmed, working tree unchanged). Stage 4: proposal, Accept and check, two violations and a cycle, Make a finding; the
  proposal also read on a copy of MarkView's sources (929 files). Stage 5: SwiftLint ran for real (8 errors, 20 warnings),
  ESLint and Periphery failed with their own messages, jscpd not installed, the cards showed +1, -1 and no change.
- The CI lane hosted-tests (4) of PR #559 failed after the merge on `testRealWindowCompositionConstructsPartsOnDemand`
  (fixed in PR #561). `testAClosedWorkspaceWindowLetsGoOfItsView` fails on this Mac on unmodified main as well; it passes
  on CI.
- Releases: v7.69.0, v7.70.0 and v7.71.0 are published (signed, notarized, stapled). 7.70.1 had no release of its own. None
  is installed: the installed app is 7.66.2.
- The feature's acceptance criteria are not ticked and its status is not changed: both are the owner's.

Not done, or not checked:

- REQ-010: the modules X-Ray shows are not offered first in the module picker; the per-module table has no "open findings"
  column; the control numbers of a change are not compared between runs.
- A GitHub pull request was not audited in the real app (branches and this checkout's change were).
- The save panel of "Export report…" was not driven; writing the report is covered by a hosted test.
- Periphery's JSON is read from its documented format: Periphery 3.8 cannot scan with the toolchain on this Mac. jscpd's
  report was read from one `npx` run.
- The layer proposal is a starting point; for a large project (MarkView: 55 folder patterns) it needs editing by hand.
- Two slices can still report one cross-file duplication as two findings.
- No semantic pass on MarkView itself: that is Boris's first run.

Follow-up asked by Boris the same day ("which components or files are easy or hard for AI, how to speed the work up"):
feature `audit-ai-readiness-of-files-and-modules` recorded with REQ-001..004 (draft), Q-001 and Q-002 (open) and an HTML
preview with seven states. Nothing is built: it waits for his review of the requirements and the preview.

# Talk to the supervisor of a paused Cockpit run (2026-12-20, merged in 7.65.0, awaiting Boris)

Boris, 2026-12-20, about the nodna run "Реализация NoDNA и запуск на Vercel" (unmanaged, paused at step 12 of 14, a
prerequisite, cause needsApproval): the step lists decisions only he can make (billing account, region, paid plan, one
database or two, how the auth secret reaches the operator), but the card offers only Retry prerequisite and Open remaining
plan. Cause in code: the one-shot "Send & retry" field is offered only when the pause's actions include supplyInputAndRetry,
and a needsApproval pause of an unmanaged run gets [retryStep, openPlanForReview]. Then: "I need to talk to the AI, so that it
proposes changes to the remaining plan and I agree", "a conversation with the supervisor; the supervisor must be able to
change the plan". Today the supervisor (CockpitSupervisor) only answers agents' questions, read-only, and cannot change the
plan; the plan screen has a one-shot "Ask the Copilot to revise this plan".

Feature, talk to the supervisor of a paused run (changes the UI):

- [x] S1 Every pause that waits for the person (needs approval, needs input, failed prerequisite, external authorization;
      managed and unmanaged runs) shows a conversation with the run's supervisor on its card. It replaces the one-shot
      "Send & retry" field, which is removed.
- [x] S2 The supervisor answers from the run: goal, controls, the plan with each step's status and evidence, the stopped
      step's report and what it needs, its earlier exchanges and the person's notes. It may read the project; it runs and
      changes nothing.
- [x] S3 The supervisor may propose a change to the steps not yet passed (change, add, remove, reorder; passed steps stay).
      The proposal shows in the conversation as before/after of the remaining steps with Accept and Reject. Accept goes
      through the existing revision of the active run (the same checks as "Review and approve changes") and the run
      continues from the first step not passed.
- [x] S4 What the person decides in the conversation is kept as the run's decisions, shown on the card, and given to the next
      attempt as the person's direct response (the existing stepResponse note), so the agent and the supervisor follow it.
      Continue without a plan change retries the step with them.
- [x] S5 No secret values in the conversation: the supervisor asks how a secret is provided, never the value; a message that
      looks like a key or token is not sent and the card says why.
- [x] S6 The conversation and the decisions are saved in the run record and survive an app restart.

Process:

- [x] P1 Feature recorded in MarkView (talk-to-the-supervisor-of-a-paused-cockpit, REQ-001..006 approved by Boris's "Да,
      делай") with an HTML preview: the real run screen rendered by the probe from a neutral paused run (built from the
      structure of a real record, every private string replaced and checked), cut around the new part, colours sampled from
      the render (its colour profile stripped so the browser shows them as sampled). Six states. Retry keeps its place and
      carries the decisions ("Retry prerequisite with 3 decisions") instead of a second retry button.
- [x] P2 Boris approves the preview before the code ("Согласен", 2026-12-20).
- [x] P3 One branch and pull request (minor bump). Tests: the supervisor's reply with and without a proposal, a proposal
      that touches a passed step is refused, the secret filter, the decisions reaching the retried step; the real app through
      tools/tests/app-probe on a fixture paused run.
- [ ] P4 Merged, released, installed when Boris says so. PR #548 merged 2026-12-21 (2bbb03ae); release v7.65.0; not installed.

Review (2026-12-21):

- Built: `CockpitConversation` (model, prompt, schema, proposals, secret filter), `CockpitSession+Conversation`
  (the call through `AIOperation` "cockpit-supervisor-conversation", Accept/Reject, decisions delivered once),
  `CockpitSupervisorConversationView`; "Send & retry", `respondAndRetry`, `sendStepResponse` and the
  `supplyInputAndRetry` action removed (old records read it as `retryStep`).
- Deviation from S3, to confirm with Boris: Accept and Retry also work on a run that no window runs any more (after
  MarkView restarted), by starting a new workflow that keeps the passed steps and their evidence; before, such a run
  paused on a failed step could only be ended. Such runs now show Retry.
- Checks: Debug build; CockpitConversationHostTests 10/10; Cockpit hosted regression 70/0; packaged-runtime test and a new
  runtime test (a closed paused run goes on with the accepted plan); architecture lint; SwiftLint 49 = baseline; pure tier
  11/11; the real app through the probe on a fixture with the real supervisor: two exchanges, 8 decisions, a proposal
  adding a budget-alert step, Accept: running from step 12 of 15, 11 passed steps kept, decisions delivered.
- Found on the way: the probe reopened the previous run's windows (AppKit's restored state in the temporary folder);
  run.sh now removes it. The probe gained `type` and `scroll`.
- Not checked: Boris's own paused noDNA run (now at step 8 of 10, live in his 7.64.0 window); a managed run's
  "Continue from evidence" with decisions in the real app.

# Step through features and readiness in the Issues list (2026-12-20)

Boris, 2026-12-20, about nodna: "tasks are not sorted by priority". Cause: the 2026-12-19 prioritization review ran before
BUG-152 added the `priority` field, so it recorded each feature's phase and rank only in a decision ("Delivery priority and
requirement order"); the 18 overviews had no `priority`. Fixed in the data: an agent in the nodna window set all 18 with
`markview_update_feature` (Phase 0 critical 6, Phase 1 high 6, Phase 2 medium 2, Phase 3-5 low 4; four levels are enough,
Boris). Left uncommitted in nodna beside his own changes.

Then: "open one feature and go to the next, the next, the next without going back to the list", and "show in the list how
ready the features are". Answer: the readiness of each feature in its row (the same percentage as the open feature's header).

Feature A, step through features from the open feature (changes the UI):

- [x] A1 The open feature's sidebar header (the "Issues" back row) gets Previous and Next buttons and its place, "7 / 18".
      They open the neighbouring feature in the order the Issues list shows: the window's filter and sort, features only
      (the text field is not kept when the list closes, so it does not count). Opening does what a click in the list does:
      the feature becomes active, its overview opens, the right panel shows it.
- [x] A2 No wrap: Previous is off on the first feature, Next on the last. A feature the filter hides (opened with New
      Feature) has no place: the buttons are off and the place is not shown.
- [x] A3 One order for the list and the buttons: the list's filtering and sorting move into one FeatureStore function that
      both read; no second copy of the order.
- [x] A4 No keyboard shortcut: Cmd-Alt-Up/Down already add a cursor in the editor (CodeMirror). Asked separately if wanted.
- [x] A5 (REQ-004, Boris agreed 2026-12-20) A step shows the reached overview in the tab of the one it leaves when that tab
      has no unsaved changes, so 18 steps leave one tab; a click in the list opens a tab as before.

Feature B, readiness in the Issues list (changes the UI):

- [x] B1 Each feature row shows `Feature.readiness` as a percentage before its status badge, coloured as the header's
      ReadinessBar (orange below 50, yellow below 80, green from 80); the tooltip lists the readiness conditions.
- [x] B2 A finished feature (role completed or cancelled) shows no percentage: its badge already says so.

Process:

- [x] P1 Both features recorded in MarkView with markview_create_feature (changes_ui, priority), requirements with
      acceptance criteria, and an HTML preview each that matches the real sidebar (compared with a render of the app).
- [x] P2 Boris approves the previews before the code (2026-12-20: "мне нравится").
- [x] P3 One branch and pull request per feature (minor bump each): #546 (7.63.0), #547 (7.64.0, stacked on #546). Hosted
      tests for the order, the neighbours and the readiness summary; both checked in the real Debug app through
      tools/tests/app-probe (a 160 pt sidebar wrapped "Issues" beside "18 / 18": fixed). Previews were first rendered on a
      copy of nodna; the repository is public, so they were redone on a neutral fixture before anything was committed.
- [x] P4 Both merged (#546 with A5 added, #547 after main merged into it), one release v7.64.0. Install when Boris says so.

Review (2026-12-20):

- Delivered: PR #546 (merge 97b23d2b) and PR #547 (merge 286eb265), release https://github.com/t-boris/MarkView/releases/tag/v7.64.0
  (signed, notarized, spctl accepted, Latest). Both features in-review; NOT installed, not seen by Boris in his app.
- Checked: hosted tests on the merged code (priority sort, Previous/Next order, readiness row, tabs incl. the in-place step:
  4 passed); the real Debug app through app-probe (steps 1/18 -> 4/18 -> 3/18 keep one overview tab showing each feature;
  readiness percentages and colours wide and narrow, none on Done); pure tier 11/11; architecture lint; SwiftLint 49 = baseline.
- Not checked in a real window: the priority sort order (probe cannot pick a non-toolbar menu) and a feature hidden by the
  filter; both covered by hosted tests only. CI of 286eb265 was still running at release time (not blocked on, per rule).
- Known edge: two steps within a few milliseconds (before the first overview is read) leave two tabs.

# BUG-151, BUG-152, BUG-153 · feature previews, the discussion and feature priority (2026-12-19)

Boris, 2026-12-19: "Can't fix прототипирование" (a nodna feature preview was blank and its discussion could not repair it),
then "MarkView has no way to record a feature's priority", then "the preview must reflect everything said in the discussion:
I look at the preview, say in the discussion what to change, and it changes the preview and the requirements or decisions".
Answers: check + repair + discussion; nodna previews repaired after the release with Update preview; priority values
critical/high/medium/low in update_feature, create_feature and the panel; the discussion carries out the person's
instruction without an extra click (scene confirmed). One pull request per bug, one release at the end.

BUG-151, a generated preview whose script does not parse is saved and the page stays blank:

- [x] P1 Before a generated preview replaces the old one, every script it carries (`*.js` files and inline classic
      `<script>` blocks of its HTML pages) is parsed with the system JavaScriptCore; no third-party library.
- [x] P2 A script that does not parse gets one repair round: the assistant receives the files, the file, line and
      parser message; still broken, the earlier preview stays and the panel says which file and line.
- [x] P3 `FeaturePreview.check` (panel row, Ready condition, hand-off) also reports a saved preview whose script does not
      parse, so Update preview repairs it. Recorded as a decision of required-html-previews-for-ui-features next to DEC-004.
- [x] P4 Tests: the three real nodna failures (missing `)`, unescaped apostrophe) are caught with file and line; a valid
      preview passes; the earlier preview survives a failed repair.

BUG-152, nothing writes a feature's priority although the list sorts by it:

- [x] Q1 `priority` (critical, high, medium, low; empty clears) in `markview_update_feature` and `markview_create_feature`.
- [x] Q2 A Priority menu in the feature panel header beside the status (none, critical, high, medium, low).
- [x] Q3 Tests: the tools write and clear the front matter key the sort reads; a value outside the four is refused.

BUG-153, the feature discussion only talks:

- [x] D1 The discussion turn returns, beside its reply, the specification changes the person's message asks for and a
      preview-only instruction; MarkView records each change as an accepted decision stated by the person (their words
      quoted), applies it (requirements, overview) and redraws the preview; a preview-only instruction redraws the preview.
- [x] D2 The preview prompt carries the discussion, so the preview reflects everything said there.
- [x] D3 "Create Decision" on a discussion card applies the decision too.
- [x] D4 The discussion log says what MarkView did (ids, preview updated or why not); the facilitator is told it cannot
      write files and never claims a write or a permission.
- [x] D5 Tests with a scripted assistant; one end-to-end run with the real assistant on a fixture feature.

- [ ] R1 Three pull requests merged (#542 7.60.1, #543 7.61.0, #544 7.62.0); one release v7.62.0; nodna previews repaired
      with Update preview after the install.

## Living: search and Ask AI rank components by relevance (8.7.0, 2026-12-27)

- [x] Words match where a word of a name, path or line begins (`risk` no longer finds `asterisk`)
- [x] Each function has a weight: name or class 1, file 0.6, line of code 0.4
- [x] Each body on the picture shows a percentage; its solidity and size follow it
- [x] Panel: components by relevance with bars, strongest functions, click to go inside
- [x] Ask AI rates the components (second assistant call); unrated ones are listed apart
- [x] A query of one or two words is always searched as written

Review: checked on a copy of broker-fabric with the real assistant, snapshots of the page. Ratings move by up
to about 20 points between runs. Parts beyond the 30 heaviest and 20 densest are not rated. Not checked: the
installed app, the Layers mode by eye.

## BUG-175: X-Ray modules are wrong (approved by Boris 2026-12-26)

- [x] 1. SQL reader: declarations (table, view, type, function) and table uses in SQL and in code strings and query builders
- [ ] 2. Unresolved code is shown as unresolved by kind, never as a named module
- [ ] 3. Commands: only files that really run (shell, shebang, `main`, a manifest script); never SQL, never a folder rule
- [ ] 4. Names: a code word only when most of the part carries it; otherwise the assistant, for every part, in every view
- [ ] 5. Shared code by fact, no count threshold: used by two different parts and depending on neither; declared libraries
- [x] Before and after numbers on vivaa-platform and MarkView

Review (8.5.0), vivaa-platform, before -> after: blocks with no resolved link 3702 -> 3004; in the unresolved bucket 1285
(one "chat" module) -> 106 (by kind); commands 1044 -> 126; 370 of 380 SQL files stand with the code that uses their
tables. The quote components stand without any UI kit file; `@vivaa/ui` is a part of its own. Many parts read
"Around <type>" until the assistant names them; a live run on vivaa-platform named all 401 parts in 27 s.

## Audit cleanup: every open problem in one pull request (2026-12-23)

Boris saved the Audit plan as 994 feature records and asked to fix all of them in one PR ("literally all": app, tests,
prototypes, tools). Branch `fix/audit-cleanup`. Baseline: 5,442 problems of the measured rules (plus "complex file that
changes often", which depends on git history). Done = the command-line audit reports 0, or each remaining one is listed
with its reason. Behavior must not change; no gaming of a rule (no `part2` helpers, no comment that repeats a name).

- [x] Wave 1: Packages/MarkViewCore (966) — swift test green
- [x] Wave 2: Models, Bridge, App (1,907) — Debug build
- [x] Wave 3: Views (749) — Debug build
- [x] Wave 4: hosted tests (805) — hosted suite green
- [x] Wave 5: editor JavaScript (642) — check:editor, bundle rebuilt
- [x] Wave 6: tools and prototypes (373) — their suites
- [x] Final: lints and ratchets, pure tier, CI green, minor version, one PR, release, app-probe smoke run

### Review (2026-12-23)

- Delivered: PRs #565, #566, #567; releases 7.73.1 and 7.73.2 (7.73.0 never published: the Release build crashed the
  optimizer). Audit count: 0 except 32 repeated blocks between self-contained prototype snapshots.
- Behavior changes made by the refactoring and fixed by review: X-Ray search did nothing, Cockpit findings gate read
  the wrong worktree and named the wrong step, New Feature lost a note, prototype cancel went silent, QA kept reviewing
  after close, a data log level, English prototype strings turned Russian.
- All 994 feature records are done. For that the owner switched off "checks required" for the run and switched it back
  on: PR #565's build job had hit its time limit. 24 of those features name "complex file that changes often" and 19 a
  prototype duplicate; those two kinds were not measured as fixed.
- CI: about 14 minutes; the unused-import step analyzes at most 20 changed files.
- Not hand-checked by a person: the whole app after the refactoring.


## Review

- BUG-151 (PR #542): `FeaturePreviewScripts` parses the classic scripts of a preview with JavaScriptCore; generation gets one
  repair round and never saves a broken preview; the check reports `.scriptFails` with file and line (DEC-008 of
  required-html-previews-for-ui-features). Hosted `FeaturePreviewHostTests` 8 passed. Over the 18 real previews of nodna,
  product-promotion-desk and vivaa-platform it reports exactly the two still broken ones (`privacy-controls-for-living-people`
  line 120, `roles-and-permissions` line 88); `family-contributions-memories-and-corrections` had meanwhile been repaired by an
  agent in the nodna window (15:43).
- BUG-152 (PR #543): priority in `markview_create_feature`, `markview_update_feature` (empty clears), get/list, and the panel's
  Priority menu; `FeatureStore.setPriority` is the one writer. Hosted test of tools, panel writer, reload and sort passed.
- BUG-153 (PR #544): the discussion turn returns `changes` and `preview_request`; changes become the person's accepted
  decisions, applied at once and drawn into the preview; the preview prompt carries the discussion; Create Decision is carried
  out too. Scripted hosted test passed; live with the real assistants in Russian: Claude passed (92 s), Codex passed (191 s).
- Pure tier 11 passed on each branch, architecture lint clean, SwiftLint 49 = baseline. CI was not waited for (Boris's rule).

Not done: the two broken nodna previews are not repaired (Boris: after the release, with Update preview). The first message
of a discussion in a fresh store was signed "User": the owner name was not loaded yet (seen in the live test only).

# DEC-041 and DEC-040 · a Cockpit run goes on without a person in two more cases (2026-12-18)

Boris, 2026-12-18: "build 2 and 3 + reinstall" (DEC-040, DEC-041, then install). One pull request per decision, one release.

DEC-041, an agent that took its step and then stops reporting (PR #540, merged, 7.59.0):

- [x] R1 `CockpitStepPulse`: 20 minutes after the agent's last call Cockpit types one line into its terminal (no keyboard
      focus taken) and notes it on the timeline; no call in the 20 minutes after it ends the attempt; a call settles it.
      The old rule that ended a silent step after 20 minutes without asking is gone: after its first call an agent is
      always asked first.
- [x] R2 Tests: pulse tests, scenarios S23 (the agent answers and completes), S24 and S19 (no answer, repainting and silent
      terminal: interrupted 20 minutes after the question, retried).
- [x] R3 The real Claude Code 2.1.353 and Codex 0.179.0.

DEC-040, a delivery step held back only by checks made before a source change (PR #541, merged, 7.60.0):

- [x] V1 The gate marks the step in the run's managed state and the session continues the run as the person's Continue
      would, once per delivery step; the second block of the same step waits for the person.
- [x] V2 Tests of the rule, the wording and the saved state.

- [x] D1 Both pull requests merged; release v7.60.0 published 2026-12-19 (notarized, stapled, `spctl` accepts it);
      install started on the owner's "reinstall" (log: the session scratchpad's `install-7.60.0.log`).

## Review

- Hosted tests: Cockpit classes 67 passed on both branches; `EditorHostTests` 275 with `testAClosedWorkspaceWindowLetsGoOfItsView`
  failing while three app copies ran beside it and passing alone. Architecture lint clean, SwiftLint 49 = baseline. PR #540: 16 checks green.
- Invisible app copy: S23, S24 and S19 pass (question 1,207 s after the last call, interruption 1,208 s after the question).
- Real agents, two-step plan: an idle Codex was asked after 20 minutes, went on and the run finished; a Codex busy with
  five `sleep 500` answered the question with a report in 3 seconds and was not interrupted; an idle Claude Code was asked
  (not interrupted, as the old rule did 20 minutes in), woke up, asked the supervisor and reported.
- Differences from the text of DEC-041 as proposed, both mine: the answer window is 20 minutes, not 10 (in the recorded
  runs agents at work stayed without a call for up to 30 minutes), and the question is asked once per silence, not once
  per attempt (a second stall after an answered question would otherwise never end).

Not done: DEC-040's automatic continue was not run end to end (the harness has no managed run with a pull request); it is
the same call as the Continue button, started when the gate's result has paused the run. An agent that answers every
question with a report and never completes is ended only by the run's time limit.

# BUG-150 · Cockpit restarts an agent that never took its assignment (2026-12-18, 7.58.5)

Found by a run with the real Codex 0.179.0: "Trust this folder?" in a new folder ("Trust and continue" preselected)
takes the pasted assignment; Codex then waits at an empty prompt and repaints its screen all the time (545 chunks in 60
idle seconds), so the silence rule of 7.58.3 never fired for it.

- [x] N1 `CockpitStepPulse.interruption`: before the first call to MarkView, no call + silent terminal for 3 minutes
      (`CockpitRun.startSilenceThreshold`) or no call for 20 minutes whatever is printed ends the attempt.
- [x] N2 Threshold from data: 247 steps of 22 recorded runs, first call after 23 s (median), 96 s (95 %), 17 min at most.
- [x] N3 Tests: `testAnAgentThatNeverTookItsAssignmentIsRestarted`; scenarios S21, S22, `chatter`; S19 reports once first.
- [x] N4 Delivery: PR #539 merged (35d8dcde); release v7.58.5 (notarized, stapled, `spctl` accepts it).

## Review

- Cockpit hosted tests 72 passed; architecture lint; SwiftLint 49.
- Invisible app copy: S21 interrupted after 3 min 12 s and retried; S22 after 20 min 14 s and retried; S19, S20, S5 pass.
- The real Codex on main 7.58.4: first run in a new folder silent for 7 minutes; second run in the same folder (trust
  saved by the first) finished, both steps passed.

Run afterwards, main at 7.58.5, the real Codex 0.179.0 in a folder it had not seen, invisible app copy: step 1 started
22:03:55, ended 22:24:03 with "The agent did not start on its assignment: it made no call to MarkView in the 20 minutes
since it was given the step", retried at 22:24:06 (trust saved by the first attempt), both steps passed, run finished
22:25:33 with nobody touching it.

Not done: an agent that called MarkView once and then stops at a repainting prompt without completing is still not ended.
A rule on calls alone would hit agents at work: in 1,551 gaps between an agent's consecutive recorded calls inside a step,
10 are over 20 minutes, 2 over 30, 1 over 45 (max 174 minutes). That limit is the owner's decision. A CLI silent for more
than 3 minutes before its first call would be restarted once.

# BUG-149 · Cockpit notices an agent command that ended without a report (2026-12-18, 7.58.4)

Found by the first run with the real Claude Code (see the follow-up under BUG-148): "Trust this folder?" in a folder the
CLI has not seen, "No, exit" preselected; the pasted assignment and its Enter answer it, the CLI ends, the step stands at
a shell prompt.

- [x] E1 `TerminalSession.shellInForeground` (foreground process group is the shell) and `CockpitStepPulse.noteShell`:
      two checks in a row, 20 s apart, end the attempt; the existing interrupted-step path retries once, then pauses.
- [x] E2 Both interruptions quote the terminal's last eight lines (`CockpitStepPulse.reason(_:screen:)`).
- [x] E3 Tests: `testAnAgentCommandThatEndedIsInterruptedWithWhatItsTerminalShowed`; scenario S20 and the `quit` action.
- [x] E4 Delivery: PR #538 merged (489ba5e8), 16 checks green; release v7.58.4 (notarized, stapled, `spctl` accepts it).

## Review

- Hosted tests (Cockpit classes and all of `EditorHostTests`): 346 passed, 1 skipped. Architecture lint; SwiftLint 49.
- S20, S5, S16 pass; S19 rerun on this build passes (the silence reason now carries the screen).
- The real Claude Code 2.1.353 in a folder it had not seen: two attempts, run paused, the pause ends with "Claude Code
  didn't start because this folder isn't trusted. Run claude again and choose Yes, or run it in another folder."

Limits: a start-up question that keeps the CLI open is caught only by the 20-minute silence rule; the quote can hold the
echo of the start command; Cockpit neither answers the question nor writes the CLI's trust record, the person trusts the
folder once. Codex and the other CLIs were not run.

# BUG-148 · Cockpit interrupts a step that shows no sign of life (2026-12-18, 7.58.3)

The 07:50 interruption of the Product Promotion Desk run, looked at again after the stop hook named it unexplained.
Step 11 was given to Claude Code at 05:26:02; no Claude session of that project has an entry between 05:26 and 07:50
(the other projects' sessions of that morning do), so the agent never took the assignment. Cockpit only sends the "gone
quiet" notice after 20 minutes. The person closed the terminal at 07:50:41; the run verified nothing was left behind and
retried the step two seconds later. 2 h 24 min of the 9.5 h were this wait.

- [x] S1 `CockpitStepPulse` (calls to MarkView, terminal output) and `CockpitAgentAttempt.watchPulse`: after
      `CockpitRun.silenceThreshold` without either the attempt cancels itself with a reason; the existing reconciliation of an
      interrupted step does the rest (one clean retry per run, otherwise a pause for the person).
- [x] S2 Tests: `testAStepWithoutASignOfLifeIsInterruptedAndAWorkingOneIsNot`; end-to-end scenario S19 in the real app.
- [x] S3 Harness: S16 follows today's behaviour (run goes on after a failed step).
- [x] S4 Delivery: PR #537 merged (4759adbd); release v7.58.3 (notarized, stapled, `spctl` accepts it).

## Review

- Cockpit hosted tests 72 passed (with the packaged-runtime integration tests); package tests 273; architecture lint;
  SwiftLint 49 = baseline; Debug build.
- S19 in an invisible copy of the Debug app: started 16:21:37, interrupted 16:41:47 with "The agent showed no sign of life
  for 20 minutes...", "Verified no side effects from interruption...; automatically retrying step 1" at 16:41:49, the agent
  given the step again in a new terminal. Run twice (the second time in the committed form): PASS. S16 and S5 pass on the
  same build.

Not done, and limits of the rule:
- What kept the agent from starting on 2026-12-18 is unknown (the terminal's screen is gone): the fix ends the wait, it
  does not remove that cause. Looked for it a second time, nothing found: the system log holds no line of the app for
  05:20-05:32, the shell history has no entry, no Claude session or session folder was created at 05:26 (the last one of
  the project ended at 05:23:12 with the review step's `markview_cockpit_complete_step` call). One hypothesis tested and
  rejected: a prompt pasted while the CLI is still loading (`pasteWhenReady` goes by 2 s of quiet). In a PTY experiment
  an 8 KB bracketed paste sent 3.5 s before the program switched the terminal to raw mode arrived whole, in order, with
  its Enter, when the switch does not flush input (Node's way); only a flushing switch loses the first 1 KB.
- An agent that keeps printing but never calls MarkView (for example a client retrying a connection forever) is not
  caught: both signs must be absent.
- An agent that asks the person something in its terminal is interrupted after 20 minutes without an answer; before, it
  waited indefinitely. One automatic retry per run (`CockpitReconciliation.defaultMaxRetries`), then the run pauses.
- DEC-040 (automatic return to re-verification) stays proposed and unbuilt: it did not occur in that run.

## Follow-up: a run with the real Claude Code (2026-12-18 evening)

The Cockpit harness, in a scratch copy, with its `claude` stand-in replaced by a wrapper: planning and the supervisor stay
scripted, a step is worked by the real `claude` (2.1.353) with the person's own settings. Debug build of main (7.58.3),
invisible app copy, new fixture project.

- Run 1: the step stood silent for 5.5 minutes, no Claude session was created. Cause found by starting the CLI by hand with
  Cockpit's flags: "Trust this folder?" (shown also with `--dangerously-skip-permissions`, "No, exit" preselected). The
  pasted assignment is lost in it. Filed as BUG-149 (backlog); not fixed.
- Runs 2 and 3, folder trusted: the agent took the step in 2 s, asked the supervisor, reported progress and completed.
  Both ended paused, correctly: my plan first made the writing step the read-only final step, then wrote a file with the
  "Fix bugs" control off (control violation found by the before/after audit).
- Run 4, two steps, "Fix bugs" on: `finished`, both steps passed, 37 s, the file is there.

Left behind on the machine: one trust entry in `~/.claude.json` and the sessions of these runs under `~/.claude/projects`
for the scratch fixture path. Not covered: Codex and the other agents, a long run, a delivery to GitHub.

# BUG-147 · a closed terminal closes its PTY after its sources let go (2026-12-18, 7.58.2, PR #535)

Found while looking for the cause of the app restart at 11:59 that interrupted the Product Promotion Desk run (BUG-146):
crash report `MarkView-2026-12-18-115942.ips`, MarkView 7.58.0, `EXC_BAD_ACCESS` in libdispatch
(`_dispatch_source_merge_evt` -> `_dispatch_bug_kevent_vanished`), ten seconds after Cockpit closed the terminal of the
finished "Build and release" step.

- [x] T1 Cause: `TerminalSession.terminate` and `processExited` cancelled the read and write source of the PTY master and
      closed the master in the same call. A standalone program with that sequence gets libdispatch's report "monitored
      resource vanished before the source cancel handler was invoked"; with the close after the cancel handlers, never.
- [x] T2 `PTYWriter.cancel(whenReleased:)`; `TerminalSession.releasePTY()` (one place, both call sites); `RemoteCommandInput`
      closes the input after its writer let go. Raw closes of a descriptor a live source watches: 3 before, 0 after.
- [x] T3 Tests: hosted `testAClosedTerminalClosesItsPTYOnlyAfterItsSourcesLetGo` (fails on the previous code, passes now);
      `PTYWriterTests` cases 3 and 5.
- [x] T4 Delivery: PR #535 merged (3fd6d94b); release v7.58.2.

## Review

- Package tests 273 passed; terminal, Cockpit and feature-flow hosted tests 75 passed; `remote-relay-tests` passed;
  architecture lint passed; SwiftLint 49 = baseline; Debug build succeeded.
- `RemoteRelaySettingsHostTests/testRelayCredentials` and `SavedRemoteConnectionsHostTests/testSavedConnections` fail when
  run outside their isolated suite ("isolation failed"): their own guard, not this change.
- Cockpit end-to-end harness on the 7.58.2 Debug build, invisible copy of the app (whole runs: plan, approval, steps on
  real PTY terminals closed after each step, the tool gate, the supervisor, final verification): S5, S7, S8, S9, S10, S11,
  S12, S13, S15, S18 PASS. The supervisor scenarios first did not finish: they reported no criterion evidence, which final
  verification has required since 2026-12-07 (4207cb96d); fixed in the harness by PR #536 (`plan()` adds the evidence
  report to the last step). S16 FAIL, not changed: it waits for the banner text "A step failed", which the app no longer
  shows since 7.8.0; its lamp check holds. S14 and S17 not run.
- CI of PR #535: 15 of 15 checks passed.
- Release: Apple accepted the 7.58.2 installer, but the local `notarytool submit --wait` did not return; after I ended it
  the script went on (staple, Gatekeeper check). I then ended its upload after six minutes, too early, and finished with
  `gh release upload` and `gh release edit --draft=false --latest`. The published installer has the same SHA-256 as the
  local one (2e3b40cf...), `spctl` accepts it as Notarized Developer ID, the staple validates.

Not done:
- The crash itself was not reproduced (100 runs of the standalone program gave the libdispatch report, never the SIGSEGV):
  the fix removes the client error the crash report names; that it was the terminal's source is inferred from the timing
  and from this being the only such site in the app.
- No real remote command over SSH; no long session in the installed app.

## BUG-146 follow-up: the real runs replayed against the 7.58.1 rules (2026-12-18)

A temporary hosted test (not committed) loaded copies of the three run records of Product Promotion Desk and asked the
shipped code, with that project's git history and GitHub's answer for pull request #48:

- Release gate of run B463CA87 at fc318a5 (where it was blocked at 11:16): 180 findings; the 7.58.0 rule blocks 180, the
  7.58.1 rule blocks 0 (c69af73, where all were verified, differs from fc318a5 only in records). At f5a9fe9 (source differs)
  both rules block 180: the new rule is not looser for source changes.
- Continuation with the delivery as it stood at 12:00 (PR #48 merged as 8f777a5, release v1.7.0): run DE46A565, which 7.58.0
  continued from step 1 of 17, continues at step 16; B463CA87 at step 16; 82CD37DE at step 17.

The interruption at 07:50 was not a crash: a step terminal ends through `terminalWillClose` only when its tab or window is
closed in the app; the step had reported nothing and changed no file for 2 h 24 min before that. Who closed it is not recorded.

# BUG-146 · a managed Cockpit run reaches its release (2026-12-18, 7.58.1, PR #533)

Boris: "Почини все баги и проблемы из-за которых так долго и неуспешно бежал Copilot" (2026-12-18), after the analysis of the
Product Promotion Desk runs B463CA87, DE46A565 and 82CD37DE (568 active minutes, 18 fix cycles, release blocked twice).
Branch `fix/cockpit-managed-run-converges`, one pull request, one release (patch). Decision recorded as proposed:
agent-aware-implementation-runs DEC-039.

- [x] C1 Version before verification: `CockpitManagedRun.compose` adds "Bump the version" before the tests, so no step of the
      plan commits source after "Verify the changes again".
- [x] C2 Records-only commits keep a check valid: `CockpitDeliveryProbe.sameSource` (git diff of the run's evidence revisions
      against HEAD, paths under the features folder and docs/bugs); used by the gate (`blocks(at:sameSource:)`) and by
      `support` for tests, re-verification and final verification.
- [x] C3 A continued run does not review again: `reviewStands` (no implementation step since the review) answered in the step
      gate; the tests are supported by a re-verification at HEAD; tests and re-verification are supported once the work is merged.
- [x] C4 A run never continues before its approved starting step (`CockpitContinuationPlan.make`).
- [x] C5 The blocked gate pauses at once (`pauseForOwner`, which the workflow honors at workflow.go:654) and says whether
      findings are open or only unchecked at the new revision.
- [x] C6 Findings reach the agents: tool `markview_cockpit_findings` (ticket) lists every finding with id, state, reference,
      detail and fix evidence; the fix and re-verification briefs name it.
- [x] C7 One report holds up to 1,000 findings or checks (was 50); a re-verification's check counts for its finding even when
      the step as a whole did not pass.
- [x] C8 A typed failure cause is believed: no lint or CI repair is read from the words of a failure typed otherwise.
- [x] C9 Tests: see Review.
- [x] C10 Delivery: PR #533 merged (e509f03d); release v7.58.1.

## Review

- `CockpitManagedRunHostTests`: 30 tests, 0 failures, 8 new (one per defect; the records rule runs against a real git repository,
  the tool through `ProjectToolRunner`).
- Every Cockpit hosted test (5 classes and 6 editor-host tests, with the packaged-runtime integration tests): 85 tests, 0 failures.
- Debug build succeeded; architecture lint passed (it first refused a closure `var` on `CockpitAgentAttempt`: the findings
  reader is now an initializer parameter); SwiftLint 49 = baseline.
- Against the failed run's own commits: c69af73 (all 180 findings verified) to fc318a5 (blocked) changed 3 files, all under
  `docs/features`. So the second block was a records commit (C2 opens it); the first, at f5a9fe9, followed the version bump (C1).

- CI of PR #533: hosted-tests shard 3 failed after the merge, 5 assertions of `EditorHostTests/testProjectAgentToolsAndSockets`,
  which pins the project tool list at 42; the new tool is the 43rd. Fixed in PR #534 (test only, merged 009b9fb7, no version
  change, no release); that test passes locally. The 7.58.1 release was built from e509f03d and is not affected.

Not done:
- No real managed run was executed end to end with the fix; the end-to-end harness has no managed-run scenario.
- A gate blocked after a real source change (a CI repair) pauses for one "Continue" instead of going back to the
  re-verification by itself.
- The interruptions themselves (closed agent terminal, app restarts at 08:13 and 11:59) are not a Cockpit defect and are unchanged.
- Final verification still pauses when a criterion needs the owner's decision (REQ-019/021 criterion 6 of that project): correct.
- DEC-039 is proposed, for Boris to accept or reject.

# Code Organism · readable Shell view (2026-12-18, 7.58.0, PR #532)

Specification: `docs/features/code-organism-readable-shell-view` (REQ-001..005, HTML preview `preview/index.html`). Boris approved
the preview (symbol shapes, routes end at the outside peer, route labels on pointing or selection, no label on a label or a
panel) and the plan ("Начинай", 2026-12-18). One branch, one pull request, one release (minor).

- [x] S1 Shapes (REQ-001). One `shape` per entry of `SYSTEM_PALETTE` (nine, none shared) in place of `membraneStyle`;
      `createSystemShapeGeometry` replaces `createOrganMorphologyGeometry` and its six tissue styles, for modules and organ shells.
      Count: `membraneStyle`, `cellMembraneStyle`, `createOrganMorphologyGeometry`, `morphologyStyleCode` in the page = 0.
- [x] S2 Organ shell by dominant system. `organComposition(region, anatomy)` in the model (tested); the shell takes the solid
      and colour of the dominant system, selection is a white halo, a ring of arcs per system faces the camera and is never
      picked. A module under an opaque shell leaves the drawn layer (the solid does not enclose it as the sphere did). The
      canvas fallback draws the same silhouette, colour and ring.
- [x] S3 Organ label and names. Two lines (name; system and module count), origin in the tooltip. `OrganismOrganGrouping`: a
      bare container leaf takes its parent, the top organ is "app root", names made unique by taking more of the path; ids
      untouched. New test `testOrganNamesSkipBareContainersAndStayUnique`.
- [x] S4 Routes end at the outside peer. `markview-organism-exchange.js` resolves `exchangeId` (transport, store kind, then
      proof on the line, in the file, or the connected module); `systemBundles` keeps it and merges both directions of one
      organ and peer (`both`); `systemLayer.project` ends the line at the node or draws a named stub that turns aside until
      its name has room. Count: window-edge fallbacks (`x: 8`, `width - 8`) = 0.
- [x] S5 Routes follow attention. Quiet thin lines without labels; lit by selection, by the pointer over the line (asked from
      the stage's own pointer handler, so drag and wheel stay with the stage), or by a selected or hovered organ, module or
      outside node. Organ hover glows.
- [x] S6 Pick a system. Legend systems are buttons with the module count; a press sets the existing toolbar filter to that
      system (second press or Escape: all). Shells turn to glass, the organ label reads "<system> · k of n modules". The pick
      is page state of the window (in memory, like the filter it reuses); no `Setting` was added.
- [x] S7 One label placer (`createLabelPlacer`) for both renderers: labels, organ discs, outside nodes, the other children of
      the stage (panels) and the view edge. Sizes are measured once per class and text; panels are read on every explicit
      re-placement and at most twice a second in the frame loop. `takenRects` and `systemLayer`'s `used` list = 0.
- [x] S8 Verification: see Review.
- [x] S9 Delivery: PR #532 merged (158f28c8, all PR checks passed), release v7.58.0 published (signed, notarized, stapled;
      copy in `build/MarkView-7.58.0.dmg`). Not installed: the app was running.

## Review

Counts and runs (worktree `MarkView-readable-shell`, 2026-12-18):
- `swift test --package-path Packages/MarkViewCore`: 273 tests, 0 failures.
- `./tools/tests/run.sh --tier pure`: 11 suites passed. `code-organism-web-tests`: 299 checks (was 287).
- `./tools/tests/run.sh --changed origin/main`: `code-organism-web-tests`.
- Hosted `testCodeOrganismViewAndThreeBundleInShippingEditor` with the new `checkReadableShell`: labels over labels, panels or
  the view edge = 0 in 60 views at 1500x800 (dark) and 60 at 1100x700 (light). It was red twice first: labels wider in WebKit
  than guessed (led to measured sizes) and stale panel rectangles after a resize (led to the fresh read).
- The same count in headless Chrome: 0 on OrganismSystems, OrganismOrders and a 22-module web application, two sizes, WebGL and
  the 2D fallback.
- Editor type ratchet 602 (not above its baseline), architecture lint passed, SwiftLint 49 = baseline.

Not done or different from the requirements:
- REQ-005 asked for at least 100 camera angles at three distances in the app. The app check moves and zooms the camera (12
  steps in each of 5 states); the stand has no way to turn it. The 100-angle count was run on the preview only.
- REQ-004: modules of other systems are hidden by the existing filter, not dimmed.
- REQ-005: an organ with no room around it is named on its own body instead of going unnamed.
- No app-probe run and no look at the installed app on a real display.
- The Swift field `OrganismOrgan.cellMembraneStyle` is no longer read by the page; it stays in the stored model (removing it
  changes stored snapshots: Boris decides).
- The tissue shader modes went with the tissue shapes: every module breathes the same way.
- In Inside and Peel modes file cells may reach out of a thin solid (screen, loop).

# Code Organism Atlas · four discrepancies and review findings R17/R18 (2026-12-17, 7.57.1)

Specification: `docs/features/code-organism-atlas`. The implementation was merged with PR #521 (7.54.0). The approved Cockpit
plan "four discrepancies" (found by reading the code) and the two open review findings of the paused run were still owed.

- [x] REQ-001..003: after Move cells an entry point belongs to the organ that owns its function, in the evidence and in the card
      text (`OrganismOrganGrouping.entryPoints(of:modules:)`, used by `OrganismBoundaries.resolving` and the folder scope); an
      entry point known only at module precision stays with its module.
- [x] REQ-013: a `[REDACTED]` namespace, key or version is never a known identity in `versionLinks`; the reason names the
      redacted field. One definition of the mask in the page (`O.redacted`).
- [x] REQ-011/019: each `Promise.all` task has its own lane and outcome in the simulation; the wait is rejected, undetermined or
      fulfilled, and the caller continues only after a confirmed join.
- [x] REQ-021: send and receive events inside paired spans: a timing divergence for an unambiguous pair, events without a pair
      listed per run with the reason and their own time (`OrganismSpanComparisonPair.unpairedEvents`), opened in their run.
- [x] R17/R18: the understanding notes of the overview are in English and say that DEC-001..006 are accepted. No project tool
      writes that field, so it was edited in the file (text only, no status).

Review. `swift test` 272 passed; `code-organism-web-tests` 287 checks; pure tier 11 suites; the three Organism host tests in the
HostedTests app passed; Debug build, architecture lint, SwiftLint (49 = baseline) and the unused-import check (0 in 4 files)
clean. Each fix has a test that is red without it. Not driven in the app: the new rows of the differences inspector (the
buttons of unpaired events) and the timeline rows of the three Promise.all outcomes; they are covered through the page's pure
functions only. Left as it is: a simulated join is labelled "All tasks fulfilled" and the explored one "Successful fulfillment".

# Required HTML previews for UI features (2026-12-17, issue #529, 7.57.0)

Specification: `docs/features/required-html-previews-for-ui-features` (DEC-001..004 given, DEC-005..007 answered by Boris during
the work: the reviewer's inspection is a reminder; UI Studio features need no preview; a person may override the condition).

- [x] I-1: `ui_change: yes|no` in the overview's front matter (`FeaturePreview`); no record at ready or later = exempt (DEC-003).
- [x] I-2: Quick Feature asks whether the request changes the UI, imports an attached HTML mock-up or generates
      `preview/index.html`, links it from `## Preview`; a failure leaves a draft and names the problem.
- [x] I-3: Prototype Studio's Create feature copies the prototype's `site/` into the feature and reaches ready through the lifecycle.
- [x] I-4: lifecycle condition `html-preview` on every step to the ready status and every start (`LifecyclePolicy.effectiveNeeds`),
      so the status menu, Mark Ready, the project tools, Implement with AI, Cockpit and the flow tools share one check.
- [x] I-5: reminder with Open preview at the hand-off; MarkView's own preview is regenerated when applied decisions change the UI.
- [x] Feature panel row (Changes the UI, Open preview, Generate preview), navigator row, a local `.html` link opens rendered.
- [x] PR #530 (13 checks passed), merged c597cb05; CI and Build & Release of the merge commit succeeded.
- [x] Release v7.57.0 from c597cb05: notarized, stapled, `spctl` accepted, codesign verified, Latest; copy in
      `build/MarkView-7.57.0.dmg`. The first upload timed out (HTTP 408); the same DMG was published with `gh release create`.
- [ ] Not installed: /Applications has 7.56.0 and the app is running with agent sessions; the reinstall is Boris's call.
- [ ] Acceptance criteria in the overview are unticked (no tool ticks overview criteria); `verified` is the owner's.

Review. New `FeaturePreviewHostTests` 6/6 (link and check, evidence, the policy condition, every store path, Quick Feature with a
fake assistant, Prototype Studio hand-off); hosted general part 0 failures, editor part 274 tests with 1 failure
(`testRealFeatureFlowAssistantHandoffs`: its feature recorded nothing about the UI, now part of the test) and green after the
fix; Core package 270/270; pure 11/11; architecture lint; SwiftLint 49/49; Debug build. Not done: the preview generation with a
real assistant, and the panel row, the reminder and the navigator row seen in the installed app. Known limit: a requirement an
agent edits through `markview_update_object` is not classified as a UI change; the agent passes `changes_ui`.

# BUG-145 · An agent terminal's tab keeps the old model after /model inside Codex or Antigravity (2026-12-17)

Boris: the tab title must show the model the agent runs now, also after `/model` inside the terminal, as when the model is
changed with the button. Only Claude Code tabs followed such a switch (`liveModelReported` required `liveModelSwitch`, which
only Claude has); Codex and Antigravity name the running model in their own logs, but MarkView matched those logs by folder.

- [x] `liveModelReported` renames any assistant's tab; Claude's family check stays; title helper `TerminalSession.title`.
- [x] Codex: own rollout = the `.jsonl` the terminal's `codex` keeps open (not subagent, not one-shot); model = newest `turn_context`.
- [x] Antigravity: own conversation = top-level one among the `brain/<id>` folders the terminal's `agy` keeps open; model =
      transcript's newest model step.
- [x] PR #528 (7.56.0), merged e4739978.
- [x] Release v7.56.0 from e4739978: notarized, stapled, `spctl` accepted, codesign verified, Latest; copy in
      `build/MarkView-7.56.0.dmg`.
- [ ] The reinstall is Boris's call (the pickup-sim Cockpit run is still going).
- [ ] Copilot and Cline: both record a model (Copilot per request in `assistant_usage_events`, by folder; Cline per session
      row matched by pid); not done, no live session to check what `/model` writes. Follow-up when one is available.

Review. Hosted 5/5 (`testTerminalLogsNameTheModelTheTerminalRunsNow` new, `testRealAITerminalLiveModelChanges` extended with a
Codex step terminal; with the old Claude-only rule it fails: tab stays "Codex · gpt-start"), Debug build, architecture lint,
pure 11/11, SwiftLint 49/49. Live read-only check: each running Codex tab of the installed app maps to its own rollout and
model. Found on the way: `URL.resolvingSymlinksInPath` strips `/private`, while the kernel names open files by their physical
path, so the open-file match resolves the folder with `realpath`. Antigravity holds its conversation folders only while a
turn runs; idle, the tab keeps its name (a switch shows from the next model step anyway). Not run: `qa-web-fault-tests` shard.

# BUG-144 · A Cockpit step's terminal tab names the project's model, not the model the step runs (2026-12-17)

Boris: "Map the complete feature backlog" was planned for Codex gpt-6.3-astra, but Claude Code Sonnet started. Evidence from
pickup-sim's agent logs: step 1 ran on Codex gpt-6.3-astra (session 14:51:49, 37 replies, all gpt-6.3-astra; process
`codex -m gpt-6.3-astra`); step 2 "Check implementation and delivery access" (Claude Code, opus) ran on Opus (34 replies
claude-opus-5-5) in a tab titled "Claude Code · sonnet". Cause: `AITerminalsController.terminalTitle` used `chosenModel(for:)`
(the project's Claude choice) while the command and `TerminalSession.model` used the step's model.

- [x] `openAITerminal` and `relaunch` resolve the model once for command, title and session.
- [x] PR #527 (7.55.1), merged acf7906a.
- [x] Release v7.55.1 from acf7906a: notarized, stapled, `spctl` accepted, codesign verified; copy in `build/MarkView-7.55.1.dmg`.
- [ ] The reinstall is Boris's call (it would stop the run going on in pickup-sim).

Review. Verified with `testRealAITerminalsLifecycleAndPersistence` (step-model terminal titled `Codex · gpt-fixture`; fails
without the change with `"Codex"`), Debug build, architecture lint, pure 11/11, SwiftLint 49/49. Not run: the full
`qa-web-fault-tests` shard. Open, asked Boris: the continuation at 14:51 started at step 1 although steps 1-3 had passed and
only step 4 was interrupted, so steps 1-3 run again; Retry step 4 launches at index 3, so it came from another path (the plan
screen's step picker?). The run screen's "Continuation point" card still showed the 10:58 text "Continuing from step 1 ...
Preserved 0 supported step(s)", which is stale and may have pointed the choice at step 1.
Answer: Boris chose step 1 in Edit plan & continue, so the re-run was his choice; the stale card is offered as a separate fix.
Feature statuses (asked 15:15): all 50 pickup-sim features say `backlog`, which "MarkView standard" does not define, so no rule
applies and only a person can move them; they were written by hand (provenance is not the tool's), passive-pickup in a45fc33 at
08:49, the other 49 at 09:12 (uncommitted). Options put to Boris: switch the project to Kanban, move 50 by hand, or an app
change that offers one move for every issue in an unknown status. `/model` in the terminal: Claude Code already renames the
tab from its session log; Codex, Antigravity, Copilot and Cline do not. Proposed: Codex from its rollout log first. Awaiting
answers.

# BUG-143 · A stopped Cockpit run can never continue from the step it stopped on (2026-12-17)

Stop left the running step marked `running`, so the run screen offered no way on but New plan (pickup-sim: stopped on step 4
of 11 after an Antigravity agent was silent for 72 minutes; 3 passed steps kept). Boris approved: Stop marks the step interrupted.

- [x] `CockpitRun.stop` interrupts the running members and says why; `CockpitRunStore.load` settles runs stopped by earlier
      versions; `retryInterruptedStep` accepts a stopped run with an interrupted step; the stopped run's hint offers no End.
- [x] PR #526 (7.55.0), merged.
- [x] Release v7.55.0 from 08cfb724: notarized, stapled, `spctl` accepted, codesign verified; copy in `build/MarkView-7.55.0.dmg`.
- [ ] The reinstall is Boris's call; BUG-143 stays in-review until he continues a stopped run.

Review. Cause read in code before the change: `stop()` never touched step statuses, `CockpitRunPhase` shows Interrupted only for
an interrupted step, `retryInterruptedStep` required `isUnfinished`. Verification: `cockpit-runtime-integration-tests` 6/6 with
the new packaged-runtime check (a hanging step, Stop, continue at that step: only steps 2-3 run, step 1 kept, partial result
recorded); `testCockpitRunRecoveryAndStorage` (stop, phase, hand-off text, continuation, legacy record settled on load);
negative checks fail without either part of the fix; the real Debug app, invisibly via app-probe on a copy of the pickup-sim run,
shows Interrupted with Retry step 4 / Skip to step 5 / Edit plan & continue; architecture lint, pure 11/11, SwiftLint 49/49.
Not checked: pressing Retry in the real app (it would start real agents). Not done: why the step-4 agent could stay silent for
72 minutes without Cockpit reacting (offered to Boris, not approved yet).

# BUG-142 · Cockpit loses control of its runs after macOS clears /tmp (2026-12-17)

The Cockpit runtime kept its per-launch TLS identity in `/tmp/mvt-<uuid>/`. `com.apple.tmp_cleaner` (daily, 00:00) deleted it
while the server and worker still ran, so every later `bin/control` request failed with "local Temporal credentials
unavailable". The Atlas run (paused 2026-12-12) could not be revised, retried or ended, and as an unfinished run it blocked the
feature's new plan. Three findings, one pull request each, one release at the end.

- [x] PR 1 (#522, 7.54.1): the per-launch runtime folder lives in Application Support (`MarkView/Cockpit/runtime/mvt-<uuid>`);
      each server holds a `flock` on `server.lock` and a later server removes the folders whose lock nobody holds.
- [x] PR 2 (#523, 7.54.2): a failed runtime request reports what `bin/control` said instead of a generic failure.
- [x] PR 3 (#524, 7.54.3): a revision the coordinator did not get is withdrawn from the run; the plan screen says why
      "Review and approve changes" waits while an earlier revision is on its way.
- [x] PR 4 (#525, 7.54.4): #524 read the coordinator state with `try? ... decode(`; the `silent-decode` lint failed the
      `cockpit` and `pure-tests (0)` checks after the merge. Now a do/catch that logs. I had not run the architecture lint on #524.
- [x] Release v7.54.4 from 234fa2b8 (v7.54.3 was published before the lint failure was seen): notarized, stapled, `spctl`
      accepted, codesign verified, app version 7.54.4; copy in `build/MarkView-7.54.4.dmg`.
- [ ] The reinstall (which also restarts the stuck runtime) is Boris's call; after it, end the paused Atlas run and start the
      new plan. BUG-142 stays in-review until then.

Review. The cause was read from the live state before any change: the run file (paused 2026-12-12, pending revision approved
2026-12-17 10:04), the plan screen through Accessibility ("Review and approve changes", disabled, no reason), the runtime
processes (server and worker from 2026-12-12 still running) and `bin/control` itself, which answered "local Temporal
credentials unavailable" for the folder whose TLS files `com.apple.tmp_cleaner` had removed. Verification: `go test ./...`
(the new lock tests fail when the lock is ignored); `cockpit-runtime-integration-tests` 3/3, 4/4 and 5/5 after each PR, with
"Executed N tests" matching the listed methods; the undelivered-revision check fails with the withdrawal removed; Debug builds;
SwiftLint and architecture lint clean. Logs in `build/bug-142/`. Not checked in the app: the plan-screen line (shown only while
a revision is in flight). Not fixed here: `/tmp/mvc-*/host.sock` folders of ended host bridges stay behind (nine since
2026-12-01); sockets are not removed by the cleaner, so they do not break anything.

# Code Organism Atlas · navigation (2026-12-12)

REQ-022 covers the outline, inspector, map focus and timeline. DEC-001
and DEC-002 remain accepted. F-001 and F-002 remain resolved. No related
open GitHub issue was found.

- [x] Make the outline, aggregate members and scenario steps keyboard accessible.
- [x] Preserve the containing organ, route direction and context during focus.
- [x] Rebind exact identities and explain gaps in coverage or lost selection.
- [x] Check the packaged editor, including partial analysis and both themes.

536c6bb9 (7.53.0) implements REQ-022. Atlas remains in progress.
In both WKWebView themes the keyboard reached the checkout port, four
NATS routes, HTTP, OrderRequest and a timeline step. Esc returned to the
invoking control, including a route beyond the first 60 of a list with
75 additional test routes. Search and Active set retained an outline
and a continuation to inventory. Fit moved the camera and clearing each
focus restored its earlier coordinates. The dark run simulated reduced
motion. A temporarily excluded step and port were recovered by ID.
A same-named function with another ID failed to resolve as expected.

The shared package has no transport. The test removes its function index
and checks that the editor reports file precision and opens normalize.go
at line 1 in the original snapshot. The layout cache now tracks changes
to analysis coverage. The empty-transport check uses packages/shared
because packages/contracts contains a gRPC definition.

All six hosted tests passed (build/atlas/navigation/host-final.log), as
did 260 Core tests, 11 pure suites and 241 web checks. The final Debug
build is in build/atlas/navigation/debug-final.log. Both builds matched
the JS, CSS and bridge contract. Architecture lint passed. SwiftLint and
editor diagnostic counts stayed at baseline. No production Swift changed.

# Code Organism Atlas · recorded run comparison (2026-12-12)

REQ-021 extends the existing step and attempt pairing with per-run message
evidence on a shared elapsed axis. DEC-004 and DEC-006 remain accepted,
and F-002 remains resolved. No linked or related open GitHub issue was found.
be17a11d (7.52.0) implements the remaining REQ-016 and REQ-021 criteria.

- [x] Compare independent bindings for a unique send or receive on each side.
- [x] Retain ambiguous steps, individual retry intervals and recorded outcomes.
- [x] Add run-specific field evidence, comparison navigation and snapshot errors.
- [x] Verify the packaged editor and update the requirement checks.

In both WKWebView themes, Run A used the project mapping for id and Run B
used its producer annotation. Both captured 42. The paired version
changed from v1 to v2. Missing, redacted and conflicting fields remained
unavailable for comparison. Cents stayed in each run's metadata. The
independent recording starts both aligned the selected send at 45 ms.
Run B's extra attempt was visible at 76 ms for 3 ms with an error outcome.
Different snapshot identities produced an explanation. Selecting either
side restored its own sequence, and the structural revision test passed.

Six hosted tests passed (build/atlas/comparison/host-final.log), along
with 260 Core tests, 11 pure suites and 229 editor checks. The Debug and
HostedTests 7.52.0 resources matched the source bundle. The build log is
build/atlas/comparison/debug-checked.log. Architecture lint passed.
SwiftLint and editor type counts stayed at baseline. The changed Core
source had zero unused imports.

# Code Organism Atlas · snapshot replay (2026-12-12)

c34445f9 (7.51.0) implements REQ-020 on `feat/code-organism-atlas`.
REQ-016 covers single-run values and REQ-021 includes the shared profile.
The paired comparison checks remain open. DEC-005 and DEC-006 are accepted.
F-001 and F-002 remain resolved. No related open GitHub issue was found.

- [x] Define event annotations and snapshot-specific project mappings in profile §4.8.
- [x] Connect playback identities and intervals to the common timeline and map.
- [x] Verify field evidence, missing receipts, gaps and source navigation after edits.

The packaged editor opened two synthetic local OTLP recordings with one
project mapping table. In light and dark themes the first showed id 42 via
legacy.order_id and the second showed it via the order.key annotation.
The inspector kept cents in metadata, showed both conflicting claims on
note and distinguished a redacted body from a missing price. Neither
synthetic privacy marker occurred in the hosted log. Both runs showed
Internal · Orders (Project-defined) after format moved to Risk. All four
source requests used the captured format.go at line 4. The resolved file
matched the captured edit. Selecting the sends at 45 and 46 ms left both
without a receive despite the static subscriber. The separate gap,
unmapped error, explicit backoff and retry remained selectable. Switching
to source exploration cleared recorded evidence.

All five hosted tests passed (build/atlas/replay/host2.log), along with
260 Core tests, 11 pure suites, 229 editor checks and architecture lint.
The clean Debug build is in build/atlas/replay/compiler-final.log. Both
application bundles matched the editor JS, CSS and bridge contract.
SwiftLint and editor type counts stayed at baseline. The five changed
production Swift files had zero unused imports. Core tests also rejected
missing and damaged captures and ambiguous delivery candidates.

# Code Organism Atlas · controlled simulation (2026-12-12)

99920a31 (7.50.0) on `feat/code-organism-atlas` implements REQ-019 and
the remaining rewind criterion of REQ-017. Both records are implemented.
DEC-004 stays accepted. The recording decisions and resolved findings
are unchanged. No open Atlas issue or linked REQ-019 issue was found.

- [x] Carry ordered parameters, assignments and assigned SQL reads in the snapshot.
- [x] Model boundaries and ordered deliveries without invoking project code.
- [x] Retain a state frame for every occurrence and verify the packaged timeline.

Both WKWebView themes identified invalid `input.sku` and `Quote.price`.
The HTTP 200 fixture returned price 19. Changing the response to timeout
removed the response read and client reply, kept the SKU and produced no
retry. Choosing the first rejection reached HTTP 400 before the request.
For order 42 the write changed a missing key to 1. Back and forward
restored the original frames. Initial 5 became 6. Disabling delivery
removed the write. Two SELECTs, a transaction, cache and file operations,
process arguments, launch and streams used local fixtures. Web tests
compared every occurrence of a repeated two-listener delivery and rejected
two members of the same competing group.

The evaluator handles selected source forms, safe numeric inputs and
simple record fields. Unsupported code can take a modeled result or end
with unknown output. The evaluation limit is 400 occurrences.

Debug and HostedTests resources matched the branch. All five hosted tests
passed (`build/atlas/simulation/host4.log`), as did 258 Core tests, 11 pure
suites, three changed suites including 222 web checks, architecture lint
and the SwiftLint and editor type ratchets. The import check found no
unused imports in the three changed production Swift files. Atlas stays
in progress. PR, merge and release belong to the feature delivery step.

# Code Organism Atlas · causal timeline and source exploration (2026-12-12)

The scenario timeline and source exploration are in 1ae3273d (7.49.0) on
`feat/code-organism-atlas`. REQ-018 is implemented. REQ-016 and REQ-017
record the covered criteria. DEC-004 remains accepted. DEC-006 and F-002
continue to specify recorded value binding. GitHub searches found the
closed predecessor #509 and no linked Atlas issue.

- [x] Index decisions, alternatives, calls and limitations from the selected snapshot.
- [x] Connect the shared occurrence timeline to anatomy and snapshot source.
- [x] Verify working files, historical source and all three timeline adapters.

In both WKWebView themes, the `/price` port and internal authentication site
opened the supported conditions. The validation decision branched to its
HTTP 400 exit and to the remaining checks. Returning from source preserved
the occurrence and marker. The same decision opened line 12 in working code
and line 10 in the commit. `Promise.all` exposed two lanes and the fulfillment
join. Nested calls collapsed and expanded. Go dispatch exposed both local
candidates plus an unresolved receiver. The Orders example showed derived
bytes and a receiver string on the shared timeline. Three recorded reads
retained distinct occurrences.

The source analyzer uses recognized control forms and direct calls. Dynamic
interface candidates use compatible signatures within the Go package.
Unsupported operations end at the first known limitation. The Orders
example supplies the simulation evidence. General state rewind and recorded
payload binding remain open.

Debug and HostedTests 7.49.0 used identical editor JavaScript, CSS and bridge
contracts. Five hosted tests, 256 Core tests, 11 pure suites and 204 editor
checks passed. The architecture, SwiftLint, editor types and changed-file
imports checks passed against their baselines. Logs live in
`build/atlas/scenario/`.

# Code Organism Atlas · exchange and protection (2026-12-12)

REQ-008, REQ-014 and REQ-015 are implemented in d99ba88c (7.48.0) on
`feat/code-organism-atlas`. The Atlas feature remains in progress.
DEC-002 keeps both layers on the ordinary map. DEC-004 separates code and
observations. The six decisions remain accepted and both findings resolved.
No linked GitHub issue was found. The earlier Code Organism issue #509 is closed.

- [x] Bind receptors, exits and replies to source sites and local participants.
- [x] Distinguish project routing from an external broker and stop at opaque peers.
- [x] Show check sites and exits within the correct handler, plus coverage gaps.
- [x] Check the packaged editor with a partial recording in both themes.
- [x] Run the build and regression suites.

The [pricing fixture](../Tests/Fixtures/OrganismExecution/services/pricing/quote.ts)
opens the handler on line 9. The membrane and the cell show shape, identity and
access checks on lines 10, 13 and 16. Rejection leads to HTTP 400, 401 or 403.
Accepting all three leads to the local call on line 19. The external service
ends the route. Its reply is read on line 20. The server replies on line 21.
The client call leads back to the original port. The preview handler has no
recognized check despite its neighbor. The imported recording has one explicit
check span ending in 0006 for authenticate. The two other markers retain their
source labels. A span alone cannot prove the predicate result.

Both themes opened lines 9, 14, 19, 1, 20, 4, 21 and 13 on the bound commit,
including both local contract declarations. UI, process, file, Swift bridge,
gRPC and NATS cards were exercised. The Orders subscription opens the Risk
handler. The project hub leads to the broker connection sites. Static analysis
covers the supported expressions and early exits. No external services ran.

Initial tests caught two missed member calls and a duplicate publication role.
The parser now recognizes the status and process name. The cell reuses the
existing message role. The final editor package was regenerated after adding
the optional declaration to the port model.

All five hosted tests passed in `build/atlas/ports/host-final.log`. The two
app bundles match the editor JS, CSS and bridge contract. Clean Debug, 255
Core tests, 11 pure suites, three changed suites including 196 web checks,
architecture lint and diff checks passed. SwiftLint and editor diagnostics
match their baselines. There are no unused imports in the three changed
production Swift files. Logs are under `build/atlas/ports/`.

# Code Organism Atlas · control and state (2026-12-12)

REQ-011 and REQ-013 are implemented on `feat/code-organism-atlas`.
DEC-002 keeps overlays on the organ layout. DEC-004 separates possible transfers,
modeled outcomes and observations. No new decision or unresolved finding.
GitHub has no linked Atlas issue. The earlier Code Organism issue #509 is closed.

- [x] Bind saved process edges to matching sources. Show trigger, handler, calls,
  decisions, deferred work, independent lanes, supported joins and returns.
- [x] Index resource owners, access sites and timer triggers. Follow Record to exposure.
- [x] Separate shared-table topology from evidence about a committed row version.
- [x] Check source navigation and both themes in the packaged editor, then run repository checks.

Evidence for 66f7fde0 (7.47.0) on `feat/code-organism-atlas`

- [Execution fixture](../Tests/Fixtures/OrganismExecution) in the packaged editor,
  light and dark. In **Control and execution**, select the saved graph or the
  registration for `/check`. The two tasks have separate lanes. The successful
  join names the required fulfillments. The decision, return, timer, insert and
  first read opened lines 3, 12, 3, 6 and 9 of their own files in the same commit.
  The nested operation stayed highlighted on the map after navigation.
- In [Orders](../Tests/Fixtures/OrganismOrders), the callback led to
  `onOrderCreated`, `ledger.Record` and the selected **Write → exposure** marker.
  The mutation opened `services/risk/ledger/book.go:6`. Going back restored the handler.
- In **State and data**, the timer and reader remain separate from both writers.
  In the model and in the imported five-span OTLP fixture, version v2 of row 42
  selected the update. In the recording this was span 0002 → 0004 (suffixes).
  The read of 17 and the final read without a version have no continuation.
  Giving both writes v2 made the simulated version ambiguous. Selecting the
  second read of 42 displayed its own span ending in 0005.
- The initial navigation test exposed a lost marker when the inspector retained
  a return path. Map selection now uses the operation ID. The occurrence ID was
  hidden in collapsed evidence and is now visible directly on the span card.
  All five hosted tests passed in `build/atlas/execution/host4.log`.
- Clean Debug and final incremental build, 250 Core tests, 11 pure suites,
  3 changed suites including 183 web checks, architecture lint and diff checks
  passed. SwiftLint and editor diagnostics matched their baselines. No unused
  imports in six changed sources. Both builds matched the bundled JS, CSS and
  bridge contract. Logs are under `build/atlas/execution/`.
- Coverage is source-based for supported Go and JS/TS forms. The SQL example
  uses literal statements and matching client and table names. The test uses
  local input and a synthetic recording. It does not execute a database or bus.
  REQ-008 still includes protection markers outside this step.

# Code Organism Atlas · system participation (2026-12-12)

Stage 2, REQ-007 through REQ-010 and REQ-012. DEC-002 keeps the organ layout stable.
DEC-003 distinguishes structural support, contracts and cell-local types. DEC-004
separates candidate routes from observations. No linked Atlas issues were found.

- [x] Index operation sites and structural uses in the analyzed snapshot.
- [x] Explain individual subscriptions, patterns, consumer groups and unresolved routes.
- [x] Overlay systems in place and open crossings and joints independently.
- [x] Check typed bridge handlers, RPC direction and ambiguous response evidence.
- [x] Exercise the shipping editor, fixture and repository checks.

Evidence for 7b49a7fe (7.46.0) on `feat/code-organism-atlas`

- Open **Systems** in the [shop fixture](../Tests/Fixtures/OrganismSystems) for the six views.
  The nine primary roles and the original Systems arrangement remain available. **Full anatomy**
  clears focus and overlays. The legend returns to an active view. In the checkout cutaway the
  send cell participates in Transport and owns uses of the local Preview type.
- The POST /inventory crossing and OrderRequest joint have separate hit targets on the same
  segment. Switching layers keeps the projected crossing in place. The bridge resolves the
  Swift payload by messageType. IPC and the queue name their handlers. The gRPC client consumes
  Result. Only the service signature is available. A read in a function with two HTTP requests
  stays unassigned. The Foundation Backbone links Normalize to its two callers.
- The four NATS routes comprise three candidates for stock.new and one for stock.old.
  The independent wildcard receives its own branch. The exact jobs.fast group admits one
  eligible member. Dynamic expressions stay unresolved. In the playback test only the linked
  receipt has a message link. The other event shares its destination without a causal link.
- REQ-007, REQ-009, REQ-010 and REQ-012 are implemented. REQ-008 criteria 1 and 3 through 5
  are covered. Criterion 2 also needs the remaining state and protection work. DEC-002 through
  DEC-004 remain accepted, F-001 and F-002 remain resolved and Atlas is in progress. GitHub
  searches for Atlas and Organism found only the predecessor #509, already closed.
- The packaged WKWebView test exercised light and dark themes and checked 16 source requests
  against eight exact paths and lines in one snapshot. All five selected app tests passed
  (`build/atlas/systems/host8.log`). Both app bundles matched the editor JS, CSS and bridge contract.
  Clean Debug, 245 Core tests, 11 pure suites and 3 changed suites passed, including 165 web checks.
  The analyzer exceeded the file limit by two lines before the call index moved to the channel
  cache. Architecture lint then passed with 1,985 lines in the analyzer. SwiftLint and editor
  diagnostics stayed at baseline. Seven changed Swift sources had zero unused imports.

# Code Organism Atlas · boundary editor (2026-12-12)

Stage 2, REQ-002. DEC-001 separates membership from source identity. DEC-005 and
the resolution of F-001 require the selected snapshot's own rules.

- [x] Resolve project rules by exact member identity and expose missing or ambiguous references.
- [x] Preview membership and crossings before a change, repair or removal.
- [x] Exercise reopen, capture, revision and recording isolation and compare source bytes.
- [x] Check the packaged editor and repository suites and record the results.

Evidence for a03fae19 (7.45.0) on `feat/code-organism-atlas`

- The editor moves whole modules. Preview covers rename, split, merge, move and shared extraction.
  On the Orders fixture the Risk card changed from two modules and two files to one of each.
  Moving ledger to Orders exposed the crossing port. Removing the move restored the original groups.
  Both results survived opening another store. The original source files stayed byte-identical.
- The editor left a missing format path unassigned. With two possible matches the replacement
  control started empty. Choosing alpha, previewing and applying assigned only alpha after reopen.
  A second window's stale preview could not overwrite a newer edit.
- A commit without rules showed all boundaries as inferred. A move saved against that commit
  stayed separate from live rules and a local capture. Playback of two related Orders spans
  showed “Internal · Orders (Project-defined)” on both map and timeline after the format module
  moved to Risk. A later edit to the capture itself also left the imported call unchanged.
  Leaving playback restored the capture's updated membership.
- All 5 focused hosted tests passed, including the two bridge tests. Both themes ran in WKWebView.
  The bundled editor, styles and bridge contract in Debug and HostedTests matched a03fae19.
  A clean Debug build, 240 Core tests, 11 pure suites, 3 changed suites including 151 web checks
  and architecture lint passed. SwiftLint and editor type diagnostics stayed at baseline.
  The analyzer reported zero unused imports in the nine changed Swift sources.
- REQ-002 is implemented. REQ-020 criteria 3 through 6 cover the historical boundaries.
  DEC-005 remains accepted and F-001 resolved. Atlas stays in progress.

No linked Atlas issues. The predecessor #509 is closed.

# Code Organism Atlas · behavioral cells and counts (2026-12-12)

Stage 2, REQ-001 and REQ-004 through REQ-006. DEC-001 separates home, role and source.
DEC-004 distinguishes static evidence, simulation inputs and observations.

- [x] Preserve direct calls, ambiguous candidates, public interfaces and supported state effects.
- [x] Explain inferred boundaries and open multi-file cells, individual roles and cooperating operations.
- [x] Disclose unique participants, coverage and filtered totals in repository and organ summaries.
- [x] Exercise the Risk cutaway, evidence and return from source in the shipping editor and run repository checks.

Evidence for 120083e3 (7.44.0) on `feat/code-organism-atlas`

- In both themes WKWebView selected registration at Risk line 11, handler at 14, publication at
  20 and the write at ledger line 6. The cell lists both files. Returning from source restored
  the selected role or operation group and cutaway. All 18 source requests used the selected snapshot.
- The Risk consumer disclosure linked to both ends. Folder scope showed 2 of 10 files and
  retained all ten contributions. The model counted ten direct calls as one dependency on
  that neighbor and kept all sites. Ten sends to one handler produced one event consumer.
- The first hosted run used a stale generated bundle. Rebuilding it from the editor inputs
  fixed the missing inspector. Final Debug and HostedTests bundles and styles matched the
  checkout. All 3 focused hosted tests, 238 package tests, 11 pure suites and 142 changed
  web checks passed. SwiftLint and editor type diagnostics stayed at baseline. The 9 Swift
  source files had zero unused imports.
- REQ-001, REQ-004, REQ-005 and REQ-006 are implemented. DEC-001 through DEC-006 remain
  accepted and F-001 and F-002 remain resolved. Atlas stays in progress. The display-name
  check changes the model name without changing the source. Saved project edits belong
  to REQ-002. The state check covers direct Go map mutations and makes no claim of execution.

No linked issues. GitHub search found only the closed predecessor for Code Organism.

# Code Organism Atlas · NATS route (2026-12-12)

Stage 1, SRC-003. DEC-002 keeps both overlays on the same organ layout. DEC-003 separates
the input type from the message. DEC-004 distinguishes source matches from example values.

- [x] Retain subject definitions, publish expressions, callback registrations and direct calls in the snapshot.
- [x] Follow the route from Orders to Risk and onward from the handler. Keep unmatched publications visible.
- [x] Combine Transport and Contracts in place with one source address and an explicit example input.
- [x] Exercise the analyzer and the shipping WKWebView, run repository checks and record partial acceptance.

Evidence for 6683f961 (7.43.0) on `feat/code-organism-atlas`

- The package and the hosted editor read the same Go project under `Tests/Fixtures/OrganismOrders`.
  In both themes the registration marker focuses Risk line 11. The handler, conversion, ledger
  declaration, approve call and outgoing publication have their own addresses. Both Risk interfaces
  are reachable from its file cell. The inspector keeps risk.approved and orders.rejected visible.
- Ten source requests from WKWebView used the active snapshot. Eight from the two map markers
  and matching inspector rows selected `services/orders/main.go:15`. Two selected the Cents
  declaration at `packages/types/order.go:5`. Removing and restoring Contracts kept Transport in place.
- Source exploration shows a possible delivery. The explicit example assumes delivery, derives
  `0x34 0x32` from the supplied string and displays the decoded string “42”. Cents stays in Orders.
  An alternative ID, a different amount, an ambiguous callback, a mutation before publish and
  a second registration in the same function exercise the limits of that inference.
- Debug built successfully. All 234 package tests, 11 pure suites, 121 changed web checks and
  3 app-hosted tests passed. The editor type and SwiftLint checks stayed at baseline.
  The 3 changed Core source files had zero unused imports. Debug and HostedTests packaged
  the same JavaScript and CSS as the branch.
- REQ-004, REQ-008, REQ-010, REQ-012 and REQ-016 remain partially implemented. The accepted
  decisions and the resolution of F-001 and F-002 are unchanged. The general simulator and
  observation of recorded payloads are outside this route.

GitHub search found no Atlas issue. The earlier Code Organism issue #509 is closed.

# Code Organism Atlas · selectable organs (2026-12-12)

Stage 1 of the four stages in the Atlas overview, following SRC-005 and DEC-001.
This step covers REQ-003 and the membership evidence it needs from REQ-001 and REQ-004.

- [x] Carry stable organ identity, responsibility, membership and supporting paths in the selected snapshot.
- [x] Share one card between the overview shell, label and outline, including singletons.
- [x] Open a cutaway with file cells, internal connections and membrane ports. Restore the organ on close.
- [x] Exercise both themes in the shipping editor and run the repository checks.

Evidence for 5ae537df (7.42.0) on `feat/code-organism-atlas`:

- The shipping WKWebView passed 56 checks on the server singleton and the two-module internal group.
  Both themes exercise surface picking over a member, the label and outline, every card row, the cutaway,
  the source handoff and return to the same X-Ray, then the selected organ and overview.
- An early hit before the first animation frame missed the restored organ. Updating world matrices when
  building shells and restoring the camera fixed that case. All three focused app-hosted tests passed.
- Debug built successfully. All 231 package tests, 11 pure suites and the changed suite passed
  (114 Organism web checks). SwiftLint and editor diagnostics stayed at baseline. The four changed
  Swift source files had zero unused-import warnings.
- Atlas remains in progress. File cells preserve the available source precision. The broader behavioral
  cell analysis, curation and scenario work belong to the remaining stages. No Atlas GitHub issue was linked.

# Code Organism: systems, organs, message bus, Active set, signal propagation (2026-12-10)

Goal from Boris (2026-12-10, `/goal`): a serious rework of the Organism view in X-Ray. Branch `feat/code-organism-systems-signals`.

What he asked for, in his order, with the later additions of the same day:

1. Mark elements as Active (one, then the ones linked to it), then "Show Active only".
2. Too many elements, names merge: arrange them by static proximity, gRPC, process communication or events.
3. Transport is wrong: modules that only use a transport, and type modules, are shown as Transport. NATS carries almost all
   communication in `broker-fabric` and is not visible at all.
4. See calls one after another: select an element and a channel kind, hide everything, light up only what it reaches next, step by step.
5. Draw separate systems: transport, base types, logic, security, data, runtime, adapters, foundation, external I/O.
6. Search hides everything that is not a result; it searches files everywhere and leaves the matches with their shells.
7. More room between elements, between organs and inside them.
8. An organ is a group of elements that stay together although its parts belong to different systems.

Evidence before the change (`OrganismAnatomyAnalyzer.buildLiveWorkspace` on `broker-fabric`, 188 modules, 1542 files): the services
`execgw`, `marketdata`, `recorder`, `orderrouter`, `strategy`, `portfolio`, `projections`, `signal` are classified Transport because
they import NATS and gRPC; `packages/go/natsutil` and `packages/go/subjects` (the real bus plumbing) are Foundation; the protocol
breakdown has no message bus, NATS traffic is counted as "IPC/Queue" on import edges.

## Plan

Core (Swift, `Packages/MarkViewCore`):

- [x] `OrganismMessagingAnalyzer`: subjects (constants, helper functions, literals), the lines that publish, request and subscribe,
      wildcard matching, deliveries file to file. `anatomy.messageBuses`; protocol `messageBus`; bus channels between modules.
- [x] Systems: a module is Transport when communication is its purpose, not when it uses a protocol. New systems Security, Types &
      Contracts, Adapters & External I/O beside Interface, Logic, Transport, Data, Foundation, Runtime.
- [x] Organs: `anatomy.organGroups` groups modules of one component (a service, an app, a package family); the layout keeps a group
      together whatever the systems of its parts, with more clearance between organs, modules and cells.
- [x] Content search over the snapshot's files (bridge message `organismSearchContent`, result in the organism state).

Page (`markview-organism-model.js`, `-scene.js`, `-view.js`, `organism.css`):

- [x] One focus mechanism: a focus set (modules, files, functions) hides everything else and keeps the shells of what is left.
      Active set, search and signal propagation all produce a focus set.
- [x] Active: mark and unmark from the inspector and the keyboard, add linked elements, "Active only", clear; kept per window and root.
- [x] Search: names and file contents; the organism keeps only the matches with their shells while a query is set.
- [x] Signal: from the selected element, by channel kinds (calls, events, gRPC, HTTP, storage, imports), one hop per step, forward
      and back, play; only the lit elements stay visible.
- [x] Message bus drawn as a hub with its subjects; publishers and subscribers linked through it; inspector for a bus and a subject.
- [x] Arrange by: organs (default), systems, static links, runtime calls, events. Labels: organ names first, module names decluttered.
- [x] New systems and the bus protocol in palettes, filters and legend.

Checks:

- [x] Package tests for the analyzer (bus fixture, systems, organ groups, spacing), `code-organism-web-tests` for the page model,
      hosted test of the page in a real web view, the analyzer on `broker-fabric` before and after, app probe screenshots.

## Review (2026-12-10)

What changed, on `broker-fabric` (188 modules, 1542 files) before and after:

- Transport: the eight services that only use NATS/gRPC are Core Logic again; Transport is 9 modules that carry messages (`natsutil`,
  `subjects`, `ipc`, `mcp`, the event buses). New systems: Security 1, Types & Contracts 6, Adapters & External I/O 7.
- NATS: one bus hub, 132 subjects, 364 deliveries between 22 modules; a subject and the bus have inspectors; "Events" is a channel kind.
- Organs: 37 named groups instead of 111 loose modules; the smallest gap between two modules is 4.4 units.
- Analysis time 171 s to 11.7 s. A `sample` of the whole run showed `String.contains` on Swift strings in the hint, exchange, security
  and messaging scans; they now compare bytes (`OrganismTextScan`, `memmem`). The first guess (per-channel regex rescans) changed nothing.
- Page: one focus set with one banner ("Show everything"); Active set (kept per root in the window's page storage), search over names,
  subjects and file text, signal steps downstream and upstream over chosen kinds, five arrangements, region outlines.

Checks run: `swift test` (all suites, 0 failures, with `OrganismSystemsTests`), `code-organism-web-tests` (110 checks, 26 new for the
focus module), `./tools/tests/run.sh --tier pure` (11 passed), hosted `EditorHostTests` organism tests in a real WebKit host (search
isolates 1 of the fixture's modules, the text hit adds a second, Active only, linked, signal, five arrangements, the bridge message),
`architecture-lint.sh` (0), SwiftLint ratchet (49 = baseline), editor type ratchet (602, unchanged), Debug build.
Seen with my eyes: pictures of the real page with the `broker-fabric` state (organs, systems, search "JetStream", signal from
`orderrouter` steps 1 and 2) taken in an invisible hosted window on a clone of the repository.

Not done, and known:

- Not driven by hand in the installed app: mouse picking of a bus hub, the keyboard keys (A, `[`, `]`, Esc), Play.
- The search list counts every file hit; the banner counts the files it could place in the shown model (199 against 197 for "JetStream").
- Labels of files still overlap around a dense module during a signal step.
- An outside peer "NATS Server" is drawn beside the NATS hub: the hub is the traffic inside the repository, the peer is the server process.

# Six PDF-based MarkView themes (2026-12-09)

Feature `six-pdf-based-markview-themes` (GitHub #506), branch `feat/six-pdf-based-markview-themes`. Records checked: REQ-001..003,
DEC-005..007 (accepted), Q-001 (answered B), F-001 (resolved), discussion.md, SRC-001/002 with bonus.pdf pages 3, 4, 5, 8, 10, 11.

## Plan

- [x] Six theme files in `MarkView/Resources/Themes/` (order 110 to 160, after Daylight): three dark, three light (DEC-006).
- [x] Swatch-to-role mapping written down as DEC-008 (proposed: the specification left it open).
- [x] Hosted tests: 15 listed presets and the Classic rows, mode and palette colours of each preset, contrast, the per-window
      workflow (select, other window, accent and reset, restore, new window), the painted web pages of all six.
- [x] README and the architecture note on `markview-themes.js`.
- [x] Debug build succeeded (17 files in the bundle's Themes folder); `swift test` 203 passed; pure tier 10 suites passed; hosted
      `testIndependentWindowThemes`, `testThemeModelAndStoredSettings` and `testWebThemes` passed; SwiftLint 49 warnings (baseline 49).
- [x] Version 7.32.0 (minor), PR #507 (13 checks passed), merged as 4ba35c48, release v7.32.0 published (signed, notarized, Latest).

## Review (2026-12-09)

- Delivered: six JSON theme files, no Swift change besides a comment; the web tokens of the six are derived from the native colours.
- Evidence: hosted `testThemeModelAndStoredSettings`, `testIndependentWindowThemes`, `testWebThemes` pass locally and in CI; the
  release bundle has 17 theme files; `spctl` accepts `MarkView-7.32.0.dmg` as Notarized Developer ID.
- Open: DEC-008 (swatch-to-role mapping) is proposed, not accepted. `#D3381C` of Maple Leaf Hunting is not used value for value.
  The themes were seen only in picker captures of the hosted tests, not in the installed app (`/Applications` has 7.31.0).

# Every agent call uses the agent's own parallel work (2026-11-26)

Goal from Boris: check every place that calls an agent (Claude Code, Codex, Antigravity, Copilot; buttons included) and call each one
optimally: when the task has independent parts, run them in parallel (Claude: subagents, a workflow for list-shaped work), or let the
agent create the parallel calls itself; Codex and Antigravity have their own mechanisms and settings.

## Audit (2026-11-26, code and the installed CLIs)

- 119 one-shot runs (`AIOperation` -> `CLICompletion`), 16 prompts sent into agent sessions (`AITerminalsController.sendToAssistant`),
  about 30 user actions that call the assistant several times. Outside managed Cockpit runs no prompt mentions subagents or parallel
  work; `AgentLaunchCapabilities.interactiveDelegation` is never read; `cockpitDelegation` is read only by `CockpitSession`.
- Gap: a plain Cockpit plan shows "Delegation to subagents" and the planner may mark `delegate`, but `CockpitSession` passes delegation
  only to managed (feature) runs, so the agent is told "Do not delegate".
- Mechanisms (CLI versions on this Mac; docs checked 2026-11-26):
  - Claude Code 2.1.332: subagents through the `Agent` tool (not "Task" any more); a dynamic workflow starts when the prompt says
    "use a workflow" (not in `-p`), without approval under bypass permissions; size is the person's `workflowSizeGuideline`.
  - Codex 0.172: subagents are on by default (`agents.enabled`) but start only after a direct request; they inherit the sandbox and
    approvals.
  - Antigravity 1.5.18: the agent starts subagents with its `invoke_subagent` tool (built-ins `research`, `browser`, `self`);
    `/run-workflow` asks to approve its script unless the permission preset allows it.
  - Copilot 1.0.114: `/fleet` only tells the agent to split the work into todos and run the independent ones as parallel subagents;
    no setting turns it on; `--fleet` does not work with `--acp` (one-shot runs).
  - Cline 3.0.74: no subagent mechanism.
- One-shot runs cannot delegate today: Claude gets only Read/Grep/Glob, Copilot `view grep glob`, Cline plan mode.

## Plan

Phase 1 (PR 1): interactive sessions, where the agent itself can run parallel work.
- [x] Provider: `parallelWork` replaces `cockpitDelegation` (the mechanism in words + the sentence that asks for it for a task with
      independent parts, and a stronger one for a list of independent items: Claude "use a workflow", Codex an explicit request to
      spawn one subagent per item, Antigravity `invoke_subagent`, Copilot parallel subagents as /fleet does). Cline: none.
- [x] Every send: Implement with AI, Fix with AI, a goal via `markview_agent_send`, the bug basket (no more "for each bug in turn"),
      Resolve conflicts, PR "fix all" and review tasks, CI failure fix, GitHub issue implement, Deployments discovery, prototype handoff.
- [x] Cockpit: a plain plan honours "Delegation to subagents" and the step's `delegate` like a managed run; the planner hears the
      mechanisms in every plan.
- [x] Tests: prompt tests per provider and per send; Cockpit hosted tests; one live run per assistant in a scratch repository that
      shows the subagents were started (Claude, Codex, Antigravity; Copilot not run: quota exhausted).
Phase 2 (PR 2): one-shot runs, where MarkView runs the independent calls itself.
- [x] Independent calls of one action run concurrently with a small bound (document translation chunks, QA screen reviews, UI Studio
      screens, X-Ray book parts and scenarios, intake attachments, Book PDF chapters, Insight "Explore all"); calls that depend on
      each other stay in order. Done for translation, Book PDF passages and paragraphs, X-Ray scenarios, attachments; the rest stay
      in order or were already concurrent (see the review).
- [x] A read-only run over many files may use read-only subagents where the CLI supports them: moved to phase 3 (the goal asks for
      it; the probes show it stays read-only).
- [x] One release at the end, minor bump.
Phase 3 (PR 3): a one-shot run that may read files can hand independent reads to the CLI's own subagents (the goal's "or let the
agent create the parallel calls itself"); probes on 2026-11-26 decided each CLI:
- [x] Claude: `Agent` joins Read/Grep/Glob when the run may read files (probe: two Explore subagents at once, only the session's
      tools, a schema answer still arrives); the stream parser keeps the Agent tool's input out of the answer and still shows the
      subagents' reads.
- [x] Codex: subagent tools off in one-shot runs (`-c agents.enabled=false`): an `--ephemeral` exec has no rollout for a child to
      load ("collab spawn failed ... no rollout", v1 and v2), so every spawn fails and costs a turn; Codex already runs independent
      reads as parallel tool calls (probe: both `cat`s started before either ended). Dropping `--ephemeral` would store document
      contents in `~/.codex/sessions` and make `resume --last` in the AI panel open a one-shot run.
- [x] Antigravity: no change; print mode already starts `invoke_subagent` subagents side by side and the deny list holds inside
      them (probe: a subagent's `write_file` was denied, no file written).
- [x] Copilot: unchanged (`--available-tools view grep glob` leaves out its subagent tool); the quota is exhausted for every model, so
      adding it cannot be verified; after the quota resets. Cline: no mechanism.
- [x] Tests: hosted launch and parser tests (a recorded Claude stream with two subagents); one live run of the app's own path per
      changed CLI. Minor bump, one release.

## Review (2026-11-26)

- Phase 1: PR #452 merged as 2d17c917 (7.9.0): `AssistantProvider.parallelWork` + `ParallelWork.parts/.items` in every prompt sent
  into an agent session, built for the terminal that receives it; Cockpit plain plans delegate marked steps when the switch is on.
  Live: Claude Code `-p` started two Agent subagents, interactive Claude Code started a workflow on "use a workflow", Codex `exec`
  started two child threads, Antigravity `-p` started two `self` subagents. Copilot not run (monthly quota exhausted; its configured
  model `claude-sonnet-4.5` is no longer available).
- Phase 2: PR #453 merged as 084c192c (7.10.0): `SideBySide.map` (MarkViewCore) and `CLICompletion.sideBySide = 3`; side by side
  now: Translate document sections, Book PDF passages and shortened paragraphs, X-Ray automatic scenario traces, new-feature
  attachments (sources still made in order). `PrototypeAI.sideBySide` runs on the helper (its own task-group loop deleted).
  Already concurrent before: X-Ray book chapters (4) and the parts of the X-Ray code analysis. Left in order on purpose: UI Studio
  screens (scenario names depend on the screens written), QA reviews (already-reported findings and numbering), Insight "Explore
  all" (one current node and task), Insight "Decide all" (chunks must agree, one key).
- Evidence for phase 2: Core tests (157), new hosted tests that fail with the limit set to 1, 37 hosted tests of the touched files,
  4 gui suites, `book-pdf-live` with Claude (translation 227 → 195 words, 50% shortening 227 → 126), and one live X-Ray run on a
  fixture through a temporary uncommitted hosted check (3 scenarios traced together, +12 s → +21/22/24 s).
- Open for Boris (1) was decided by phase 3 (the goal asks for it): read-only subagents in one-shot runs. Probe: `claude -p --tools Read,Grep,Glob,Agent` started two subagents
  at once, each had only Agent/Glob/Grep/Read and could not write a file, so it stays read-only; not switched on because the heavy
  runs (X-Ray code analysis) are already split by MarkView and need exact `file:line` evidence that subagent summaries may lose, and
  every run would spend more tokens. (2) DEC-033: plans made outside Build keep "Delegation to subagents" off by default.
- Found on the way: BUG-131 (a Markdown attachment's copy is read as a second source with the same id), recorded, not fixed.
- Phase 3: PR #455 merged as f915a9a5 (7.11.0): Claude one-shot runs with a folder get `Read,Grep,Glob,Agent`; the stream parser keeps
  the Agent tool's input out of the answer (before, a subagent's task reached `answerDelta` and the answer counter); Codex one-shot
  runs turn subagent tools off (`-c agents.enabled=false`). Evidence: a hosted test (tools, Codex flag, a recorded two-subagent
  stream through the parser) that fails with the old parser filter; live through `CLICompletion.run` on a three-file fixture
  (temporary hosted check, not committed): Claude asked for subagents 14 s, not asked 7 s, Codex 8 s with three `cat`s started
  together and no spawn attempt; in the red run the streamed answer showed "Starting three subagents in parallel" and their tasks.
  Antigravity unchanged (already starts subagents under its deny list, verified); Copilot unchanged and not run (quota).
- Phase 4: PR #456 merged as 1bc1ec99 (7.12.0): every new Cockpit plan starts with "Delegation to subagents" on
  (`CockpitControls.newPlan`; DEC-038 proposed, extends DEC-033); unreadable controls keep the restrictive default. Evidence: the
  real-window routing test asserts it and fails with the old default; 21 Cockpit managed-run hosted tests.
- Release: v7.12.0 published 2026-11-27 (contains 7.11.0) after Boris restored the `markview-notary` profile; notarized, codesign
  and spctl accepted; DMG copied to build/. Not installed.
- Boris 2026-11-27: skip the Copilot CLI agent; accept DEC-038; Copilot Cockpit must be optimal too. Its agent calls inside a step
  are covered (planner and supervisor one-shot runs can start subagents, step agents delegate by default); its steps still run one
  at a time. Boris chose "spec first, then build": feature `cockpit-runs-independent-plan-steps-side-by-side` (REQ-001..006,
  DEC-001..003, Q-001 blocking, Q-002), status draft, awaiting his review. Found on the way: BUG-132 (with Fix bugs on, a
  verification step's source changes are not audited).
- Copilot (open, quota; every offered model answers "exceeded your monthly quota", checked again with six low-cost ones): the
  one-shot profile disables its parallel tools `task`, `read_agent`, `write_agent`, `list_agents`, `run_dynamic_workflow` and
  `dynamic_workflows_manage` (its "Disabled tools" notice, printed before any model call; all marked `safe` in its session
  records), but no recorded session ever ran them, so how its subagents obey `--available-tools` and ACP permission
  requests is unknown; add `task` to the ACP one-shot profile only after a live run once the monthly quota resets.
- CI: PR #453's build job failed on a new warning (unused `addTaskUnlessCancelled` result) and an unused import in `SideBySide.swift`;
  fixed in PR #454 (ba250238, 7.10.1). PR #452's build job timed out in the unused-import step (107 recompiled files, 35 min); the
  same check run locally over every changed source of both PRs finds nothing.

## Phase 5: Cockpit runs independent plan steps side by side (2026-11-27)

Boris approved the spec `cockpit-runs-independent-plan-steps-side-by-side` (REQ-001..008, DEC-001..003; Q-001: a "Parallel steps"
switch, on by default; Q-002: a managed run reviews with two agents at once, in this feature). BUG-132 went first (PR #457, 7.12.1).
Branch `feat/cockpit-parallel-steps` (worktree `../MarkView-parallel-steps`), one PR, minor bump, one release for the batch.

- [x] Model: `CockpitStep.parallelGroup` and `CockpitControls.parallelSteps` (both left out of the JSON when empty/off, so old plans
      keep their fingerprints; `newPlan` turns the switch on, `affectsSteps` counts it); `CockpitPlan.group(containing:)`,
      `members(from:)`, `parallelGroups`, `normalizeGroups()` (plain plan: 2 to `CLICompletion.sideBySide` adjacent members, no
      prerequisite, recovery, QA scenario or last step; managed: reviews only), called by parse and every edit; `ungroupStep` moves the
      step after its group; duplicate inserts the copy after the group.
- [x] Planner: schema `group`, `CockpitPlanning.groupRule` in the prompt only with the switch on and only for a plain plan, parse keeps
      a label only with the switch on.
- [x] Managed compose: with the switch on and a second reviewer (an agent that is neither the implementer nor the reviewer), two
      review steps in group "review"; findings absorbed inside one save; `keepOneReview` when the switch goes off.
- [x] Workflow (Go): `Step.Group`, `StepTask.GroupMembers`, `Start.Kept`; behind `GetVersion("parallel-step-groups")` a valid group
      runs its members from `Current` to the group's end at once, results in plan order at the end, stop/pause cancels all, an
      activity error cancels the rest, a failed prerequisite member pauses and Retry runs the failed members again; `group_test.go`.
- [x] Record (`CockpitRun`): `currentMembers`, `complete(stepID:)`; a member's result waits in `groupResults` until the group ends,
      then all are appended in plan order; pause/retry/restart/continue (keeps the members that passed, `keptMembers`) for groups;
      refusals and signals name their step (`stepSignals`, `quietestStep`).
- [x] Execution: a clock, meter and time-limit watch per running step; a group adds its wall-clock time (`busySince`, DEC-003);
      results saved by step id; the reconciliation skips member results saved before the group ended; per-step activity.
- [x] Session: one `CockpitAgentAttempt` per task (`makeAttempt`); progress, fix cycles, gate calls and surviving processes routed by
      step; `CockpitGroupAudit`: one "before" picture for the group and the "after" picture when every member has ended or given up,
      members held to `ChangeRule.group` whatever Fix bugs says (REQ-005).
- [x] Views: the "Parallel steps" guardrail, controls and approval summaries; group bar, chip and "Run on its own" on the step card;
      "Start from" offers only a group's first member; run header, flight path, flight strip, run list and failure banners show every
      running member.
- [x] Tests: Go workflow (`group_test.go`), hosted `CockpitParallelStepsHostTests` (12) and
      `CockpitRuntimeIntegrationHostTests/testGroupMembersRunTogetherThroughThePackagedRuntime` (added to
      `cockpit-runtime-integration-tests.sh`); docs, build, lint, suites.
- [x] PR, merge, release with 7.12.1, statuses.

## Review (Phase 5)

- Version 7.13.0 (minor). Clean Debug build: 0 warnings (`build-warnings.sh` with the app and package logs). `architecture-lint.sh`
  passes, SwiftLint 49 of baseline 49.
- Go: `go vet`, `gofmt -l` clean, `go test -count=1 .` passes; with groups switched off five group tests fail (red check).
- Hosted: the 12 new tests, every Cockpit test of `EditorHostTests` (16), `CockpitManagedRunHostTests` (22) and the runtime
  integration suite (2 tests, 85 s) pass; `swift test` 157 tests; `run.sh --tier pure` 9 suites.
- The end-to-end test drives the packaged runtime and `CockpitExecution`: the two members overlap, the quick one ends first and its
  result is still second, the next step starts after both, each member gets only the results from before the group, and the run's
  time is under 3 s for members of 2 s and 1.2 s.
- Not checked in the app by hand: the plan screen (switch, group bar, "Run on its own", "Start from"), the run screen with two
  members, the two reviews of a managed run with real agents, and an app restart in the middle of a group.
- Delivered 2026-11-27: PR #458 merged (20624bec); v7.13.0 released from origin/main (also carries 7.12.1, BUG-132): notarized,
  stapled, `spctl` accepted, Latest; copy in `build/MarkView-7.13.0.dmg`. Not installed. Feature status in-review. PR #457's
  `hosted-tests (3)` failed on `testPrototypeAuditInHeadlessChrome` (headless Chrome, unrelated); the rerun passed, BUG-132 done.
- 7.13.1 (PR #459, cd49f263): #458's `+` chains with ternaries/closures did not type-check on CI's Xcode 26.6 (main red: build,
  hosted-build, cockpit, backdrop); rewritten in typed steps, texts unchanged; on #459 hosted-build, cockpit, backdrop and every
  hosted shard pass. Released as v7.13.1.

## Phase 6: the rest of the call sites (2026-11-27)

The goal's check asked for every call site, not only the ones Phases 1-5 changed. Counted on 9477785d with grep:
51 `AIOperation` construction sites in 36 files (some are wrappers that many actions share: `FeatureAssistant.run(key)`,
`ArchitectureStore.xrayCall`, `DiagramAI.generate`), 13 `sendToAssistant` prompts into agent sessions (every one passes a
`ParallelWork` shape since Phase 1), 4 `ParallelWork.ask` calls, the Cockpit's own prompts (`parallelWork?.mechanism` in
`CockpitSession` and `CockpitPlan`). Each action that makes more than one call was read along its path and put in one class:

| Class | Actions |
|---|---|
| Already side by side before Phase 6 | Translate (sections), Book PDF (passages, paragraphs), X-Ray scenario traces, new-feature attachments (`SideBySide.map`, 3); Research map inquiries, report diagrams and translation batches (task groups, 3), Insight sections (5), codebase audit documents (3); Cockpit groups of read-only steps and a managed run's two reviews (Phase 5) |
| Made side by side in Phase 6 (PR #460, 7.14.0) | X-Ray book parts; apply settlements (requirements + overview in one window of 4); code explainer rating beside its keyword search; audit document beside its diagram; Book PDF title and labels beside the chapters; prototype files of a cut-off answer |
| Kept in order: the next call reads the last one's answer | X-Ray Analyze steps (scan, describe, link, rate), QA reviews (deduplication and numbering), Insight "Explore all" (one current node, levels), "Decide all" (chunks re-read the feature, one run key), the parts of one prototype file, a chapter's shortening after its translation (renderer DOM) |
| Kept in order: shared state | UI Studio screens (the saved-scenario list needs unique names) |
| One call per action | the rest (code question, selection action, change review, deployments ask, GitHub explain failure per run, PR review, finding, link, describe, ...) |

Per CLI (probes recorded in Phase 2 above):
- Claude Code: one-shot runs with a readable folder get the `Agent` tool; prompts into sessions ask for subagents, and for a list
  "use a workflow".
- Codex: one-shot runs pass `-c agents.enabled=false` because an `--ephemeral` exec cannot start a child ("no rollout"); the exec
  already reads files as parallel tool calls. Sessions are told to start subagents with a direct request (Codex starts them only then).
- Antigravity: `-p` already starts subagents with `invoke_subagent` (probe); sessions get its mechanism sentence.
- Copilot CLI: skipped as Boris asked ("skip copilot agent but not markview copilot"); its one-shot tools leave out the agent tools.
- MarkView's Cockpit ("Copilot Cockpit"): plain and managed plans delegate marked steps (DEC-038, on by default) and run groups of
  read-only steps together (Phase 5); `Copilot Cockpit Checks` on main passed for cd49f263.

Open, for Boris:
- X-Ray Analyze: the book stage could overlap naming, but both rewrite the whole snapshot and its ratings, so it needs a merge
  design and would run up to about 8 assistant processes at once.
- New feature intake: the request's fact extraction could run beside the attachments', but the attachments then lose the request's
  facts as context (a change of what they are asked).

## Review (Phase 6)

- Version 7.14.0 (minor). Six hosted tests hold the calls until they are in flight together; each fails on `origin/main`'s file
  restored with `git show` (peak 1 or 2 where 2 or 3 is expected) and passes on the new one: `testXRayBookPartsAreDescribedSideBySide`,
  `testApplyingASettlementRewritesRequirementsAndOverviewSideBySide`, `testCodeRatingRunsBesideItsKeywordSearch`,
  `testAuditDocumentAndItsDiagramAreWrittenSideBySide`, `testBookExportTranslatesTheTitleAndLabelsWhileTheChaptersAreRewritten`,
  the shell-file peak in `PrototypeDeadlineHostTests`.
- Every hosted test of the touched test files (26 + 19 + 5 + 2, 0 failures), `prototype-deadline-tests`, `--tier pure` (9 suites),
  `architecture-lint`, SwiftLint 49/49, a clean Debug build with 0 warnings, unused imports (baseline 1 lower: `PrototypeAI.swift`).
- PR #460 merged (9477785d); v7.14.0 released from origin/main (2026-11-27): notarized, stapled, `spctl` accepted, Latest; copy in
  `build/MarkView-7.14.0.dmg`. Not installed, not checked by hand in the app with a real assistant.

## Phase 7: a per-site audit and the limits it found (2026-11-27)

Three read-only agents put every call site in a row (site, the button behind it, calls per action, readable folder, verdict,
file:line evidence): 44 rows for X-Ray/Book/Workspace, 82 for Lifecycle/Insight/Research/QA/Prototype, 15 one-shot rows for UI
Studio/Cockpit/GitHub/Deployments/ProjectOps and every prompt into a session (11 `sendToAssistant` starts, 4 `ParallelWork.ask`,
the Cockpit step prompt, 7 other paths). Findings beyond Phase 6:
- Unbounded: X-Ray zoom importance rating starts one call per drawn container with no limit (`XRayFilterStore.swift:126-149`);
  files dropped or chosen on the Sources panel start one fact extraction each (`FeaturePanelSourceViews.swift:103`).
- Sequential although independent: Book PDF chapters (`BookPDFExportModel.swift:101-109`; each chapter already runs 3 at a time).
- Gap: `markview_agent_send` adds the parallel-work sentence only with `goal: true` (`ControlToolRunner+Agents.swift:154-161`).
- Codex probe (0.172, 2026-11-27): a non-ephemeral `exec` starts subagents that run at the same time (children 45.7-56.0 s and
  49.5-67.2 s); `codex delete --force <parent>` removes the parent and its children (files and state rows); `resume --last` skips
  exec sessions unless `--include-non-interactive`. Needs Boris: one-shot runs would write a session for the run's length.

Plan (one PR, 7.15.0):
- [x] `SideBySide.Slots` (MarkViewCore): one limit shared by runs that start at different times, waiting in order, a cancelled
      waiter leaves without a slot; package tests.
- [x] X-Ray zoom rating through the store's slots (`CLICompletion.sideBySide`); hosted test red on the old file.
- [x] Fact extraction through the feature assistant's slots, so the Sources panel and attachments share 3; hosted test red on old.
- [x] Book PDF chapters side by side, every passage call through one export's slots (3 in all); hosted test red on old.
- [x] `markview_agent_send` `work: parts|items` appends the agent's parallel-work sentence to a task prompt.
- [x] Bump, build, lints, tests, PR, merge, release; then ask Boris the open decisions.
- [x] The per-site tables are in `docs/architecture/assistant-call-sites.md`.

## Review (Phase 7)

- Version 7.15.0 (minor). `Slots` runs on `OSAllocatedUnfairLock`: the first version cancelled a waiter through an unowned `Task`,
  which the `unowned-task` lint refuses. Package: 159 tests, the two `Slots` tests six times in a row.
- Red on the old behavior, green now: `testZoomRatingsShareTheStoreSlots` (old peak 8), `testSourcesAddedTogetherShareTheFactSlots`
  (old peak 5), `testBookExportRewritesShortChaptersSideBySide` (chapters one at a time: peak 1); new
  `testAgentSendAsksForParallelWorkOnlyForATaskOrAGoal`. Every hosted test of the touched files plus `XRayContentHostTests`,
  `ControlToolRunnerTests`, `RemoteBrowserHostTests`: 41, 0 failures; `remote-browser-tests`, `--tier pure` (9), `architecture-lint`,
  SwiftLint 49/49, clean build 0 warnings, unused imports at baseline. Not run: `book-pdf-live` (real assistant).
- PR #461 merged (c3e69c69). 7.14.0's CI: PR #460 `hosted-tests (1)` (`UIStudioSessionHostTests.testSession`, 181 s, "SIM-05") and
  `(3)` (`testRealFeatureFlowGitHubCheckoutWithLocalFixture`, "Every blocked fixture process must end") failed and both pass here
  (136 s and 1 s); main's `build` timed out in the unused-import analyzer on `ArchitectureStore.swift` (300 s limit; 87 s here, the
  same before #460, about 298 s on the PR's runner).
- Released https://github.com/t-boris/MarkView/releases/tag/v7.15.0 (Latest, notarized, `spctl` accepted, `codesign` ok, version
  7.15.0); DMG `build/MarkView-7.15.0.dmg` (sha256 633af917...). Not installed; not checked by hand in the app (zooming with the
  Importance overlay, adding several sources at once, a book export with short chapters).

Kept in order, with the evidence the agents found: UI Studio refill batches (the next batch's prompt is built from the seed the
last one wrote, `UIStudioEnvironmentMapper.swift:819`, `:836`), "Fix problems" (each fix reloads the page, `UIStudioRepairing.swift:141`),
project-operations discovery (the web call is built from the first answer's unknowns, `ProjectOperationDiscoveryService.swift:76-83`),
Decide all (`FeatureAI.swift:1302-1327`), QA reviews (`QARunModel.swift:535`, `:556`), Explore all levels (`InsightSession.swift:351`),
intake request facts (accepted facts reach the attachments' context, `FeatureIngest.swift:110-113`), prototype thin-screen repairs
(each prompt holds the site with the previous repair, `PrototypeAI.swift:901`).

## Phase 8: Boris's answers to the open decisions (2026-11-27)

Boris: Codex one-shot calls start subagents and the session is deleted afterwards; UI Studio screens, QA run branches (web and API
apps), the X-Ray Analyze book stage and Insight "Explore all" siblings run side by side; the data-dependent sites stay in order.
One PR per change, one release at the end (memory: one final release for the batch).

- [x] A. Codex one-shot subagents (`feat/codex-one-shot-subagents`, PR #462 merged 04b306e1, 7.16.0). With a readable folder: no `--ephemeral`, no
      `agents.enabled=false`, the instructions ask for subagents where parts are independent. The run reports Codex's
      `thread.started` id (`CompletionSink.onSession`, only when `CompletionLaunch.keepsSession`); a marker file
      (`Application Support/MarkView/assistant-sessions/`, tool + id, our pid) lives until `codex delete --force <id>` succeeds or the
      rollout is gone; the delete runs after every end (answer, error, timeout, cancel) in an awaited detached task; markers of dead
      processes are swept at launch. The AI panel's Codex activity and answered-model readers skip `source: exec` rollouts. Fixture:
      `assistant-cli-timeout.py` emits `thread.started` and records `delete`; tests for answer, cancel, timeout, no folder, the sweep.
      Live (real codex 0.172, the app's own command line): three independent modules, 30 s, four `collab_tool_call` (`wait`)
      items in the stream, the session stored before `KeptSessions.delete` and gone after; through `CLICompletion.run` two runs
      (8 s and 29 s) left no rollout and an empty note folder.
- [x] B. UI Studio background screens: requests side by side, saves in order (PR #464 merged afca9072, 7.17.0). The source check
      stays right before the write against the request-start snapshot, so an answer that waited for earlier screens is still
      refused if its files changed (a review finding, red with the check at answer time). DEC-014 / REQ-021 reworded through the
      MarkView tools (criterion 3 left unticked: not seen in the app).
- [x] C. QA run branches side by side for web and API apps. Boris (2026-11-27): one at a time for native (launch and attach) and
      for a scenario with a baseline or selected branches with a state or data condition; one Stop gives one "QA interrupted" bug
      per run naming the interrupted branches; `QAFinding.branch` (optional) in the same PR so a bug links the right video.
      PR #468 merged 3b34a641, 7.21.0. Review round: feed lines carry the branch label (the player tile's) while branches run
      side by side, and the `noBaseline` warning says the branches share the app's data. Found on main and filed, not fixed:
      BUG-133 (a stopped run drafts its "QA interrupted" bug, but `QABugFiler.file` refuses it in the cancelled task). REQ-005 /
      DEC-010 reworded through the MarkView tools; REQ-005's interrupted criterion is unticked until BUG-133 is fixed.
- [x] D. X-Ray Analyze: the book stage beside naming, each stage applying its own fields to the live snapshot; one
      `SideBySide.Slots(limit: 4)` per Analyze (today's peak) instead of 8. PR #466 merged 14fd6d2e, 7.19.0; two hosted tests
      (both landing orders) red on the old store; the Book's counts kept in `bookProgress` until step 4.
- [x] F. `/goal` for every agent (Boris, 2026-11-27, asked after the parallel work): PR #467 merged feaed9ca, 7.20.0. Checked
      on the installed CLIs: Codex 0.172 `/goal` (4000-character objective, its TUI moves a longer one to `goal-objective.md`),
      Antigravity 1.5.18 `/goal` (seen in its command list in a hidden terminal, no Enter pressed), Copilot 1.0.114 `/autopilot`.
      Bug fixes and baskets now go as a goal to all four; Antigravity's feature and agent_send goals too; Cline keeps the plain
      request. Not run live with a real bug.
- [x] G. The CI failure of main at 7.15.0 (`testSlotsAreFreedOnErrorsAndCancelledWaitersLeave`, sleeps outlasted on the runner):
      PR #463 merged 893cdffa, test-only; the Slots tests hold their runs on gates.
- [x] E. Insight "Explore all": siblings side by side, 3 node pipelines at once across depths; Boris (2026-11-27): sections stay
      at 5 per node (up to 15 processes). PR #465 merged 2aee9349, 7.18.0: one `runPipeline` (five copies and the uncalled
      `retryCurrent` deleted), own breadcrumbs per page, ready-only snapshots, and `cancel()` now stops the walk (it went on after
      the tab closed: a bug found while reading). Not tested: the 50 MB eviction guard (needs >50 MB of buffers).
- [x] Release once after the last PR: v7.21.0 (https://github.com/t-boris/MarkView/releases/tag/v7.21.0, Latest, notarized, DMG
      sha256 5cd23acd…, copy in build/); records, lessons, memory; report with the PR links.

### Review (Phase 8)

- Delivered: #462 (7.16.0), #463 (tests), #464 (7.17.0), #465 (7.18.0), #466 (7.19.0), #467 (7.20.0), #468 (7.21.0); one release.
- Built by four agents in parallel worktrees from design notes; each change was reviewed before its PR, and two came back:
  UI Studio's source check had moved to answer time (an answer that waits behind earlier screens could save stale sources), and
  QA's interleaved feed lines named no branch. Both fixed with a red test before merging.
- Not checked in the real app: every side-by-side site, the Codex subagents through a button, the goal commands with a real bug.

# BUG-135: X-Ray code analysis takes 5-10 minutes (2026-11-27)

Boris: "code in X-Ray became much slower". Evidence (ai-calls.jsonl, MarkView project, Codex gpt-6-luna): 31 of 45 analyses today
needed a second full call; the answer swings between 35-39 components / ~100 paths (~100 s) and 75-87 components / 485-640 paths
(200-320 s); the first 7.21.0 call read 1.3M input tokens (Codex subagents, 7.16.0). Boris chose all three fixes (2026-11-27).
Branch `fix/bug-135-xray-code-analysis-speed`, worktree `MarkView-xray-speed`.

- [x] 1. Fix locally first: every attempt's answer drops unknown paths (a glob becomes its existing directory) and grounds its
      citations (`groundEvidence`) before `validateModel`; the model is asked again only for what is left, and the repair prompt
      carries the locally fixed model. The BUG-046 fallback after the last rejection is deleted (it is now every attempt's step).
- [x] 2. Directories instead of file lists in `CodeArchitecture.prompt`: a component owns the directories of its code and lists a
      file only where a directory is shared.
- [x] 3. `subagents: false` on X-Ray's code-architecture and code-sequence requests: Codex back to `--ephemeral` with agents off
      and no subagent instruction; Claude without `Agent`. Antigravity has no verified switch (left as is).
- [x] Tests through `ArchitectureStore.analyzeCode` with the test runner: one call when only paths/citations are wrong; one
      repair naming only the remaining problem; both X-Ray requests carry `subagents == false`; provider launch for `false`.
      Done: `testCodeAnalysisFixesPathsAndCitationsWithoutAskingAgain`, `testCodeAnalysisAsksAgainOnlyForWhatIsLeft`,
      `testAOneShotRunAskedForNoSubagentsReadsTheFolderItself`; all three fail with the old lines put back (2 calls / no model,
      the repair also names the path and the citation, `Read,Grep,Glob,Agent` and a kept Codex session).
- [x] Live: one real code analysis of MarkView with Codex on the app's path, time and tokens against today's numbers.
      Done twice (`tools/tests/xray-code-live.sh codex gpt-6-luna`): 116 s, 110k in / 6.1k out, 1 call, 50 components / 107
      paths; 103 s, 233k in / 5.2k out, 1 call, 38 components / 85 paths. Before: 200-320 s and a second call in 31 of 45.
- [x] Version bump (patch) 7.21.1, PR #469 merged (f8a7fe8b).
- [x] Released together with BUG-133: v7.21.2 (Latest, notarized). Not installed: install only when Boris says.

# BUG-133: a stopped QA run never files its "QA interrupted" bug (2026-11-27)

Branch `fix/bug-133-stopped-qa-run-files-its-bug`, worktree `MarkView-qa-stop-filing`.

- [x] The run's finish (save, file bugs) runs in a task of its own that Stop's cancellation does not reach (`QARunModel.start`).
- [x] A project change during a run (`releaseSessions`) files nothing on purpose (the window's filer would file into the new
      project) and says so in the notice.
- [x] Tests: `testQAStopWithBranchesInFlight` now checks the bug is written and named in the notice;
      `testQAProjectChangeDuringARunFilesNoBugs`; both fail on the old code ("Filing was cancelled.").
- [x] Version 7.21.2, PR #470 merged (13955c32), one release v7.21.2 for BUG-135 + BUG-133; REQ-005's interrupted criterion
      ticked through the tools. Not installed, not checked by hand in the app.

# BUG-131, BUG-136, BUG-134: the bugs left in backlog, and Antigravity's models (2026-11-27)

Boris: "why did you leave 2 bugs in backlog?" (BUG-131, BUG-134) and "why does Antigravity not have all models?" (BUG-136).
One release at the end (7.21.4 or later).

- [x] BUG-131: the feature loader leaves out a file a source names as its `file` (the attached copy `SRC-nnn-<name>.md`); the
      ingest test attaches Markdown now and reads the feature again; red on the old loader (8 sources for 4 files). PR #471
      merged (158b065d, 7.21.3).
- [x] BUG-136: `AssistantProvider.modelListing` (ACP over ACP, Antigravity `agy --log-file /dev/null models`), the cache renamed
      `AssistantModelCache`; menus fetch when none is kept, Settings refreshes. Test with a fake agy; red on the fixed list.
      PR #473 merged (c84bda40, 7.21.4).
- [x] BUG-134: the "missing" windows were closed (Boris confirmed); the closed window stayed in `AgentToolServer`, so
      `markview_windows` listed it and `markview_open_project` said "already open". Fix: `BrowserHost.close()` unregisters
      it; hosted test `testAClosedWindowLeavesTheWindowList`. Record rewritten through the tools. Branch
      `fix/bug-134-closed-window-leaves-agent-list`. Filed beside it: BUG-137 (closing a window leaves its agents running:
      stop or ask is Boris's decision) and BUG-138 (a closed window's workspace stays in memory). PR #474 merged (1b8188d3, 7.21.5).
- [x] BUG-137 (Boris chose "ask"): a window with running assistants asks "Stop the running agents and close this window?"
      ("Keep working" / "Stop agents and close"); a window with only shells closes as before; `WindowComposition.close()` ends
      every terminal (`AITerminalsController.stopAll()`, the folder's saved AI terminals stay). Hosted test with a stand-in
      `claude` that records its pid. PR #475 merged (1dfe9aff, 7.21.6).
- [x] BUG-138, step 1, PR #476 merged (05feaa7a, 7.21.7): `FeatureFlowCoordinator.tabs` weak (a loop through the window), the Settings window lets go of
      its workspace when it closes, the window-opening action captures the action only. Hosted test (red with the strong hold).
      Still open (Boris: release first): in the real app SwiftUI keeps a closed window and its `WorkspaceManager` (focused
      values, menu items, a captured view: app probe `close`/`fds` steps and `leaks --traceTree`), so `.dde/state.db` stays open.
- [x] BUG-139: `openFolder` returns its setup task (true when the folder opened); the restore waits for it, so a setup stopped
      by a close or another folder ends the restore, and the completion callback is gone. Hosted test; the same scenario fails
      on main without the fix. PR #477 merged (23038a8e, 7.21.8).
- [x] CI flake found on PR #476 and #477: `run-hosted-pair.sh` ran two hosted parts at once, and both app hosts share
      `UserDefaults.standard` and the CPU. X-Ray tests in `qa-editor-0` turned `gitHubEnabled` off under
      `testRealFeatureFlowGitHubCheckoutWithLocalFixture` (`qa-editor-1`; its 49 tests in order pass locally); `testPageEvidence`'s
      request timings failed beside `qa-general-0` (3/3 locally). Boris first chose "own preferences per process"; a local check
      showed that a temporary `CFFIXED_USER_HOME` does not move the host's preferences (cfprefsd writes the real
      `~/Library/Preferences/com.markview.tests.apphost.plist`), so I asked again and he chose "pairs in sequence": PR #478 merged
      (7255a860), CI only: the lanes run every part one after another and the pair script is gone.
- [x] One release: v7.21.8 published 2026-11-27 from origin/main 23038a8e (Latest, signed, notarized, `spctl` accepts the DMG,
      app version 7.21.8), https://github.com/t-boris/MarkView/releases/tag/v7.21.8; copy at `build/MarkView-7.21.8.dmg`.
      It carries 7.21.3-7.21.8 (BUG-131, 136, 134, 137, 138 step 1, 139). Not installed: install only when Boris says.
- [x] Statuses: BUG-131, 134, 136, 137, 139 in-review; BUG-138 in-progress (step 1 merged); no bug in backlog. Worktrees removed.
- [x] BUG-138, step 2, PR #479 merged (28218475, 7.21.9): `WorkspaceWindow` kept its NSWindow in a strong `@State`, which lives in
      the window's own view graph, so window, graph and `WorkspaceManager` held one another; the view keeps a `WeakWindowRef`.
      The SwiftUI holders `leaks --traceTree` listed (focused values, menu items) were parts of that graph. App probe, same
      script: main 7.21.8 keeps 2 windows / 2 workspaces / 4 open files of the closed project, 7.21.9 keeps 1 / 1 / 0. New
      hosted test `testAClosedWorkspaceWindowLetsGoOfItsView` (real `ContentView`; red on 7.21.8's view). The app probe refuses a
      copy with the installed app's bundle id (one did restore Boris's broker-fabric window and wrote two settings; restored
      with his approval). BUG-138 in-review.
- [x] Release v7.21.9 published 2026-11-27 from origin/main 28218475 (Latest, notarized, codesign ok, `spctl` accepts the DMG,
      app version 7.21.9), https://github.com/t-boris/MarkView/releases/tag/v7.21.9; copy at `build/MarkView-7.21.9.dmg`;
      `Build & Release` of the merge commit passed. Not installed.
- [x] The new test failed on the macOS 26 CI runner three times (PR #479, main, PR #480; macOS 27.2 here passes it in every
      variant, and it fails on 7.21.8's view). Boris chose, after the second failure, "guard the test, one run" (PR #480:
      window out of the key focus, event queue taken; still failed), then "expected failure plus diagnostics": PR #481 merged
      (4a9ae254, test only) makes it an expected failure below macOS 27 and logs the closed window's direct holders from
      `leaks --traceTree`. Its CI: lane 4 green; the holders on 26 are the window's views, an autorelease pool, task frames, no
      MarkView code. Open: whether the real app on macOS 26 frees a closed window (recorded in BUG-138). Lane 0 of the same run
      failed on `BrowserFrameHostTests.testQAOffscreenWebWindows` (requestAnimationFrame in an offscreen web window), not touched.
- [x] Boris asked to move every task to done (2026-11-28): MarkView refused the AI for BUG-131/133/135/138/139 (a failed check
      on each PR: the CI-pair race, and #479's test); Boris chose to set them in the MarkView window himself. Now no bug or
      feature is in-review.
- [x] Installed 7.21.9 at Boris's request (2026-11-28, detached script: quit, bundle swapped by rename, relaunch); 7.21.0 kept as
      a backup in the session scratchpad.

## BUG-140: Antigravity refuses runs with an effort on a chosen model (2026-11-30)

Boris's screenshot (broker-fabric, "Process answers"): `--effort is not supported for model "gemini-pro-orchestrator-neon"`.

- [x] Cause, checked on agy 1.5.20: `--effort` works only with agy's default model or a family name; every id `agy models` lists
      carries its effort (another one "conflicts") or has none (Orchestrator). Predates BUG-136 (the old list had `-medium` ids).
- [x] Boris chose: the operation's effort on the chosen model (listed sibling at that effort, else the model as chosen; Default
      keeps `--effort`). `AntigravityProvider.modelAndEffort`, hosted test (fails on the old launch code), real agy runs of the
      new argument shape end SUCCESS. PR #482 merged (bea4abc4), 7.21.10.
- [x] Release v7.21.10 published 2026-11-30 (Latest, notarized, spctl accepted, codesign ok; copy in build/); PR #482 checks all
      green, `Build & Release` of bea4abc4 green. BUG-140 in-review: not run in the installed app (7.21.9 is installed).
- Not covered: agy's own default set to an Orchestrator model would still refuse a Default run with an effort.

## BUG-141: a bug discussion re-checks and rewrites the report instead of negotiating (2026-12-02)

Goal from Boris: the discussion a new bug opens in the Tasks panel has to be a negotiation before the bug starts: the assistant
answers what he says and asks the questions that matter; today every message seems to process the bug again.

- [x] Cause (code, and vivaa-platform BUG-740 in `ai-calls.jsonl`): a discussion message runs `BugValidity.Entry.discuss`: the
      validity check against main (git archive + a call, 50-61 s), the reply (37-48 s), then the full rewrite of the report
      (37-54 s): 11 Codex calls and about 2.7 M input tokens for three messages. The reply prompt asks for a recheck against the
      code and gets the validity note, so each reply repeats the verification; nothing tracks what is agreed, and the reply's
      questions are not question cards. An answer to a card runs the check and the rewrite with no reply. The discussion box
      stays open while Investigate rewrites the report; Fix with AI started 18 s before the third reply was written, and the
      rewrite ran on the report Antigravity was fixing. "Confirm handoff" needs the literal status "open".
- [x] Boris chose (2026-12-02): one conversation turn per message or answer; Fix with AI blocked until the reply is in.
- [x] `discussBug`/`answerBug`: record the message or answer in the Discussion, then one call `discuss:bug:<key>` (reply, agreed,
      settled, questions, ready_to_fix). No validity check, no rewrite; `BugValidity.Entry.discuss`/`.answer` and the old reply
      prompt are removed. Investigate keeps the check and the rewrite.
- [x] Report: an `Agreed` section the turn replaces (Investigate's rewrite keeps it); the asked questions close the assistant's
      entry; answers are entries of the Discussion (no new Clarifications entries).
- [x] Panel: "Answering…" during a turn; the open question cards follow the discussion; inputs, Fix with AI and Confirm handoff
      wait while a turn or Investigate runs; Confirm handoff for every status a hand-off can start from.
- [x] `fixBugWithAI` (button, Confirm handoff, `markview_flow_fix_bug`) and the bug basket refuse a bug the assistant is still
      answering in or investigating.
- [x] bug-validity-check-before-analysis: DEC-005 (accepted, Boris's choice) and REQ-001 narrowed to Investigate, written through
      MarkView.
- [x] Hosted tests through the app's path (`AIAssistantRunner` test runner): one call per message and per answer, no validity or
      analysis call, the report's sections, questions and ready flag; the hand-off refused while a turn is in flight. Both fail
      on the old pipeline (an extra `bug:` call, a rewritten Summary) and without the guard.
- [x] Real Codex (gpt-6.2-sol, low) through the app's path on BUG-740's conversation, vivaa at `ca86f730d` (the commit the
      original talk saw; main already holds the fix and the report a later Clarifications with "100 MB", which made the first
      run answer from them): three runs, each one call of 12-21 s and about 23 k input tokens (was about 0.85 M). Replies
      answered without re-verifying; the rejected 50 MB stayed an open question; "anything else?" got a new edge case.
- [x] Debug build, `run.sh --tier pure` (9 passed; `--changed` maps these files only to a gui suite), architecture lint,
      SwiftLint 49/49; 7.22.0; PR #483 merged (46466f31).
- [x] Release v7.22.0 published 2026-12-02 (Latest, notarized, spctl accepted, codesign ok; copy in build/); `Build & Release`
      of 46466f31 green; PR #483 CI all green (read after the release).
- [x] Real app, invisibly (app-probe, Debug build of 21a3e3c2, BUG-740's state after the turn as a fixture, Claude Code default
      model): choosing "100 МБ" on a card made one call (`discuss:bug:BUG-740`, 11 s, about 10 k input tokens); while it ran Fix
      with AI and Investigate were disabled and Stop was shown; the reply accepted the limit, named its assumptions, kept BQ-2/BQ-3
      open and did not re-verify; the panel scrolled to the reply with the open cards under it; Agreed gained the 100 MB point and
      Clarifications the answer. No crash report.
- [ ] BUG-141 stays in-review until Boris installs 7.22.0 (7.21.9 runs). Seen in the probe and not changed (it was so before
      7.22.0): the discussion shows its entry headings as raw `### Name · date` text; a fix needs Boris's approval.

Review (2026-11-27):
- CI: the unused-import step now takes about a minute (55 s on PR #474) instead of timing out at 35 minutes.
- BUG-138 step 1 left the real app's holder; step 2 (7.21.9) found it: the view's own strong `@State` window. Closed windows and
  their project files are freed in the app probe. Seen on the way, not changed: a window closed before its session `attach`
  task starts is still taken by `attach` (and can come back to the front); no way to close that fast in the app.
- I pushed PR #477 without reading PR #476's failed CI first (lesson added); the failure is the shared-preferences race of a
  CI pair, not the change.
- Not hand-checked in the installed app: the close question of BUG-137, Antigravity's model menu, a closed window's memory, a
  relaunch that closes a window while it restores, New Project's specification view after the change.

# BUG-130: a whole Cockpit run stops at a discovery QA step (2026-11-26)

Boris asked for items 1, 2a and 3 of the analysis of run CF9C64A9 (vivaa-platform) in one PR. Cause chain: the QA runner's snapshot
does not list a React row that opens with a mouse click (`<tr onClick>`), so the branch ends blocked/elementNotFound; the workflow
pauses on every failed step (the planner is told only a prerequisite pauses); the pause shows the agent's long report and no filed bugs.
Branch `fix/bug-130-cockpit-continues-past-failed-steps` (worktree `../MarkView-bug-130`), minor bump (new behaviour), release.

## Plan

- [x] 1. Snapshot (`BrowserAgentExecutor.Scripts.snapshot`): list the outermost visible pointer-cursor element that is not a control,
      not inside one and not a label, as `clickable`; clicking it by ref works. Page evidence (`QAPageEvidence`): a `mouseOnly` tally
      (pointer cursor, no control role, not focusable) in the summary, `isClean`, the parser, the decoder and the review's "nothing flagged".
- [x] 2a. Workflow (`workflow.go`, behind `GetVersion`): a failed step that is not a prerequisite is recorded and the run goes on; a
      prerequisite still pauses (recovery unchanged). `CockpitRun.completeCurrent` mirrors it; a finished run with failed steps says so
      (phase "Finished with failures", the outcome banner, the list, the notification); a step failure while the run goes on is notified.
      Planner prompt and step prompt say what a failed non-prerequisite means. Managed runs are unchanged (their steps are prerequisites).
- [x] 3. `CockpitQAAttempt`: the step detail starts with the QA result; a failed QA names branch, node, block reason and reason, the
      bugs QA filed (new `QARunModel.filedBugIDs`) go into the step's progress.bugs and the needed input.
- [x] Tests: Go workflow tests (continue, prerequisite still pauses), hosted tests (record, phase, notice, QA text, snapshot pointer
      row, page evidence), runtime integration, pure tier, lints. Decision record for 2a (Boris's choice).

## Review (2026-11-26)

- PR #451 merged as e4db7aaa, version 7.8.0, released as https://github.com/t-boris/MarkView/releases/tag/v7.8.0 (Latest; signed,
  notarized, `spctl` accepted; Build & Release of the merge commit green). DMG also in `build/MarkView-7.8.0.dmg`. Not installed.
  DEC-029 (accepted) records 2a.
- Verified locally: Go `go test ./...` (red first on the old workflow); 5 new hosted tests (the snapshot and evidence tests red on the old
  scripts); all 81 Cockpit/QA/Browser hosted tests; `cockpit-runtime-integration-tests` with a new BUG-130 block through the packaged
  worker; `qa-web-fault-tests`; `remote-browser-tests`; Debug build; pure tier (9/9); architecture lint; SwiftLint 49 = baseline.
- Not run: `qa-native-tests` (live). Not checked by hand: a real Cockpit run in vivaa that goes past a failed QA step, and the QA runner
  clicking the real Vendor applications row (item 4, the vivaa row fix itself, was not part of this PR).
- BUG-130 was set `done` by MarkView 5 s after it was filed, from PR #436 (an older `bug-130` branch); only Boris can reopen it.

# BUG-129: Cockpit stops at recoverable CI blockers (2026-11-25)

Goal from Boris: reproduce, find the root cause, fix and verify BUG-129. BQ-1 answered: the plan was launched directly in Cockpit
(BQ-2 exact message and BQ-3 saved plan stay open). Answers of 2026-11-25 (binding): (1) recovery of the CI step is deterministic:
`parse` attaches it to a prerequisite that checks CI; (2) when repair needs source changes and Fix bugs is off, ask specifically
(warning before approval, a precise "input needed" text on the pause), the controls stay the person's; (3) both paths (direct plan and
managed Build -> Cockpit run) in one release. One PR (one finding, two paths), patch bump, release.
Branch `fix/bug-129-cockpit-ci-recovery` (worktree `../MarkView-bug-129`).

## Root cause (static; no real run available)
- Direct plan: recovery is optional in the planner prompt; `CockpitPlanning.parse` attaches it only when the model supplied one, so
  the first failed CI attempt pauses the run (`CockpitRun.completeCurrent`). With Fix bugs off (the default) the step prompt tells the
  agent not to change source and the audit fails any edit, so the agent can only report "cannot pass CI".
- Managed run: `CockpitManagedRun.compose` adds the "CI is green" step as a verification (DEC-036: no source edits) without recovery,
  while the default CI instruction says "fix failures".

## Plan
- [x] Red tests first (hosted): CI prerequisite without recovery gets one on parse (Fix bugs on); none when off; failed CI gate with
      Fix bugs off pauses with a specific input text; managed `.checks` step has bounded recovery; a recovery attempt may change source.
- [x] Direct path: `CockpitStep.verifiesCI`, default CI-repair recovery, planner prompt, approval advisory, specific pause text.
- [x] Managed path: recovery on the `.checks` step, writable recovery attempt, step brief and instruction no longer contradict, DEC-037.
- [x] Verify: Debug build, hosted Cockpit tests, Go workflow tests, pure tier, architecture lint, SwiftLint ratchet.
- [x] PR, merge, release, install on request; add Boris's answers to BUG-129 `## Clarifications`.

# Source-grounded process graphs in X-Ray (2026-11-25)

Branch `feat/xray-process-graph`, based on `93df066b`, submitted through the contributor fork.

- [x] Add a validated process model with forks, joins, conditional paths, explicit returns and nested groups.
- [x] Compile the core model and run 10 standalone Swift behavior checks; add 16 package test cases.
- [x] Generate and persist source-grounded scenarios through the existing X-Ray assistant boundary.
- [x] Read bounded source excerpts off the main thread and keep source explanations paired with the selected block.
- [x] Add the Process view with orthogonal routing, separate return corridors, drill-down, zoom and pan.
- [x] Verify the shipping web editor with 41 interaction checks over a 74-block, three-level fixture.
- [x] Run 130 layout checks, the pure suites, changed-source checks, editor type checking and architecture lint.
- [x] Add a hosted WebKit regression using the same native graph projection and web checks.
- [x] Run full application compilation and XCTest on a runner with Xcode; keep the pull request as a draft until verified.

Local verification constraints: Command Line Tools is selected, full Xcode is unavailable, and `swift test` cannot import XCTest.
The core module itself compiled. Fork CI cannot start because GitHub reports an account billing issue.
The pure architecture-lint suite required system Python because the Homebrew Python expat extension cannot load.
Full app compilation and XCTest remain unverified; the installed application has not been replaced.
The upstream account has read access; a contributor cannot merge or publish an upstream release.

## Review (7.7.1)
- Red first: 3 new hosted tests failed with 13 assertion failures on a behavior-neutral stub; they pass with the fix. 33 Cockpit hosted tests,
  `cockpit-runtime-integration-tests`, pure tier 9/9, architecture lint, SwiftLint ratchet 49/49 passed. PR #450 merged as 9a49a136; release v7.7.1
  notarized and stapled (Latest); `Build & Release` and `Copilot Cockpit Checks` on 9a49a136 succeeded, `CI` was still running at the time of writing.
- Decision DEC-037 (agent-aware-implementation-runs) is `proposed`, not accepted: the managed repair may write whatever Fix bugs says.
- Not verified: a real Cockpit run against a failing GitHub PR (no affected run or repository available); the advisory banner on the plan screen
  was not looked at in the app; BQ-2/BQ-3 stay unanswered, so the cause of the reported run is inferred from the code.
- Process miss: the bug stayed in `backlog` until Boris asked (see tasks/lessons.md, 2026-11-25).

# BUG-127: welcome backdrops restart their animation on unrelated display callbacks (2026-11-25, 7.4.1)

Boris: "почини" after the main run of PR #438 failed twice in `WelcomeScreenHostTests` (aurora 0.0 %, then bugs 0 of 0).
Branch `fix/bug-127-welcome-backdrop-restarts` (worktree `../MarkView-welcome-frames`), one PR, patch bump, release.

- [x] Evidence: tree of 77ff8e8a = PR head (green there); locally aurora changes 3.6 % in 1.5 s (threshold 0.2 %), frames are
      deterministic over five rounds; posting `accessibilityDisplayOptionsDidChange` mid-measurement reproduces the CI aurora message.
- [x] Red test first: another display option and a colour space change at the same scale each rebuilt the backdrop (built 1 more times).
- [x] Fix: `BackdropHostView` records the scale and motion setting it built with and rebuilds only when one changes.
- [x] The frames checks name a rebuild during the measurement in their failure detail.
- [x] Build, lints, suites, PR, CI, merge, release 7.4.1: Debug build, architecture lint, SwiftLint 50/50, pure tier 8/8,
      welcome-screen-tests and qa-web-fault-tests, swift test 136/136; PR #439 checks 12/12 (hosted-tests (4) passed, 109 s);
      merged as f32474da; main CI 45543491759 green in all 12 jobs; release v7.4.1 notarized, Latest.

## Review (7.4.1)
- MarkView marked BUG-127 done at 03:46, before PR #439 merged, from PR #433 (`fix/bug-127-agents-panel-drag`, another
  agent's branch with no record) and PR #438 (the related feature): PRs #433-#436 used bug ids 127-130 that never got records.
- Not fixed here (separate findings): the test process keeps ~180 closed windows alive (one notification costs 0.57 s);
  after the 7.4.0 reinstall 4 of 9 windows were missing because they never entered `windowSessions.json`.

# Agent-aware implementation runs (2026-11-24, goal from Boris: implement docs/features/agent-aware-implementation-runs)

Branch `feat/agent-aware-implementation-runs` (worktree `../MarkView-agent-aware-runs`), one PR, minor version bump, release.
Binding records: Q-001 (B: recommend + override), Q-002 (C: delivery through merge and release), Q-003 (A: sequential steps,
in-step delegation), DEC-011..013, DEC-027..031, F-001..F-005 resolutions, and DEC-032 (asked 2026-11-24: risk acceptance only for
acceptance-criterion findings; project-rule findings need a verified fix). The Temporal workflow stays as it is: a managed run continues
by starting a new workflow on the same run record from the step evidence selects.

## Plan (plan issues I-1..I-7)
- [x] I-1 Launch advice in Build: `ImplementationLaunch` (Lifecycle) recommends direct or Cockpit from the plan issues and the
      checklist, with reasons and DoD/project-rule conflicts; the Definition of Done sheet offers both actions, Enter = recommended.
- [x] I-1 Feature drafts: `CockpitDraftStore` (`.dde/cockpit/drafts/<slug>.json`); the session opens, prepares, saves and switches
      drafts without touching other features' drafts or runs; a planning blocker offers an explicit direct handoff.
- [x] I-1/I-5 Managed plan builder (`CockpitManagedRun.compose`): planner writes implementation steps only; MarkView adds branch,
      tests, review, fix, re-verify, version, PR, CI, merge, release, other checklist items and a final verification (Skip omitted,
      Ask gated, Require items become success criteria).
- [x] I-2 Approval separate from Start; `CockpitAdmission` keeps at most one unfinished run per project (main-actor reservation plus
      saved runs), names the blocking run and keeps the approval; End run for a saved unfinished run (DEC-034).
- [x] I-2 Evidence-based start and continuation (DEC-027, DEC-035): `CockpitManagedRun.firstUnsupported`; implementation marked
      started only when the first step of the run begins.
- [x] I-3 Capabilities per launch profile (installed CLI, MarkView tools, full-access arguments, provider delegation) offered to the
      planner and re-checked at Start; delegation only where supported and the control allows (DEC-033); delegates reported by the step.
- [x] I-4 Delegate stop confirmation: `CockpitDelegateWatch` records the step terminal's descendant processes; a managed step does not
      run while one of an earlier attempt is alive; the run screen names them and can stop them.
- [x] I-5 Ask me gate: a scheduled Ask step pauses the run until the person approves; decline shows the blocking action; pre-launch
      warning about launch-profile permissions.
- [x] I-6 Delivery reconciliation: `CockpitDeliveryProbe` (git + gh) before each delivery step and before Start/Continue; external
      completion recorded and the duplicate skipped; uncertain state stays pending; partial delivery status on the run screen.
- [x] I-7 Review findings gate (DEC-029, DEC-032): findings reported by the review step, blocking merge and release until fixed and
      verified or accepted for that finding and revision (criteria only); re-verification on a later revision.
- [x] Pre-existing bug found by the new integration check: Retry of a failed prerequisite could never save its result
      (`completeCurrent` needs a running step, the record stayed paused) and the run ended interrupted. `CockpitExecution.retryBegan`
      moves the record back to running when the retried step's task arrives.
- [x] DEC-036 (asked 2026-11-24 after the real-agent run failed its branch step on "Fix bugs is off, but a commit was made"): in a
      managed run the steps that write or deliver the change may change source and commit; tests, review, re-verification, CI checks
      and final verification stay under the audit. `CockpitStepKind.isVerification`, `CockpitStepAudit(changesAllowed:)`, step brief.
- [x] Tests: `CockpitManagedRunHostTests` 19/19, `testCockpitPolicyAndControls`, Cockpit runtime integration (Ask me gate, retry,
      continuation), qa-web-fault-tests (general hosted lane), cockpit-e2e S5 and S16, pure tier 8/8, `swift test` 136, architecture lint,
      SwiftLint 50/50; Debug build.
- [ ] Version bump, PR, CI, merge, release.

## Review
- Real pipeline on a fixture (`greeting-punctuation`, invisible probe app, real Claude Code): Implement with AI recommended a mode
  with reasons; Prepare a Cockpit plan produced an 11-step draft (branch, 2 work, tests, review, fix, re-verify, PR, CI, merge Ask me,
  final) with REQ-001's criteria and the checklist's Require items; Review and approve, then a separate Start with the permissions
  warning; a second Start was refused while the first run was unfinished and named it; End run freed the project; the next Start
  ran steps 1-7 with the real agent (branch, the change, its unittest, tests, review with no findings, fix, re-verify), each with its
  revision recorded, and stopped at "Open the pull request" as pending because GitHub could not answer (local bare origin).
- Found and fixed on the way: the Fix bugs audit failed every managed step that commits (DEC-036); the retried prerequisite never
  saved its result (pre-existing); a refinement sent the delivery steps back to the planner; a live Retry was not held by live
  delegates; zombies counted as live delegates; the feature card's title wrapped beside its folder.
- Not seen with a real agent: the Ask me merge gate (covered by the runtime integration check), review findings that block merge,
  risk acceptance, CI/merge/release evidence on GitHub, a delegate that outlives its step, the time limit in a managed run, the planning
  blocker with its direct-handoff choice. Unticked criteria: REQ-001 #2-3, REQ-003 #2-4 and #6, REQ-004 #21 and #23-25.

# Finish the architecture review (2026-11-15, goal from Boris: "fix all issues described above, finish the architecture review issue")

Source: `docs/architecture/architecture-review-2026-11.md` (AR-01..AR-49) and `docs/architecture/architecture-review-2026-11-followup.md` (FU-01..FU-30, sections 10 and 12). Decisions DEC-001..DEC-011 stand. Rules: CLAUDE.md "Architecture & Refactoring Rules" (a finding is done when the old thing is gone and a count says so; one finding per pull request; a first real caller in the same pull request; behaviour tests only). Merged PRs are batched into one version bump and one release per wave; nothing is installed without Boris asking.

## Wave 1: regressions and small defects (independent files, run in parallel)
- [ ] A1 FU-20: Mermaid SVG loses its `<style>` in `mvKit.sanitizeMermaidSvg`; test renders a real diagram and checks a computed fill. Code: `sanitizeMermaidSvg` rebuilds the style with `sanitizeScopedStylesheet` and `tools/tests/MermaidSvgWebTests.swift` exists; not ticked, because neither was run or looked at in the count pass.
- [ ] A2 AR-01 rest (FU-24, 25, 26): CSS parsed not regexed, canvas colour, Insight SVG sink, nonce miss logged and tested. FU-24 and FU-26 are in the code (browser CSS parser; `EditorPage` logs a miss, `EditorPageCSPTests.swift` exists); FU-25 is open: `InsightHTMLTemplate.swift:137` keeps `'unsafe-inline'`.
- [ ] B1 FU-21 + FU-15: quit must not be refused by a newer session file; one notice. In the code by reading (`saveBeforeTermination` is best-effort, `announceRefusedSave` shows the notice once); the quit path was not driven.
- [ ] B2 FU-23: document save through `AtomicFile` keeps symlinks, attributes; temp file outside the project folder. In `CoreFiles.swift` by reading (symlinks followed, extended attributes copied, item replacement directory); not run.
- [ ] C1 FU-22: `Subprocess` really kills the process group. `SubprocessChild` spawns with `POSIX_SPAWN_SETPGROUP`; `SubprocessProcessGroupTests.swift` exists; not run.
- [x] D1 Cockpit and Remote sockets: token and peer check (AR-40 rest). `CockpitHostBridge` and `RemoteToolBridge` both require `PrivateSocket.peer(of:).isCurrentUser` and `listener.accepts(token:)` before they read a request. Counted 2026-11-15 at the merge tip `ac3001ba` of `feat/architecture-review-finish`, nothing built or run.
- [ ] D2 FU-27, 28, 29: runner kills its group and has per-tier limits; structural rules become a named lint script; dead `ToolSurface` flags removed. FU-28 closed (the 500-line `todo.md` check and the 21 + 19 folder-name pins: 0 matches in the two phase tests), FU-29 closed (`menuTools`, `WelcomeActions` and `isRestorable` read the flags); FU-27 by reading (`--changed` exits 3 when no suite covers the changed files), the group kill was not exercised.
- [x] E1 Records (docs, straight to main): stale paths in `docs/architecture` (140), REQ and review ticks that the code does not support, `CLAUDE.md` slip. Living documents: path missing 157 -> 30, `file:line` citations 1,382 -> 0, line beyond end of file 181 -> 0, symbol missing 55 -> 5 (9 of the 35 left are deliberate mentions of removed things, 26 are checker false positives); `CLAUDE.md` Repository Map and How to Add reconciled. Committed on the branch `ar/e1-docs`, not pushed to `main`.
- [ ] Wave 1 release prep: one version bump, release.

## Wave 2: migrations to zero (count must reach the target)
- [x] AR-25 `Process()` outside `Subprocess`: 17 sites in 15 files -> 0 (lint `process`: 0 in 0 files, allow-list empty). Counted 2026-11-15 at the merge tip `ac3001ba` of `feat/architecture-review-finish`, nothing built or run.
- [x] AR-26 `CLICompletion.run` outside `AIOperation`: 55 in 28 files -> 0 (lint `clicompletion`: 0 in 0 files). The old repair loops were not re-counted. Counted 2026-11-15 at the merge tip `ac3001ba` of `feat/architecture-review-finish`, nothing built or run.
- [ ] AR-31 `ToolRegistry` drives menu, tab icons, titles, restore, welcome tiles: lists to edit 7 -> 2 (target 1: the `ToolID` and descriptor in `ToolRegistry.swift`, and the view in `ToolTabViews.builders`); Workflow/QA icons and the Cockpit tile were not checked.
- [x] AR-35 remaining assistant switches -> provider registry: about 28 switches in 13 files -> 0 (lint `assistant-switch`: 0 in 0 files; 5 providers in `AssistantProviders.list`). Counted 2026-11-15 at the merge tip `ac3001ba` of `feat/architecture-review-finish`, nothing built or run.
- [ ] AR-36/39 all `.dde` JSON stores through `SchemaVersionedStore`; AR-24 `AtomicFile`, `ProjectPaths`, logger. `SchemaVersionedStore` users 1 -> 14 files; `NSLog` 124 -> 0 (lint `app-log`), `".dde"` literals 57 -> 0 (lint `project-paths`); open: `.write(to:` 112 -> 35 sites (lint `atomic-write`), 93 `try? decode` sites, `FeatureStore` not on the store.
- [ ] AR-27 / AR-04 one `WKWebViewConfiguration` factory; `JS.call` for every `evaluateJavaScript`. `WKWebViewConfiguration(` 10 -> 0 (lint `webview-configuration`) is done; `evaluateJavaScript` 57 -> 27 sites and `JS.call` 6 -> 39 (the lint `js-interpolation` passes, but 27 sites do not go through `JS.call`) is open.
- [x] AR-18 settings key registry and one defaults observer: direct `UserDefaults.standard` 82 -> 0, `didChangeNotification` observers 4 -> 0 outside `Settings.swift` (lints `settings-literal` and `settings-observer`); 70 `Setting` keys. Counted 2026-11-15 at the merge tip `ac3001ba` of `feat/architecture-review-finish`, nothing built or run.

## Wave 3: structure
- [ ] AR-20 shared home + dependency lint with a falling violation count; AR-21. The lint exists (`domain-cycles`, ratchet: 104 type references in 29 pairs; `domain-dependencies.py`: 22 `Models/` pairs in cycles, 28 at 6.26.2); the shared home is `Packages/MarkViewCore` (12 files); no layer rule, cycles remain.
- [ ] AR-14 `WorkspaceManager` steps 2-11, AR-17 composition root, AR-19 tasks/timers, AR-16 split of the two big stores. All 11 steps exist as types, `WorkspaceManager.swift` 5,747 -> 730 lines, `WindowComposition` is the root, `ArchitectureStore.swift` 4,512 -> 1,889 and `UIStudioSession.swift` 3,766 -> 1,958 lines, unowned tasks 391 in 87 files -> 263 in 70, `Timer` 0; open: 56 views still take the whole manager (62), 33 hooks and 4 back-references.
- [x] AR-37/38 SQLite off the main actor with real migrations: `SemanticDatabase` is an `actor` (lint `semantic-database-actor`), `SemanticSchema.migrations` is an ordered list on `PRAGMA user_version`. Counted 2026-11-15 at the merge tip `ac3001ba` of `feat/architecture-review-finish`, nothing built or run.
- [ ] AR-42/43 main-thread paths and concurrency warnings: `hasMarkdownFiles` is a stored flag, directory walks in `Views/` 2 -> 0, `waitUntilExit` 11 -> 0, 40 `@unchecked Sendable` and `nonisolated(unsafe)` sites each justified (lint `unchecked-sendable`: exit 0); the warning count (189 at 6.26.2) and the main-thread cost were not measured.
- [x] AR-28/29 typed bridge both sides; split the three JS files over 2800 lines: `bridge-contract.json` declares 37 messages in 3 channels, string `case` labels in `WebViewBridge.swift` 29 -> 0, JS files over 2,800 lines 3 -> 0 (largest 1,322). Counted 2026-11-15 at the merge tip `ac3001ba` of `feat/architecture-review-finish`, nothing built or run. The module system and bundle of AR-29 are not part of this item and are open (63 `<script>` tags).
- [ ] AR-32/33/34 themes as data with user folder, layout presets with UI, backdrop registry. In the code: 11 JSON themes read by `ThemeCatalog` with a user folder, 4 JSON layout presets read by `LayoutCatalog`, `BackdropRegistry` with 17 descriptors; not ticked, because the picker, the menu and the registry were not driven in the app.

Status is written here only with the count that proves it. Result of the count pass of 2026-11-15 (merge tip `ac3001ba`, base 6.26.2 `6facd9f`; nothing built or run): ticked where a lint or a count proves the item, unticked where an item is only in the code, was not run, or has an open part; the table of counts, FU-20 to FU-30 and the recommended order are in `docs/architecture/architecture-review-2026-11-followup.md` section 13, the per-finding results in the `Status (2026-11-15)` lines of `docs/architecture/architecture-review-2026-11.md`. Wave 1 release prep (one version bump, release) is not done and not part of this pass.

# Architecture Review 2026-11 Implementation (2026-11-15, 6.26.0)

Full implementation of `docs/architecture/architecture-review-2026-11.md` across Phases 0–7 and Continuous items (`AR-01..AR-49`, `REQ-001..REQ-008`, `DEC-001..DEC-010`, GitHub issue `#414`).

- [x] Phase 0 (`REQ-001`, `AR-01..AR-13`): CSP & DOMPurify HTML sanitization, `ProcessRunner` drain/timeout/kill, `PathSafety.resolveInsideRoot`, `AtomicFileWriter`, `SingleFlightKeyed` for `PDFRenderCache`, `WebViewCoordinator` retain-cycle fix, `ExportPreviewSheet` cancellation, `TerminalSessionView` scroll coalescing, Turndown vendor bundle (`tools/tests/phase0-safety-tests.sh` 20/20).
- [x] Phase 1 (`REQ-002`, `AR-22`, `AR-30`, `AR-44` step 1, `AR-46..AR-48`): Removed dead `EditorWeb/`, retired XcodeGen (`project.yml`, `setup.sh`), added `.swift-format` and `.editorconfig`, added `tools/tests/manifest.json` + `tools/tests/run.sh`, scaffolded `Packages/MarkViewCore` (`tools/tests/phase1-cleanup-tests.sh` 17/17).
- [x] Phase 2 (`REQ-003`, `AR-18`, `AR-24`, `AR-25`, `AR-27`, `AR-44` step 2): Added `MarkView/Core/` (`CoreInfrastructure.swift`, `CoreFiles.swift`) and linked `Packages/MarkViewCore` into `MarkView.xcodeproj`, added `TypedWebBridge` (`WebCommand` / `WebEvent`) and `ProjectPaths.projectCacheIdentifier(for:)` (`tools/tests/phase2-core-tests.sh` 13/13, `swift test` 6/6).
- [x] Phase 3 (`REQ-004`, `AR-31..AR-34`): Added user JSON theme loader with WCAG contrast check & CSS token derivation (`DEC-003`), `BackdropSceneDescriptor` registry, `WorkspaceLayoutPreset` (`Writing`, `Review`, `QA`, `Cockpit`, `DEC-002`), `MarkdownCommandRegistry`, and `SurfaceRegistry` (`tools/tests/phase3-extensibility-tests.sh` 14/14).
- [x] Phase 4 (`REQ-005`, `AR-14..AR-19`): Added `DocumentScrollSideTable`, `TaskBag`, `WindowTaskScheduler`, `WorkspaceModalCoordinator`, `WorkspaceSemanticCoordinator`, `WorkspaceChromeCoordinator`, `MarkdownDocumentChunker`, and `WindowDependencies`; routed scroll/heading updates through `updateActiveTabSilently` (`tools/tests/phase4-shell-tests.sh` 21/21).
- [x] Phase 5 (`REQ-006`, `AR-26`, `AR-35`): Added `AIOperation<Input, Output: Decodable>`, `AIJSONSalvage`, and `AssistantProviderRegistry` (`tools/tests/phase5-ai-tests.sh` 26/26).
- [x] Phase 6 (`REQ-007`, `AR-36..AR-43`): Added `SchemaVersionedStore<T>` + `StoreLoadResult<T>` backup recovery, `SQLiteMigration` + `SemanticDatabaseExecutor` actor, per-instance control socket `0600` token + peer UID/PID check + `byUserConfirmationGate` (`DEC-009`), scoped ATS in `Info.plist`, cached `hasMarkdownFiles`, and enabled `SWIFT_STRICT_CONCURRENCY = targeted` (`DEC-010`) (`tools/tests/phase6-storage-security-tests.sh` 19/19).
- [x] Phase 7 & Continuous (`REQ-008`, `AR-20..AR-23`, `AR-28`, `AR-29`, `AR-45`, `AR-49`): Added shared `mv-kit.js` (`window.mvKit` + `window.mvBridge`), consolidated CI into `.github/workflows/ci.yml` with build caching and concurrency cancellation (`DEC-008`), rotated `tasks/todo.md` into `tasks/archive/todo-archive-2026-11.md`, and synchronized `CLAUDE.md` and `docs/architecture/` (`tools/tests/phase7-web-ci-tests.sh`).

# Architecture and code review (2026-11-15, docs only)

Boris asked for a serious architecture and code analysis written to a file under docs, as a source for tasks (clean architecture, decomposition, sharing, decoupling, improvements such as a plugin system for themes, splash screens, layouts).

- [x] Seven read-only passes (layering, shell and state, AI layer and processes, web editor and bridge, extensibility, tests/CI/build/repo, persistence/security/concurrency), then a spot check of the most serious claims against the code.
- [x] `docs/architecture/architecture-review-2026-11.md`: findings AR-01..AR-49 (severity, effort, evidence, fix), target structure, roadmap in 8 phases, 10 decisions for Boris; linked from `docs/architecture/README.md`.
- Nothing was built, run or profiled; performance findings are by reading. No code was changed. No tasks or issues were created: Boris turns the findings into tasks himself.

# Three new themes and four new welcome animations (2026-11-14, 6.25.0)

Boris: "add about three new themes and three new animations for the splash screen, the main screen; invent something interesting". Status: APPROVED by Boris's answers (themes: Nord + Forest + Daylight; animations: he ticked all four of Git Flow, Deep Sea, Warp, Typewriter, so all four are built, "about three" leaves room). Implementation in worktree `MarkView-welcome-themes`, branch `feat/welcome-animations-and-themes`.

Reading of the request (to confirm): "themes" = window appearances in the theme picker (`AppTheme`, today 6 presets: 5 dark, only 1 light); "animations" = backdrops of the welcome screen (`WelcomeBackdrop`, today 9 animated + By Project, Shuffle, Off).

## Themes (appended to the picker, all per-window like the others, DEC-002)

| Theme | Mode | Idea | Accent |
|---|---|---|---|
| Nord | dark | arctic blue-grey, frost cyan (Nord palette family) | ~#88C0D0 |
| Forest | dark | deep moss green, warm parchment text (first green theme) | ~#A7C080 |
| Daylight | light | cool daylight grey-white, deep teal (a second light theme, cooler than warm Paper) | ~#0F766E |

Final hex values are tuned by the existing contrast checks (body text and accent >= 4.5 on bg and sidebar), not guessed.

- [ ] `Models/Appearance/AppTheme.swift`: three cases, `displayName`, `summary`, `isPreset`, `isDark`, `webID`, `pickerChoices`, one `Base` palette each. Stored name of an unknown theme already falls back to Classic Dark, so no migration.
- [ ] `Resources/Editor/js/markview-themes.js`: base + `t` + `syn` + `struct` + `term` tokens per theme (the web editor, code colours, terminal).
- [ ] `tools/tests`: add the three to `ThemeModelTests` (presets), `ThemeWebTests` (Look list, compares Swift and JS base colours), `WindowThemeTests` (list).
- [ ] Docs: `docs/architecture/modules/app-shell-and-workspace.md`, `editor-and-bridge.md`, README theme list.

## Animations, four of them (Core Animation only, DEC-001: no frame timer, no display link, bounded layer counts, still picture for Reduce Motion)

1. **Git Flow**: horizontal lanes of a commit graph; branches fork off and merge back along curves, commit dots pulse, the whole graph drifts left as a seamless loop (replicator + one translation). Colours from the theme (blue/green/purple/orange).
2. **Deep Sea**: surface waves (path animation between two wave paths), swaying light rays from above, rising bubbles, a few jellyfish pulsing and drifting. Calm, cyan/blue/purple.
3. **Warp**: hyperspace, streaks radiating from a drifting vanishing point with staggered speeds and a soft glow in the middle. Slow and low contrast on purpose (no flashing).

4. **Typewriter**: lines of Markdown (headings, bullets, a code fence) drawn as text-like bars that are typed out left to right by a caret, then fade and scroll up; a blinking caret. Bars, not real text, so no document content is involved.

Spare ideas: Snowfall, Paper Planes, Fireflies, Rainy Window.

- [ ] `Models/Appearance/WelcomeBackdrop.swift`: cases `gitflow`, `deepsea`, `warp`, `typewriter` with title and symbol, added to `animated` (so Shuffle includes them). By Project rules stay as they are.
- [ ] `Views/Appearance/BackdropLayerBuilders.swift`: dispatch; new files `Views/Appearance/DevBackdropLayers.swift` (Git Flow, Typewriter) and `Views/Appearance/AtmosphereBackdropLayers.swift` (Deep Sea, Warp) (project.yml and `MarkView.xcodeproj` kept aligned) with the four builders as a `BackdropBuilder` extension, `detail` 1...4 respected.
- [ ] Background pill/menu picks the new cases up from `allCases`; check that the menu stays one screen tall.
- [ ] `tools/tests/WelcomeScreenTests.swift`: new scenes in the dark / light / narrow checks, presentation-layer motion, changing rendered frames, layer-count bound, click-through, Reduce Motion.
- [ ] `docs/architecture/modules/welcome-backdrops.md` (nine -> thirteen), README.

## Verification and delivery

- Pure + render checks: `theme-model-tests.sh`, `theme-web-tests.sh`, `window-theme-tests.sh`, `welcome-screen-tests.sh` with `SNAPSHOT_DIR` and I look at the pictures of each scene in a dark and a light theme; every script of every triggered workflow; Debug build.
- Real app, invisibly (app-probe, alpha-0 window, empty HOME): each new backdrop and theme selected, layers move, hit test nil; CPU of the app idle with each new scene for ~10 s (BUG-117 lesson).
- Delivery per CLAUDE.md: branch `feat/welcome-animations-and-themes`, `./bump-version.sh minor` (6.25.0), one PR, merge, `./release.sh --publish` from a clean worktree, remove my worktree. Boris installs; I do not touch the running app.
- Not verifiable by me: how the scenes look on a real display, WindowServer cost, taste.

## Review (6.25.0, 2026-11-14)

- Delivered: PR #413 (`7a946fe`): themes Nord, Forest, Daylight; backdrops Git Flow, Typewriter, Deep Sea, Warp (4, not 3: Boris ticked all four). Shuffle includes them; By Project rules unchanged.
- Verified: 10 test scripts that compile the changed files (theme model/web/window, window-session, project-backdrop, welcome-screen, intake-clipboard, pdf-reader, change-review-layout, workflow-editor-layout), Debug build, the real Debug app invisibly (each new scene with a new theme: layers move, backdrop hit test nil, app CPU idle 0.0%, pictures looked at).
- The scenes were looked at as pictures in dark and light themes. Layer counts at detail 4: Git Flow 61, Typewriter 60-65, Deep Sea 78, Warp 205 (bound 260).
- Not seen: the scenes on a real display, WindowServer cost (the probe's alpha-0 windows do not measure it), taste. Typewriter in a narrow window shows only fragments between the tiles; at 1142 pt the side pages slip 18 pt under the tiles.
- Release: https://github.com/t-boris/MarkView/releases/tag/v6.25.0 (Latest, built from `7a946fe` by `release.sh --publish`: signed Developer ID, notarization Accepted, stapled, `spctl` accepted the DMG as Notarized Developer ID, app version 6.25.0). DMG: `build/MarkView-6.25.0.dmg`. NOT installed: the running app is older; waiting for Boris's "reinstall". 6.24.2 (PR #412) has no release of its own, it ships inside v6.25.0.
- Also in this release, separate PR #412 (6.24.2): End-to-End QA took the model of the shown agent tab (`observedModel ?? model`, since 5.65.1); it now takes the project's chosen model for the shown agent's tool (`CLICompletion.Assistant.chosen`). Open question for Boris: a `/model` switch inside a Claude Code session is still remembered as the project's model (BUG-048, `AIAssistantPreferences.remember`), so QA follows it after such a switch; stopping that reverses BUG-048. A live QA run was not made.

# Antigravity usage next to Claude and Codex in the top bar (2026-11-14, 6.24.0)

Boris: show how much Antigravity quota is left in the top bar, in parallel with Claude and Codex. Research (memory `antigravity-usage-source-agy-usage`): `agy --output-format json -p "/usage"` is a free, structured source (about 2 s, no model tokens, no conversation). Boris approved the proposal as written ("Да, делай так, как предложил"); the headline window is the most used one, like Claude and Codex.

- [x] Records: DEC-020 in ai-agent-usage-quota-tracker-codex-claude-code (Antigravity source, supersedes DEC-010 of flexible-files-views-and-visible-agent-usage for Antigravity), a requirement with criteria ticked only for what is proven.
- [x] 1. Model: `UsageAgent.antigravity` (display name, short name, `hasLocalLogs` false, detection by `agy` or `~/.gemini/antigravity-cli`), `OfficialUsageParser.antigravity` (groups of buckets to windows, group in `modelScope`, a bucket nobody used yet has no reset time because `agy` reports now + window).
- [x] 2. Source: `agy --print-timeout 20s --log-file /dev/null --output-format json -p "/usage"` run off the main thread with our own 25 s timeout; signed out ("Authentication required") is `signedOut` and the login URL is never kept or logged; unrecognised output is `failed`.
- [x] 3. Tracker: no local-log scan for an agent without logs (no reader, no watched folders, no fallback limit); state is official, or unavailable with the note.
- [x] 4. Views: the third chip, a hide switch in Settings, the group name in the popover and tooltip, no "Set a limit" / "Today (local logs)" rows for Antigravity.
- [x] Checks: pure parser tests on the real output, mutation check, `agent-usage-tests.sh`, every script the diff triggers, Debug build, a live read of the real `agy`.
- [x] 6.24.0: PR #410 merged (`777529b`); signed release v6.24.0 (see Review); install only on Boris's "reinstall".
- Not included: the Antigravity IDE's own quota if it is a different Google account than the CLI (not verified), notifications (DEC-004).

## Review (6.24.0, 2026-11-14)

- Verified: 124 pure checks on the real `/usage` output (10 turn red when the rules are turned off: percent used, unused buckets without a reset time, sign-in classification, headline, pace); every script of every triggered workflow (pdf-book, pdf-reader, themes) and `project-ai-choice-tests.sh`; Debug build.
- Verified in the real Debug app, invisibly (app-probe with only `agy` linked into the empty home): the chip reads "Antigravity 17% used Gemini 4 Argon wk · 6d 23h", equal to the CLI's 83% remaining read at the same moment; without the Keychain the chip says "usage unavailable" (the call was cut at 25 s).
- `agy` keeps its sign-in in the OS Keychain, so a probe with an empty home is signed out unless `Library/Keychains` is linked. Signed out, `agy -p` prints a Google login link and waits 60 s ("Print mode: triggering interactive OAuth"); a sandbox run that denied `/usr/bin/open` recorded no attempt to open a browser. Killing it with SIGTERM leaves no orphan process.
- Not seen: the popover (a separate window the probe does not capture), the Settings switch, the chip beside Claude and Codex, the installed app, the Antigravity IDE's quota when it uses another Google account than the CLI.
- DEC-020 accepted (Boris approved the proposal), REQ-007 criterion 7 ticked, DEC-010 of flexible-files-views-and-visible-agent-usage carries an update note.

## 6.24.1 (2026-11-14): the same rhythm as Claude and Codex

- Boris answered "так же как и claude + codex" (headline window: the most used one, no change) and "И побыстрее" (asked: the poll rhythm; he chose every 5 minutes). Antigravity is read every 5 minutes like the other two: `UsageAgent.pollInterval` is gone, `signedOutInterval` is optional and set only for Antigravity (30 minutes). PR #411 merged (`0558c91`).
- Verified: 123 pure checks (the signed-out interval check turns red when the rule is off), every script of the triggered workflows, Debug build, the real Debug app invisibly (chip "Antigravity 31% used Gemini 4 Argon wk · 6d 23h"). Not seen: the five-minute rhythm in a running app, the installed app.

# UI Studio: the simulator answers in the application's own response envelope (2026-11-14, 6.23.0)

Boris installed 6.22.0 and wrote "Не работает" with two screenshots (product-promotion-desk, screen "Products – list and detail"): the Products page shows `undefined is not an object (evaluating 'envelope.error.code')`, every screen is covered by the dialog "The AI is waiting for you", the screen request ends `failed` ("Override 1 names POST .../passport.get, which no rule serves"), Fix problems is greyed. Plan `/Users/boris/.claude/plans/calm-whistling-eich.md` APPROVED. This is finding (a) of the 6.22.0 report that I had left as "needs approval"; it blocks his two requests for any Electron/IPC app.

- [x] Records: DEC-015 (service envelope), REQ-022 (answers in the application's envelope), criteria ticked only for what is proven.
- [x] 1. Model + simulator: `StudioEnvelope`, optional `envelopes` in the environment; generated answers wrapped by prefix, `respond` and overrides verbatim, no double wrap when the rule's `envelope` equals the result key.
- [x] 2. Assistant contract: `envelope` explained, `envelopes` in the preparation schema, validator rejects a template string in `envelope`.
- [x] 3. One-time detection for existing environments (`envelopes == nil`), cleans template `envelope` strings, after the map, respects `autoRepair`.
- [x] 4. A context change naming a request no rule serves prepares that rule and retries.
- [x] 5. Screen request / preparation prompt: a screen is not covered by a blocking dialog (prompt-level, model-dependent).
- [x] Checks: pure, session, live run on a clone of product-promotion-desk with the real assistant; every script of every triggered workflow; Debug build.
- [x] 6.23.0: PR #409 merged (`d6a0510`); `Build & Release` of the merge commit passed. Release https://github.com/t-boris/MarkView/releases/tag/v6.23.0 (Latest, signed, notarized, stapled, `spctl` accepted), copy `build/MarkView-6.23.0.dmg`. NOT installed (6.22.0 is running): waiting for Boris's "reinstall".
- Not included: the page rendering its own caught error as a problem (no event to repair); `{{studio.records}}` placeholders; the mapper's 240 s timeouts.

## Review (6.23.0, 2026-11-14)

- Verified on an APFS clone of product-promotion-desk with the app's own assistant: the one-time review found the `{ok, result}` envelope (transport.ts `unwrap`) and re-modelled `agent.questions` / `agent.answer` / `agent.stop` as an entity `agentQuestions` with a channel link `{type: "changed", scope: "accounts"}` (the event hooks.ts `useQuery` listens to); the Products page renders; pressing "I'm done" took the dialog from 1 of 6 to 5, 4, 3, 2. The automatic repair of 6.22.0 then fixed the `opportunity.kind` data error by itself ($0.03). The review costs about $0.1-0.2 once per project (one call, 30-50 s, background banner).
- Mutation checks: wrap and body id disabled turned 10 pure checks red; review and unserved-rule preparation disabled turned 13 session checks red.
- The first design held the busy state during the review and broke the existing Map Again check; it is background work now (banner, screens wait for it).
- Prompt-level and model-dependent: how the assistant models a dialog's write rule and which event it links (the deterministic parts are the validator, the atomic apply and the replay in the harness). A second real run of the review gave one envelope instead of two (`/api/` was added the first time): another review of the same project may differ in detail.
- Not hand-checked: the installed app (banner "Checking how the application reads responses", the Screens menu after the review), a project whose transport is not wrapped (the review answers "none" and is not repeated), the Products page on Boris's own project (only on a clone).
- Still open, needs Boris's approval: pages crash on records that lack nested fields the application reads (`reason.startsWith`, `card.data.opportunity.channelId` in the Attention page); the auto repair handles one error at a time and only when the page logs it; scenarios incompatible with the environment ("needs update") are not updated automatically; DEC-015 is `proposed`.

# UI Studio: Problems with Fix, automatic repair at open, main screens ready (2026-11-14, 6.22.0)

Boris, dictated: UI Studio very often shows an error at open (a sign-in is needed, or the simulated data is wrong); it should repair such errors itself. He cannot find where Fix is (his case: scenario "Accounts: all tabs filled" in product-promotion-desk showed "Error invoking remote method accounts.list", "Failed to fetch", "Rejected a message of an earlier generation 20"); he wants Fix in Problems in the Log. Idea: the main screens selectable and already filled. Decisions of 2026-11-14: repair automatically with Undo (replaces REQ-017 criterion 5, "nothing happens without the click", Boris 2026-11-04); save the screens list and prepare the main screens ahead. Plan: `~/.claude/plans/calm-whistling-eich.md`; branch `feat/ui-studio-auto-repair-screens`, one PR, one release.

- [x] Records: DEC-013 (automatic repair replaces click-only), DEC-014 (screens.json, ahead preparation without a page), REQ-019 (Problems with Fix), REQ-020 (automatic repair at open), REQ-021 (main screens saved and ready), all proposed/draft; REQ-017 criterion 5 marked superseded.
- [x] A. Problems: `StudioProblem` classification (data error, missing rule, sign-in redirect, blocked service, not data, noise), Fix problems in the Log drawer, a row action per problem (also for older page generations), the toolbar Log button opens Problems; stale-generation rejections answered silently and not counted.
- [x] B. Automatic repair: `autoRepair()` after `launch`'s restore and debounced from page errors; gate, ledger (no repeat of not-data/refused, 2 attempts per error, 3 per open), missing-rule retry with a reload, sign-in through the assistant-made scenario, banner with Undo, switch "Repair errors automatically".
- [x] C. Screens: `.markview/studio/screens.json`, list kept across launches and found automatically after the map, `StudioScreenPreparer` (main screens, up to 8, assistant phase + static validator, no page), menu with statuses, first activation verifies, fallback to the current correction path, "needs refresh" by source hashes.
- [x] Checks: pure (792), session (365) and web (128) harnesses extended; every script of every workflow triggered by the diff plus gateway (59) and node (89) by hand; Debug build; live runs with the app's own assistant on isolated clones of product-promotion-desk (not on vivaa master-portal, no sign-in run live; no hidden-window pictures).
- [x] 6.22.0: PR #408 merged (`1242a6a`), release https://github.com/t-boris/MarkView/releases/tag/v6.22.0 (Latest, signed, notarized, stapled, `spctl` accepted), copy `build/MarkView-6.22.0.dmg`; NOT installed (6.20.0 is), waiting for Boris's "reinstall".
- Not included: AI repair of code errors and blocked third-party scripts (reported only); Undo after the session ends; verification of screens ahead on a hidden page (there is only one page).

## Review (6.22.0, 2026-11-14)

- Root cause of Boris's three errors: a fragment-only load (`/#/attention` to `/#/accounts`) keeps the old document and generation, so every request was rejected as stale. Found by a live run on a clone of product-promotion-desk, not by the harness (its check accepted "degraded"); fixed with `about:blank` first, plus the `waitForLoad` cancelled-timer bug.
- Live numbers on product-promotion-desk: discovery + 6-7 main screens prepared ahead about 2 minutes, 7 assistant calls, about $0.6-0.7. Opening the prepared screens afterwards: some open directly in 1-2 s without the assistant, the rest fail the check on the page and go through the assistant (3 live runs: 3 of 6, 3 of 6 and 2 of 7 direct). Whether a screen opens directly depends on the assistant's scenario matching the page.
- Not built, needs Boris's approval: (a) project list rules with `envelope: "result"` cannot express `{ok:true,result}`, so the page shows an envelope error with no logged problem (simulator gap); (b) scenarios incompatible with the environment ("needs update") are not updated automatically; (c) the assistant's prepared scenario may carry a route the page does not use (`/publications` in a hash-routed app); forcing the screen's own route when the scenario has no steps would avoid that fallback.
- Not hand-checked: the installed app (Log drawer with Fix problems, Screens menu), data-fix auto repair live with the real assistant (an attempt to induce an error failed), sign-in repair on a real sign-in project (vivaa master-portal), automatic missing-rule repair in a live session.

# Tab bar: "Close Documents" and scroll arrows (2026-11-14, 6.21.0)

Boris, dictated: (1) the right-click menu of a tab gets "Close Documents": every document closes, the tool tabs (End-to-End QA, Workflow, Build & Deployment, Git, X-Ray, ...) stay; (2) with many tabs he cannot scroll them: small arrows at the left and the right of the tabs that move the strip. Plan: `~/.claude/plans/calm-whistling-eich.md`; branch `feat/tab-close-documents-scroll`, one PR, one release.

- [x] Model: `TabClosing.activeIndex` (pure, checked), `OpenTab.isDocument` (file, image, pdf, archive, data), `WorkspaceTabsStore.keepTabs(where:)`, `closeDocuments()` with one "Save changes to N documents?" question shared with `closeFolder` (the prompt moved out of `closeFolder` into one private helper).
- [x] Tab bar: "Close Documents" in the tab context menu (greyed out with no document open); arrows on both ends of the strip, shown only while the tabs overflow, the reached end dimmed, a click moves the strip by 60% of its width. `TabStripScroller` + `TabStripScrollHook` replace `WheelScrollsHorizontally` (wheel handling kept).
- [x] Checks: `tab-closing-tests.sh` (15 checks of the active-tab rule, added to the pdf-reader workflow step) and `TabClosingStoreTests` inside the pdf-reader harness (the shipping `OpenTab` and `WorkspaceTabsStore`: all 19 tab kinds classified, tool tabs stay in order, active tab handed over); every script of the pdf-book, pdf-reader and themes workflows; the real app on hidden windows (app probe, which now also prints `enabled=`): 7 tabs show no arrows; 11 and 16 tabs show both, a click moves the strip by 476 of 794 px (60%), the left arrow is dimmed at the start and the right one at the end, both vanish in a wide window; pictures dark, and light at 150% text.
- [x] 6.21.0: PR #407 merged (`69f888b`); its three checks (pdf-book, pdf-reader, themes) and `Build & Release` of the merge commit passed. Release v6.21.0 published from the merged main (signed, notarized, stapled, `spctl` accepts it): https://github.com/t-boris/MarkView/releases/tag/v6.21.0 (Latest); copy at `build/MarkView-6.21.0.dmg`.
- [ ] Install: waiting for Boris's "reinstall" (the running app, 6.20.0, is not touched).
- Not included: the existing Close Others / Tabs to the Right / All still drop unsaved documents without asking; Close Documents in the ▾ menu or the menu bar.

Review (2026-11-14):
- With the arrows on, the strip is shorter by their width, so the arrows themselves change whether the tabs fit: the flags are published only on change and the active tab is revealed again when they appear.
- First version counted the empty 40 pt drop zone after the last tab as "more to see": the right arrow stayed enabled at the end and a click did nothing. The probe caught it; the drop zone is now an inset of the scroller.
- The first overflow probe never overflowed (a 900 px window holds 7 tabs, and Open Terminal tiles did not open a tab in the hidden app); Browser tiles and a taller window were needed to get 16 tabs.
- `pdf-reader-tests.sh` compiles `WorkspaceTabsStore` out of `WorkspaceManager.swift`, so it failed to find `TabClosing` until `TabClosing.swift` was added to its source list.
- Not hand-checked: clicking the Close Documents menu item in the real app (a right-click menu is a real pop-up the probe cannot hide), the unsaved-documents prompt, a real mouse or trackpad on the arrows, the install.
- Honest limits: "document" is five tab kinds (file, image, PDF, archive, data); X-Ray, Git, Insight, GitHub, Browser, Terminal and the rest stay. Close Others / Tabs to the Right / All still drop unsaved documents without asking, and `closeTabs(under:)` lacks `.data`. The arrows move by 60% of the visible width, not tab by tab, and do not change the active tab.

# Cockpit: the AI names the run (2026-11-14, 6.20.0)

Boris, dictated: at the top of the Cockpit, where the name of the run is written, show the AI's own understanding of what the flow is, not the text he originally typed; "let the AI decide what is written". Plan: `~/.claude/plans/calm-whistling-eich.md`; branch `feat/cockpit-ai-title`, one PR, one release.

- [x] Model: optional `CockpitPlan.title` (omitted when nil, so the fingerprint of every saved plan is unchanged), `displayTitle` (title, else the goal's first line), one shared first-line helper (`CockpitText.firstLine`, three copies removed).
- [x] Planner: `title` in the schema (required) and in the prompt (3 to 8 words, the goal's language, not a copy of the goal, kept on a refinement); `parse` cleans it and never fails the plan over it.
- [x] Views: run header (goal as a hover tooltip), run list row, QA evidence line, plan screen header, notification body.
- [x] Checks: planning, plan and run scripts extended; every `cockpit-*-tests.sh` (with the runtime integration and watchdog), the qa-tests, feature-review-gate, qa-retention checks and every script of the pdf-book, pdf-reader and themes workflows; e2e S18 (new), S5 (no title falls back to the goal), S7, S13-S17; pictures of the plan screen and the finished run; one real planning call (Russian goal, the app's own schema and prompt) returned a Russian title.
- [x] 6.20.0: PR #406 merged (`603fbbf`); its four checks (cockpit, pdf-book, pdf-reader, themes) and `Build & Release` and `Copilot Cockpit Checks` of the merge commit passed. Release v6.20.0 published from the merged main (signed, notarized, stapled, `spctl` accepts it): https://github.com/t-boris/MarkView/releases/tag/v6.20.0 (Latest); copy at `build/MarkView-6.20.0.dmg`.
- [ ] Install 6.20.0: waiting for Boris's "reinstall" (the running app is not touched). 6.19.0 is also not installed yet.
- Not included: a manual rename field; AI titles for runs saved before this release (they keep the first line of their goal).

Review (2026-11-14):
- A title is a suggestion: a missing, blank or wrong-typed one gives no title and the plan still parses (same rule as a proposed model the agent does not offer).
- The e2e dump shows static text as `value=` and buttons as `label=`; my first S5/S18 checks looked for `label=` and failed on a working feature. The hover tooltip is not in the dump, so the check is "the goal text is not on the run screen".
- I staged a Python bytecode file with `git add -A` and removed it in a second commit; stage named files after an e2e run.
- Not hand-checked: the installed app, a run saved before this release reopened (by code and by S5's no-title path only), a refinement keeping the title on a real model (the prompt asks; not run), whether the title reads well for long mixed-language goals.

# Toolbar "open tab" marks and the Cockpit instrument panel (2026-11-14, 6.19.0)

Boris, dictated: (1) the toolbar buttons of singleton tabs (Git, Build & Deployment, Workflow, End-to-End QA, UI Studio, Cockpit, Discussions) must stay highlighted while their tab is open, because he cannot tell whether it is open without clicking; (2) the Cockpit run should look like a cockpit: altitude, turns, wind strength, distance to destination, levers to switch things on and off, and messages to the supervisor ("curator"). Decisions of 2026-11-14: two-level toolbar marks (current = filled, open in the background = dot); the dials show real values of the run; levers can only switch OFF what the approved plan allows, at once, never beyond it; a message to the supervisor is a note (kept in the run, used in its later answers and in the next step's briefing, never interrupts the running agent). Plan: `~/.claude/plans/calm-whistling-eich.md`; one branch `feat/cockpit-instrument-panel`, one PR, one release.

- [x] Docs: DEC-028 (proposed), REQ-009 (draft), REQ-008 updated, in `copilot-cockpit`.
- [x] Toolbar: `open` mark next to `selected` in `ContentView.workspaceHeader` for the 7 singleton buttons; Browser and New Prototype unchanged; accessibility value "open"/"current". Checked in the real app (S17): all six states (none open, current, current + open, hidden behind Tasks, re-chosen, closed).
- [x] Readings: `Models/Cockpit/CockpitInstruments.swift` (Foundation only) + `tools/tests/cockpit-instruments-tests.sh`.
- [x] Levers: `CockpitLiveSwitches` (cuts only), `CockpitStepPolicy.narrowed(by:)`, registry evaluates the narrowed policy on every call, supervisor checks its cut, `CockpitExecution.setSwitches`, event kind `switched`; checks in `cockpit-policy-tests.sh` and `cockpit-run-tests.sh`.
- [x] Notes: `CockpitRun.notes`, event kind `note`, supervisor prompt block, next-step briefing, `DictationInput` field.
- [x] Views: `CockpitInstrumentPanel`, `CockpitFlightPath` (replaces the flow strip), `CockpitLeverPanel`; the four role cards removed, their facts moved; saved runs parked; labels kept for `tools/tests/cockpit-e2e` and `scenarios.py` updated.
- [x] Checks: Debug build; every `cockpit-*-tests.sh` (new `cockpit-instruments-tests.sh`, extended policy and run checks), the packaged-runtime integration and watchdog checks, every script of the pdf-book, pdf-reader and themes workflows; cockpit-e2e S5, S7-S17 on a hidden copy of the Debug app; pictures of running, lever cut, note sent, finished and failed, dark and light, text 100% / 150% / 200%; CPU compared with main.
- [x] 6.19.0: PR #405 merged (`bc0c54c`); its four checks (cockpit, pdf-book, pdf-reader, themes) and `Build & Release` passed. Release v6.19.0 published from the merged main (signed, notarized, stapled, `spctl` accepts it): https://github.com/t-boris/MarkView/releases/tag/v6.19.0 (Latest); copy at `build/MarkView-6.19.0.dmg`.
- [ ] Install 6.19.0: waiting for Boris's "reinstall" (the running app is not touched).
- Not included: a graceful hold after the current step and a Resume (the runtime accepts only pause, stop and retry), live change of limits and of create scenarios / build / checks, pasting a note into the running agent's terminal.

Review (2026-11-14):
- A first pulse trace redrawn four times a second by a SwiftUI `TimelineView` raised the CPU of a live run from 5.5% (main) to 16%; found by comparing with a build of main, fixed by drawing the trace as a Core Animation layer (back to 5.6-6.4%).
- `cockpit-policy-tests.sh` was not run by any CI job; it and `cockpit-instruments-tests.sh` now run in the existing Cockpit job.
- The lamps and dials carry their reading in the accessibility label: an element without children exposes no separate value to the probe.
- Not hand-checked: a saved run reopened later (parked panel, levers and notes disabled: by code, no picture), two windows of the same project, the silent state on a live run (its rule is checked, no 20-minute run), a real mouse on the switches, the panel in the installed app. REQ-009 criteria stay unticked until Boris has seen it; DEC-028 stays proposed.
- Honest limits: a note reaches an agent only on its next question or at the next step; wind counts refusals and unanswered questions of the last hour only; the Distance estimate appears after the first step has passed.

# Copilot Cockpit: an editable plan screen and a run control room (2026-11-14, 6.18.0)

Boris, with a screenshot: the plan "looks terrible" (a text scroll, only `Claude Code` per step, raw JSON for QA, nothing editable) and the run is just as unclear although it may last days. Decisions of 2026-11-14: a list of runs on the left plus two screens; the model is chosen for every step, the supervisor and the planner (the planner may propose one per step); macOS notifications and a silence warning (the Mac is not kept awake). PR #404 merged (d6d1b4a), branch `feat/cockpit-plan-editor`.

- [x] Plan screen: steps on a rail, agent and model menu per step, inline editor, move/duplicate/insert/delete, editable criteria, structured QA view decoded from `exactPlan`, blockers shown on their step, controls folded once a plan exists.
- [x] Run screen: run list, control room (coordinator, step agent, supervisor, guard), attention banner, flow strip, Timeline / Steps / Questions / Findings.
- [x] Data: `CockpitStep.model`, `CockpitControls.supervisorAgent/Model`, run `startedAt/lastSignal/events`, step `startedAt/endedAt`; all optional, 6.17 runs load. The model reaches the agent as `--model` (looked up by step id; Go untouched).
- [x] Notifications: `CockpitNotice` (pure, checked) and `CockpitNotifier`; clicking one opens the run.
- [x] Checks: plan, planning, run (timeline, silence, notifications), QA decode; every script of the cockpit, pdf-book, pdf-reader and themes workflows, `go test`, the packaged-runtime integration and watchdog checks; e2e S5, S7-S12 on the new screens, S13 (model flag, timeline), S14 (pictures).
- [x] Docs: DEC-027 (proposed, supersedes DEC-018), REQ-007 and REQ-008 (draft) in `copilot-cockpit`.
- [x] Release v6.18.0 published from the merged main (signed, notarized, stapled DMG, `spctl` accepts it): https://github.com/t-boris/MarkView/releases/tag/v6.18.0 (Latest); copy at `build/MarkView-6.18.0.dmg`. PR #404 checks (cockpit, pdf-book, pdf-reader, themes) and the merge commit's Build & Release and Copilot Cockpit Checks all passed.
- [ ] Install 6.18.0: waiting for Boris's "reinstall" (the running app is not touched). Boris wrote "done" on 2026-11-14 without saying what; not taken as "reinstall".
- [ ] Boris accepts or rejects DEC-027 (DEC-018 and the scope line "no direct editing" stop holding if accepted) and DEC-026; REQ-001/REQ-003 still say the controls are advisory.
- [ ] Not verified: the notification permission prompt, a real multi-day run, per-CLI model flags beyond the fake agent, the supervisor's own model override end to end, the silence banner on a live run (its rule is checked as a pure function), a light-theme picture.
- [ ] Known gaps: a question or permission prompt in a step agent's own terminal is not seen (the silence warning is the mitigation); Pause interrupts the running step and the run can then only be stopped and continued from a chosen step (existing runtime behaviour, now stated on the screen); the Mac sleeping or MarkView quitting pauses a run.



## Project Audit redesign: live watch (DEC-004, REQ-011..015) — delivered 7.72.1, 2026-12-23

Boris rejected the 7.71.0 Audit tab (numbers without criteria, actions or charts; folders as modules; a period control).
He chose: feed first, marks in the tab and in the editor, assistant rules on request and before a commit, Fix goes to the
plan. Preview: `docs/features/project-audit-clean-architecture-and-clean-code-check/preview/redesign.html`.
One branch (`feat/audit-live-watch`), one commit per stage, one pull request, one release at the end.

- [x] A. Rules and problems (core): 14 measured rules in five groups with limits, per-file scanners, project rules
      (dependency rule, cycles, pure layer, repeated blocks, hotspots), one `AuditProblem` list with stable keys; rule
      on/off and limits per project (`.dde/audit/rule-settings.json`); package tests
- [x] B. Components from Code Organism's grouping instead of folder modules; period and module scope removed
- [x] C. Screens: sidebar (Live, Architecture, Rules, Components, Problems, Plan, Assistant review); Problems with
      filters and select all; Rules; Components map; file view with marks; the four old tables deleted
- [x] D. Plan: selection to ordered steps, saved per project, a step done when its problems are gone; copy, save as
      features. Not done: a button that starts a Cockpit run (the person hands the plan over)
- [x] E. Watch: changed files re-checked with the measured rules, feed of new / worse / fixed, today's counts
- [x] F. Architecture diagram: layers, components, allowed and forbidden dependencies, conformance share
- [x] G. Marks in the code viewer: an app-to-page call (`setCodeAudit`), an Audit lens and its button; no page message
      was needed, so the bridge contract is unchanged
- [ ] H. Assistant rules: on request (Assistant review) and for the working copy (the change scope opens on it) work as
      before; their findings are NOT merged into the Problems list
- [x] Verification: package tests (322), hosted AuditHostTests + page test + JSCallHostTests, app-probe of every
      screen on a fixture and on a full copy of this repository, lints; 7.72.0; PR #563 merged

### Review

- Delivered: PR #563 (merge 764b4b40, 7.72.0, not released) and PR #564 (7.72.1): #563 left CI's `web-bundle` check red
  (the editor type ratchet on the Audit lens code); the 7.72.0 release was stopped before it was published.
- Measured on a copy of this repository (Debug build): 1,141 files, 5,413 problems (489 safety, 4,545 clean code,
  39 repeated blocks, 340 undocumented public declarations), 1,397 past the high limit; no layers declared, so the
  architecture is "not judged" until the proposal is accepted.
- Not built: rules for unused code and duplicate type names, a rule written in words, a Tests group (REQ-011's statement
  names one), Atlas boundaries edited by hand applied to components, assistant findings in the Problems list, a Cockpit
  start button.
- Not hand-checked: nothing was looked at by a person. The probe cannot click inside the web view, so opening the Audit
  lens in the code viewer is covered by the page test only. The change scope screen is the 7.71.0 one.
- `tools/tests/run.sh --changed` selected the whole hosted harness (`qa-web-fault-tests`); locally it ran 504 tests with
  no failure and then hit the suite's time limit. CI is the full run.

## Audit at scale and UI Studio for any UI (DEC-005, BUG-159) — 7.74.0, 2026-12-24

Asked by the owner on 2026-12-24: the Audit stalls on long lists and a plan of 994 steps took half a day; UI Studio finds
no application. One branch, one pull request, one release.

- [x] Cause measured on this repository: `last-run.json` (9.7 MB) read and written on the main thread; the Plan and
      Problems screens rebuilt the set of open keys for every row and drew every row; a plan step was one file
- [x] The saved check is read and written off the main thread (`AuditHost.runFiles`); the lists the screens draw are
      kept by the host (`problems`, `openKeys`, `plannedKeys`) and rebuilt only when the run or the rules change
- [x] The plan is batches: one a rule, one a component past 40 places; an old plan is regrouped when it is read
      (994 steps of this repository became 254 batches); the text says to verify once a batch
- [x] Lists are paged, 50 rows (`AuditPager`): Problems, Plan, the Live feed; "Select all" takes every page
- [x] Fix: on Live, Architecture, Problems and the file view it adds to the plan and opens it; in the plan "Fix all",
      "Fix" a batch (to the window's assistant), "Fix as features" (one feature a batch), "Remove the done"
- [x] Rules: a column with the largest value in the project and how many items sit just under the limit
- [x] Chart: open problems over time by kind (`.dde/audit/counts.json`, a point when the counts change)
- [x] UI Studio (BUG-159): static pages below the root, any package script that serves a web page, a state of its own
      for a project with no web application
- [x] Verification: package tests (350), hosted `AuditHostTests` and `WebPreviewHostTests`, pure tier (11 suites),
      architecture lint and SwiftLint at 0, Debug and Release builds, and the app-probe below

### Review

- Driven invisibly in the Debug app: this repository's own saved check and 994-step plan (every screen, Places, select
  all, page 2, the chart with five points); a generated project of 300 files and 6,150 problems (check, select all,
  Fix…, plan of 3 batches); UI Studio on a folder with `website/index.html` (page shown, Ready) and on a Markdown-only
  folder ("No web application", Look again).
- Not checked by a person. Not driven: "Fix" reaching a real assistant (the hosted test checks the text sent), "Fix as
  features" in the app, the Components screen (unchanged: a component opens Problems, where Fix is).
- Not changed: a watched change still re-reads every file of the project (off the main thread).
- A project with one component gets one batch a rule however many places it has (3,000 in the generated project); its
  text for the assistant lists a line a file.
- DEC-005 is proposed, for the owner to accept: it lets the Audit start an assistant, which DEC-004 did not.
- Delivered: PR #568 (7.74.0) and PR #569 (7.74.1), releases v7.74.0 and v7.74.1. #568 left the CI builds red: the
  compiler on CI gave up on a string concatenation in `UIStudioHeader.swift` that #568 had not changed; #569 breaks it
  up. Not installed.

## Audit: layers edited in the app, problems picked from the picture — 7.75.0, 2026-12-24

Asked by the owner on 2026-12-24 after 7.74.1: layers are hard to understand and are edited as JSON; specific problems
cannot be chosen from the picture.

- [x] Editor of the layers (sheet from "Edit layers…"): what a layer is in plain words, the layers in the picture's
      order, name, pure, up/down, delete, folders moved between layers or removed, a folder typed in, the files of no
      layer by folder with "Add to layer", file counts as the layers are edited, "Save and check"; "Open the file" stays
- [x] Picture: a component or the count on a red line picks it; the other lines step back; the panel beside it lists
      the places of the pick, paged by 8, with "Fix these N…" (to the plan), "Clear" and "Every problem of <component>"
- [x] Core: one validity check for layers read from the file and edited in the app; files per layer; the edge of each
      place against the rule
- [x] Verification: package tests (350), hosted `AuditHostTests` (saving from the editor), lints at 0, Debug and Release
      builds, no expression over 0.5 s to type-check

### Review

- Driven invisibly in the Debug app: on this repository's saved check, a component picked (AI: 192 places), a line picked
  (Models/Architecture → AI: 81) and sent to the plan as one batch; on a three-file project, the proposal opened in the
  editor, saved, checked, and the picture drawn with its layers.
- Not driven: a click on the red line itself (the probe's mouse does not reach a SwiftUI tap gesture; the count on the
  line is a button and was driven), the menus "Move to" and "Add to layer", up/down, typing a folder.
- Not built: dragging a component to another layer in the picture; a layer editor that shows components instead of folders.

## Close the open features in one pull request — 7.76.0, 2026-12-24

Asked by the owner (goal, 2026-12-24): finish and close every open feature except Native Antigravity Commands, in one
pull request, production ready; close as many bugs as possible.

- [x] Audit: AI readiness of files and modules (REQ-001..004): measured section, project checks, findings, report
- [x] Development (work-in-progress) view in X-Ray and Organism (REQ-001..007)
- [x] Interactive Project Presentation (REQ-001..005): new tool tab
- [x] Project Audit: 87 criteria read against the code (59 met, 12 replaced by DEC-004/DEC-005, 16 not met); the 16
      closed in code, the 12 reworded, DEC-005 accepted
- [ ] Code Organism readable Shell view: status `implemented` was set outside MarkView; only the owner can move it
- [x] Bugs 145, 146, 148, 151, 153, 156, 159 closed (142 was closed already); the owner changed the bug process so the
      checks of a merged pull request are not required
- [x] One version bump, tests, lints, Debug and Release builds

### Review

- Built by three agents in one tree on one branch, each with its own derived-data folder and a lock around the app
  probe; a fourth read the Project Audit criteria against the code. Each feature went back for a second round on the
  criteria its first report called unverified.
- Seen in the invisible app: AI readiness on a copy of this repository (2,729 files, 12 hard files, a check under a
  minute); the presentation end to end with the real assistant (overview, topic, return, reopen) and with a scripted
  one (failed, regenerate, unattached, sources changed, the limit of three).
- Not seen in the app: the Development switch pressed in the installed app (the probe cannot click in web content;
  driven in hosted tests on the real window and page); a playing video frame; a term selected with the mouse; the
  delete confirmation; the illustration service against the real API; the Audit's turned-off rule and editor tint.
- Approved on the owner's goal, not on a separate word: the draft requirements of AI readiness and REQ-011..015 of
  Project Audit, DEC-005. The two open questions of AI readiness stay open (built as their recommended options).
- Known limits: Organism marks need the Organism analysed (its diff takes minutes on this repository); a ghost stands
  under its nearest surviving element, not at its old coordinates; the 2D Organism fallback shows no marks.

## 2026-12-25 Editable audit rules (approved by Boris)
- [x] Core: custom rules (pattern and words), folder exceptions of built-in rules, assistant suggestions and how one is applied
- [x] App: audit-custom-rules.json in the project, checks, the two assistant calls
- [x] View: Your rules, exceptions, Ask the assistant, on the Rules screen
- [ ] Tests, lint, one real assistant run on nodna, install

## 2026-12-25 Living redesign (preview first, not approved for the app yet)
- [ ] Preview on nodna: organs spread out, links go to their component, hover isolates, Security / Protection on every link
- [ ] Living stays 3D only; sequence diagrams (calls in order) belong to the Code view (Boris, 2026-12-25)

## Living 3D form in the app (approved by Boris, 2026-12-25)

- [x] Port the approved preview: bodies, typed arrows, IN and OUT, shared services, selection, panel, breadcrumbs
- [x] Scenario playback with messages; function code and protection in the panel
- [x] Filters, all on by default: connections, in and out, systems, parts
- [x] Route-file handlers are entrances; common authorization calls count as guards
- [ ] Boris looks at it in the installed app
- [ ] Code view: sequence diagrams

## Living: speed, IN / OUT panel, selectable messages (8.3.0, 2026-12-25)

- [x] Arrows of one colour share one geometry and the picture is drawn only when it changes (whole program: 5029 draw calls to 98)
- [x] System IN / OUT is a panel of its own: entrances, HTTP routes, commands, database, cache, files, network, AI, each listed
- [x] Arrows are picked within 9 px on screen, show a tooltip and open their messages with descriptions
- [x] Beads travel along the arrows; a chosen arrow names its messages
- [x] Fixed: moving from a part onto one of its arrows took the arrow away before the click
- [ ] Boris looks at it in the installed app (speed and mouse not measured there)

## BUG-175, part 2: the top level of X-Ray shows applications, services and links (approved, 8.6.0)

- [x] 1. Applications from build and deployment declarations; shared libraries apart.
- [x] 2. Services from declarations and from what the applications reach; embedded SQLite from its import.
- [x] 3. Links between applications: HTTP, messaging subjects, process spawn, shared data. Each cites a line.
- [x] 4. Living 3D keeps its look with applications as the top level; new Applications mode; Logical and Deployment
  take the same map.
- [x] Compared with the reference read: vivaa-platform 8/8 and 21/22, broker-fabric 20/20 and 71/72, MarkView 6/6.
- [x] 8.6.2: lines a first reading passed over are asked about again. vivaa-platform 22/22, broker-fabric 72/72,
  MarkView applications and connections complete.
- [x] 8.6.3: shared data (whole-database copies, bucket paths), hosted addresses, library tools; checked on nodna too.

### Review

Verified: core package tests (444), pure suites, hosted X-Ray tests, lints, Debug build, and a live run of the whole
pipeline on copies of the three repositories with screenshots of each view. Not checked: the installed app, mouse
gestures in the Applications mode.

### 8.7.1 (2026-12-27): editor type check

- The `web-bundle` job failed on the 8.7.0 merge: `markview-living.js` sorted with `Boolean(b.rated) - Boolean(a.rated)`
  (TS2362/TS2363, a new diagnostic category). Now `Number(Boolean(...))`; the order is unchanged.
- Checked: `npm run check:editor` exit 0 (319 diagnostics in 187 categories), bundle rebuilt, `LivingPageHostTests`
  2 passed, pure suites 11 passed, `qa-web-fault-tests` passed.
- Open: `hosted-tests (1)` timed out on the last two main runs in different tests (`testDeploymentSSHLocalFixture`,
  then `UIStudioSessionHostTests/testAuthenticationAndRecovery`). Not investigated.

### BUG-176 (8.7.2, 2026-12-27): Claude Code asks about linked folders

- Boris: "change it so that Claude Code does not ask; always confirm". The terminal start passed `--add-dir` for each
  linked folder; Claude Code 2.1.326+ asks about each one it was never started in, at every start.
- The linked folders now go in `--settings` as `permissions.additionalDirectories` (`terminalFolderArgs`, which replaces
  `additionalFolderArgs` in the provider protocol). Headless calls keep `--add-dir` inside `ClaudeProvider`.
- Checked with Claude Code 2.1.352 in a hidden terminal: old arguments show the question, new ones do not, and the
  session names the folder among its additional working directories (plain folder, repository with `.claude`,
  `~/.broker-fabric`, also through `zsh -c` with the app's quoting). Two hosted tests, pure suites 11, lints 0.
- A continued session (`--continue`) in a scratch folder: the old arguments ask, the new ones do not, and the folder is known.
- Not checked: the installed app's own tab (needs the reinstall).


### Toolbar without New Prototype (8.7.3, 2026-12-27)

- Boris: "remove New Prototype from the top menu, the function is already in ...". The toolbar button is gone; the command
  stays in the project menu (Prototype > New Prototype…). PR #617.
- The full hosted run (614 tests) showed one failing test left by 8.7.2: the terminal test expected `--add-dir`. Fixed in
  PR #618 (test only). CI of d1e666b4 had failed for the same reason.
- Checked: Debug build, three hosted tests of the toolbar menus and prototype routing, pure suites 11, lints 0.
- Not checked: the toolbar in the installed app (needs the reinstall).

### BUG-177 (8.8.0, 2026-12-27): UI Studio test database (DEC-016, REQ-023)

- [x] Test database beside the project's local PostgreSQL database: helper `markview-ui-studio-database.cjs`,
      `StudioDatabase`, `UIStudioSession+Database`, Environment panel section
- [x] Seed by the assistant, checked (statements, users, lookup column in the database), saved in environment.json
- [x] Secret test values keep the real length and alphabet (AUTH_SECRET of 32+ characters)
- [x] Sign-in verdict shown, no repeated repair, restoration problem in the state, 3-second wait on a sign-in wall
- [x] Picture preparation bounded for a hidden page; steps wait for React; page unloaded before a server restart
- [x] Live on a NoDNA copy: first open (People, 12 people), second open (Family tree, no assistant), Build Again x5
- [ ] Boris: installed app on the real NoDNA; "Prepare Test Data Again"; remote database message

Review: the first open costs one assistant call for the data and one automatic repair turn for the signed-in scenario
(about 4 minutes on NoDNA); later opens need none. One seed per application, not per scenario. PostgreSQL on this
computer only, projects with `postgres` or `pg`. Accounts that require a second factor cannot sign in by the form.

### Living: deployment in 3D, places and what is installed on them (8.9.0, 2026-12-27)

- [x] Map `deployment-3`: a place for every running thing, "runs on" for builders, node kind `device`; the overlay names
      the application of an element and adds an application's own stores as local (`SystemMapTests`)
- [x] `markview-living-deployment.js`: places, things, packages, routes, protocols, verdict, panel, legend; the flat board
      deleted from `markview-living.js` and `living.css`
- [x] Data and outside calls always answered; local stores, files on disk, programs on the same machine, started processes
- [x] Inside an application: parts, callers, callees, data on the place; the page receives the lines where an application
      is called (`SystemPayload.doors`)
- [x] Hosted test on a fixture project; pictures of the real page for this repository and an invented web project
- [ ] Boris: the scene in the installed app on his projects after the map is made again (one assistant pass per project)

Review: the type check and a hosted test without frames did not show three defects the pictures showed at once (names
sharing a class with the form's labels, a payload field the page does not receive, names piled on each other). The
layout follows the approved preview; big scenes put many things in rows that go back.

### The batch of 2026-12-27 is version 8.9.0 (Boris: "Version 10? It was 8.")

- [x] Version set to 8.9.0; the release v10.1.0 (no downloads) and its tag removed; v8.9.0 published from the same code
- [x] CLAUDE.md: a removed or reworked feature is a minor bump, major only for incompatible stored data or on Boris's
      word; one bump per release
- Commit messages and pull requests #620 to #625 keep the numbers they were written with (8.8.1 to 10.1.0): none of
  them was released.

### BUG-180: the Deployment scene misplaces things of a real web project (8.9.1, 2026-12-28)

- [x] Deployment files: scripts read with their one-line shell functions expanded; build files named by suffix
- [x] Map `deployment-4`: a cloud project is a place, `stage` for development and test things, the names of the
      application map given to the assistant; the join by a declaring file; test databases never the service in use
- [x] Scene: zone "Development and tests", test helpers on the CI service, started programs on their application's
      place, "Files on disk" only where code writes files, an empty nested place as a thing, spacing by name width
- [x] Package tests (460), hosted tests, three real assistant passes on Boris's project with pictures of the real page
- [ ] Boris: the scene in the installed app (the map of a project is made again on its next analysis)

Review: three assistant passes gave three different sets of names and the same structure, which is what the scene
needs. Not solved and reported: the database reached by a connection string and the hosted database product named in
the deployment files stay two things; development scripts counted to the backup application by the application map.

### UI Studio: one open pull request collects the changes (8.10.0, 2026-12-28)

Decided by Boris (2026-12-28): the third way of DEC-017 of `markview-ui-studio`, and his three answers: (1) the working
tree stays on its branch, the pull request's branch is built beside it; (2) a change is committed as soon as it is
applied, Undo is one more commit; (3) no switch of its own: on whenever the GitHub integration is on. Recorded as DEC-018.

- [x] Active only when the GitHub integration is on, the window knows the signed-in account and the project has a GitHub
      repository it pushes to. Otherwise UI Studio behaves as before (the files change in the working tree) and says
      nothing.
- [x] The working tree, its branch and its index are never switched or touched by a change. The branch
      `ui-studio/<date>-<n>` starts at the commit the working tree is on and is built with git's plumbing through a
      temporary index: a commit is the branch's tree with the files of the change as they are in the working tree.
      The pull request goes into the branch the working tree is on (that branch must be on GitHub).
- [x] Every applied change is one commit holding only the files of that change; the message is the request and the
      names of its checks with their result. Undo is one more commit. Nothing under `.dde/` and no ignored file is added.
- [x] After a commit: push. The first push opens the pull request; later pushes add to it. The pull request is found by
      its branch, kept in `.dde/studio/handoff.json`, so the same one continues after the tab or the app was closed.
- [x] UI Studio header: "Pull request #N · k changes" opens it; a history row shows its commit. A failed commit, push or
      pull request is shown with its reason; the change stays applied and the next change tries again. A change is never
      blocked by git.
- [x] The pull request was merged: the next change fetches and fast-forwards the working tree's branch (files whose
      content is what was merged are no obstacle), then starts a new branch. Closed without a merge: a new branch. A
      step that is refused is said with git's reason, and the new branch starts from the commit the tree is on.
- [x] `StudioWindowServices` gives the session the repository to push to and tells the Git panel a branch changed.
- [x] Hosted tests on a repository with a remote and a stand-in `gh`: first change (branch beside the tree, commit of
      only its files beside an unrelated modified file, push, one pull request), second change (second commit, no second
      pull request), undo (third commit), an ignored file and `.dde/` stay out, a refused push (change stays, reason
      shown, the next change pushes both), a merged pull request (branch fast-forwarded, new branch, new pull request),
      integration off (the window gives no repository); one session run from the request box to the commit.
- [ ] One real run on a throwaway GitHub repository: not done. The token of this machine cannot delete a repository, so a
      throwaway one would have stayed in the account; the form of the real `gh pr list` answer was read from GitHub
      instead (a merged pull request and a branch without one). The first real pull request is Boris's own session.
- [ ] Boris: a session in the installed app on a project with the GitHub integration on.

Review: the engine (`StudioHandoffGit`) never touches the working tree's branch or index while it collects changes;
only bringing the branch up to a merged pull request moves it, the way a pull does. The first test run found a real
defect: the ignored file went into the commit, because `git check-ignore -z` needs `--stdin` and its failure read as
"nothing is ignored". Each path is now asked alone, and a path git cannot judge stops the commit. Tests:
`UIStudioHandoffHostTests` (6), `UIStudioSessionHostTests.testSessionCollectsItsChangesInAPullRequest`, and the UI Studio
session, lifetime, tool tabs and GitHub checkout classes (58 tests, 0 failures); package tests; pure tier 11 of 11.

### BUG-181 and BUG-182: one database drawn twice; the Deployment tab behind the scene (2026-12-28, building)

Boris, 2026-12-28: "why both PostgreSQL and the provider? ... should the Deployment tab not reflect what we worked out
in the deployment?", then "do it" to the two proposals below. Two pull requests, one release.

BUG-181 (`fix/BUG-181-database-and-its-provider`):
- [x] `SystemMap.Service`: `product`, `host`, `hostEvidence`; a line that does not prove the provider drops it.
- [x] Inventory and boundary prompts: one service for each separate server store; its product and its provider.
- [x] `prove`: a statement about the provider's data is a statement about the store; a provider nothing else reaches
      is no service.
- [x] `overlay`: a store with a provider stands on a place named after it (an existing place of that name is used).
- [x] The stored map is made again (a version in its signature); the deployment prompt lists product and provider.
- [x] Living, applications and services: a store says its product and provider.
- [x] Package tests for each rule; one real run on a project with a managed database, and on two other projects.
- [x] Found by the real run and fixed: a comment proved a wrong provider (a comment is no proof); the same project came
      back with other application names and the stored Deployment view lost them (the inventory keeps the names of
      the last reading); a service that is no store stands on its provider's place too; the provider's place is not
      counted among the places the program ends up in.

Result of the real runs (real assistant, copies of three projects): the project of the report has its application
database on its provider's place and the sign-in database with the sign-in service on the identity provider's; this
repository's own relay cache went onto its provider's place (the line reads the provider's variable); the third
project has no provider and came out as before. Not done: two stores of one engine and a statement that names only
the engine.

BUG-182 (`fix/BUG-182-deployment-tab-from-the-scene-model`):
- [x] The model of the scene moves into a module of its own (`markview-deployment-model.js`); the scene draws from it
      unchanged.
- [x] The tab draws its columns from the same model: builders on the place they run on, packages, where they are
      kept, where it runs, the outside world, development and tests apart; programs on the same machine and files on
      disk on their place. The columns are named as the zones of the scene.
- [x] The tab asks for the code map by itself (files on disk are only known from it).
- [x] Page tests of the tab on the model; `npm run check:editor`, bundle rebuilt.

Decisions of mine, to tell Boris: the tab is kept (my recommendation, he did not object); documentation is not read
for the provider (he did not answer; the stricter choice).

### BUG-183: the audit measures generated files kept in the repository (2026-12-28, building)

Boris, 2026-12-28: "the audit must not check generated files, such files are often huge", "generated files are
sometimes added to git", "you need to analyse that files are generated".

- [x] Evidence: the run of the day measured a committed types file of 13,551 lines (11 of 513 problems).
- [x] `AuditSource.saysGenerated`: the statement of a generator in the comment a file opens with.
- [x] `.gitattributes` `linguist-generated`, one `git check-attr` for the listing.
- [x] `readFiles` leaves such files out and names them (`Files.generated`); the audit of a change does too.
- [x] The external tools: findings in a generated file are left out.
- [x] Package tests and hosted tests; the app's reading on four real projects (it removed one statement:
      `Generated from <a document>` heads hand-kept translation catalogues).
- [x] Build, lints, pull request (no version bump: one release with the UI Studio start fix of the same day).

Not written, said to Boris: a rule from the build (a script that writes the file) has no real case in his projects.

### BUG-184: UI Studio does not read the output of the start command (2026-12-28, building)

Boris, 2026-12-28: "it runs npm start and does not look at the output at all, and the instructions are there". The
project is on another computer, so its output is not here. His decision: MarkView runs what the output asks for by
itself.

- [x] `StudioStartAdvice`: the assistant reads the output of a start that did not come up (the server ended, went
      quiet without an address, printed no address in time, or the packages did not install) and answers one of:
      commands to run first and/or another start command, wait, or "needs the person" with the reason.
- [x] The session runs the commands in the application's folder with the server's own environment (simulated
      services, the test database), shows their output, and starts again; at most four readings a start, and a step
      that was already done is not done again.
- [x] A fixed refusal, whatever the assistant says: administrator rights, recursive deletion, repository resets and
      pushes, a script piped from the network, signing in, deploying or publishing, dropping or resetting data.
- [x] A server that printed something and then went quiet is read after 30 s instead of 3 minutes; "wait" keeps
      waiting.
- [x] The state line says what is being done; a start that needs the person says why in plain words.
- [x] Hosted tests on the session's path with a stand-in assistant; the prompt run with the real assistant on
      invented outputs, several times each.
- [x] One release with BUG-183: 8.12.0 (one version bump, minor).

