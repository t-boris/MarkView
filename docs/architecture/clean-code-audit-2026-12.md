# Clean Architecture and Clean Code audit, December 2026

Reviewed: `main` at `8c8cd6a8` (MarkView 7.66.2), 2026-12-22.
Scope: 673 Swift files of the app and the core package (about 219,000 lines), about 45,000 lines of first-party JavaScript
(`MarkView/Resources/Editor/js`, without `editor.bundle.js` and `vendor/`), the tests, and the lint rules.
Standard: pragmatic Clean Architecture (the dependency rule points inward, policy is free of UI and I/O, use cases have one
entry point and ports) and Clean Code with conventional thresholds (cyclomatic complexity 10, function 50 lines, 5 parameters).

This document is a backlog source, like [`architecture-review-2026-11.md`](architecture-review-2026-11.md). Every finding has an id,
a severity, an effort (S = up to a day, M = several days, L = weeks, in steps), evidence, and an acceptance count that must reach
zero or a stated number. Section 8 lists the decisions that are the owner's. Nothing here is `verified`.

## 1. How this was done, and its limits

Three stages, cheapest first:

1. **Measurement** with tools, all run locally and none added to the repository or to CI:
   `lizard` 1.26 (complexity, length, parameters per function, Swift and JavaScript), `jscpd` 5.4 (textual duplication),
   Periphery 3.8 (unused code, needs a build), SwiftLint 0.65 with its default rule set, ESLint with 16 core rules,
   `tools/lint/domain-dependencies.py`, `tools/lint/architecture-lint.sh`, and `git log` for change frequency.
2. **Ranking** by hotspot score: commits since 2026-11-15 multiplied by the summed complexity of the file.
3. **Reading**: eight parallel read-only passes, one per slice (Cockpit; Architecture, X-Ray and Code Organism in Swift;
   first-party JavaScript; the application shell and the bridge; the AI layer and the feature lifecycle; UI Studio, QA,
   Prototype and Browser; cross-cutting concerns; tests, lint rules and the remaining domains), each starting from the
   hotspots of its slice and judging against one rubric.

Limits:

- **Nothing was run or profiled.** The only build was the one Periphery needs. Every statement about runtime behaviour is
  "by reading" and says so.
- The reviewers confirmed their own findings against the code they cite. The author of this document re-read the code behind
  the eight findings of section 5 only. The other findings are as reported by the pass that made them.
- Each pass lists what it did not read; the largest gaps are named at the end of each slice in section 7.
- Counts are `grep`, `wc` and tool output at the commit above. Line numbers will drift; the symbol beside each is the stable reference.
- Periphery's raw result is not a finding list (see section 3).

## 2. Verdict

The architecture work of November held: all 29 structural rules pass, there are no cycles between domain folders, child
processes, assistant calls, logging and file writes each have one implementation, and `WorkspaceManager` went from 5,851 lines
to 777 with a real composition root (`WindowComposition`). The reviewer of the shell confirmed that this is a decomposition and
not a move behind a protocol.

What is not clean today is one level down, inside the features, and it is the same shape in almost every one of them:

1. **The feature's "session" or "store" is the feature.** One main-actor `ObservableObject` holds the view state, the use cases,
   the prompts, the parsing, the persistence and the process or page it drives. When it reached the 2,000-line cap it was cut
   into `+Extension` files or into "parts" that hold a back-reference and share all of its state.
2. **Use cases have no address and no ports**, so they are tested through the app. 41% of `Models/` is Foundation-only code that
   lives in the app target; 558 tests need the hosted app against 273 in the package.
3. **State and decisions are strings.** Statuses, step keys, node kinds, commands and reasons are compared as literals; in
   Cockpit the supervisor's policy reads the wording of an agent's message.
4. **Assistant answers are untyped** on the largest path (the feature lifecycle), with silent defaults written to disk.
5. **The same idea is implemented several times in different shapes** (starting a dev server, reading source code, running git,
   laying out the organism, mapping assistant progress). Textual duplication is 0.16%, so no copy-paste tool sees it.
6. **Program text lives in string literals**: about 2,900 lines of JavaScript inside Swift, with hand-kept twins that must agree.
7. **The JavaScript has no module system**, and its two largest files are single closures of 9,385 and 4,571 lines. They are
   the first and second hotspot of the whole repository.
8. **Clean Code is not measured at all**: no rule covers function size or complexity, and the one size rule (file length) is
   met by fitting to the cap.

Scorecard:

| Question | Assessment |
|---|---|
| Dependency rule between domains | Good. 0 back-edges, 0 cycles, enforced by lint. |
| Dependency rule inside a feature (policy free of UI and I/O) | Weak. Sessions and stores fuse both; few ports outside QA, Deployments and the providers. |
| Single responsibility of types | Weak for the main type of each feature; good for value types and pure deciders. |
| Use cases with one entry point | Weak. Flows are closures of 150 to 250 lines inside stores. |
| Testability without the app | Partial. Pure deciders are tested; the code that applies their decisions is not. |
| Function size and complexity | Weak. 1,111 Swift functions above complexity 10, 34 above 50; 123 longer than 100 lines. |
| Typed state | Weak. Strings for statuses, keys, kinds and commands in every feature. |
| Error handling | Weak. Failures become `nil`, `""`, `[:]` or one overwritable message. |
| Textual duplication | Good. 0.16% Swift, 0.18% JavaScript. |
| Structural duplication | Weak. See theme 5. |
| JavaScript structure | Weak for Code Organism and X-Ray views; good for the process graph and the pure organism modules. |
| Tests as a design | Weak. Long scripts, 529 sleeps, test doubles compiled in with a build flag. |

## 3. Measurements

| Measure | Swift | JavaScript |
|---|---|---|
| Files / lines | 673 / about 219,000 | 60 / about 45,000 |
| Functions | 11,765 | 5,057 |
| Complexity above 10 | 1,111 | 386 |
| Complexity above 25 | 209 | 107 |
| Complexity above 50 | 34 | 30 |
| Longer than 50 lines | 510 | 253 |
| Longer than 100 lines | 123 | 123 |
| More than 5 parameters | 334 | 16 |
| More than 8 parameters | 101 | 1 |
| Textual duplication | 0.16% (21 clones) | 0.18% (7 clones) |

File size (Swift, app and package sources): 136 files above 500 lines, 36 above 1,000, 12 above 1,500, 5 between 1,984 and 2,000
(the lint cap is 2,000).

Worst functions:

| Function | Complexity | Lines |
|---|---|---|
| `XRayCommand.parse` | 209 | 287 |
| `renderDetails` (`markview-architecture-details.js`) | 170 | 259 |
| `CommandPolicy.classifySegment` (core package) | 148 | 154 |
| `atlasAnatomy` (`markview-organism-atlas.js`) | 129 | 254 |
| `placeSceneLabels` (`markview-organism-scene.js`) | 119 | 469 |
| `StaticDependencyTracer.stripLexicalTrivia` | 112 | 294 |
| `CodeAndXRayCoordinator.perform` | 87 | 213 |
| `QANativeTree.render` | 77 | 159 |
| `CockpitFeasibility.evaluate` | 74 | 307 |
| `QARunner.check` | 74 | 209 |
| `createScene` (`markview-organism-scene.js`) | 8 (plus 67 nested functions) | 4,571 |

Other counts:

- SwiftLint default rules: 423 `cyclomatic_complexity`, 360 `function_body_length`, 181 `file_length`, 158 `type_body_length`,
  131 `function_parameter_count`, 164 `large_tuple`, 65 `nesting`, 47 `force_try`. The 15,267 `line_length` and 2,031
  `identifier_name` reports are style and are not findings here.
- ESLint core rules on first-party JavaScript: 783 `no-var`, 175 `no-unused-vars` (overstated: many are globals used from
  sibling files), 109 `eqeqeq`, 56 `no-empty`, 32 `no-shadow`. No `eval` or `new Function`.
- `try?` 1,277, `try!` 48, `fatalError(` 7, `@unchecked Sendable` 40, `asyncAfter` 20, `Thread.sleep`/`usleep` 11.
- 87 `ObservableObject` types with 548 `@Published`; the largest are `GitHubStore` 39 (in the file), `CockpitSession` 33,
  `StudioSession` 30, `PrototypeSession` 28.
- In `MarkView/Models` (465 files): 46 import AppKit, 12 SwiftUI, 12 WebKit. In `MarkView/Views`: 24 `FileManager.default`.
- Lint: all 29 rules hold; the remaining allow-lists are `silent-decode` 59 sites and `atomic-write` 3.

**Unused code (Periphery).** 1,155 raw candidates, not all real: 721 are "assigned but never read" properties (not classified;
many are fields of decoded models), and every welcome backdrop is reported unused although the backdrops are found through
their registry. Candidates worth a look after that: 91 unused instance methods, 31 static methods, 123 unused parameters,
77 unused properties, and about 20 unused types outside the backdrops, among them `AIJob`, `EvidenceLink`, `Diagnostic`,
`DocumentTemplate`, `CompletenessEvaluation` and `BlockExtractionResult` in `SemanticModels.swift`, and `MarkViewApplication`,
`DDEIndexerRunner` and `MarkdownDocument` in `MarkViewApp.swift` (the shell pass found the same three by reading).
By area: core package 395, `Models/Architecture` 121, `Models/Shared` 80, `Models/Cockpit` 72. None of these was confirmed
one by one.

## 4. Hotspots

Score = commits since 2026-11-15 multiplied by the summed complexity of the file's functions.

| Score | Commits | Summed complexity | File |
|---|---|---|---|
| 108,375 | 25 | 4,335 | `Resources/Editor/js/markview-organism-view.js` |
| 54,076 | 22 | 2,458 | `Resources/Editor/js/markview-organism-scene.js` |
| 25,232 | 16 | 1,577 | `Resources/Editor/js/markview-organism-model.js` |
| 15,776 | 32 | 493 | `Models/Cockpit/CockpitSession.swift` |
| 13,833 | 29 | 477 | `Models/Architecture/ArchitectureStore.swift` |
| 13,014 | 54 | 241 | `Models/Workspace/WorkspaceManager.swift` |
| 12,138 | 42 | 289 | `Views/Workspace/ContentView.swift` |
| 10,735 | 19 | 565 | `Models/UIStudio/UIStudioSession.swift` |
| 9,170 | 35 | 262 | `Views/Workspace/EditorView.swift` |
| 8,352 | 9 | 928 | `Resources/Editor/js/markview-organism-atlas.js` |
| 8,120 | 10 | 812 | `Packages/MarkViewCore/.../OrganismAnatomyAnalyzer.swift` |
| 7,871 | 17 | 463 | `Models/Lifecycle/FeatureAI.swift` |
| 7,011 | 19 | 369 | `Views/Workspace/FileTreeView.swift` |
| 5,835 | 15 | 389 | `Models/Cockpit/CockpitRun.swift` |
| 5,397 | 21 | 257 | `Models/Architecture/CodeAndXRayCoordinator.swift` |

`WorkspaceManager.swift` scores high on commits alone: most of them are the November extraction itself.

## 5. Fix first: defects found on the way

These are not architecture work. Each was re-read in the code by the author of this document; none was reproduced by running.

| Id | Sev. | Eff. | Defect (by reading) | Evidence |
|---|---|---|---|---|
| W1 | high | S | "Close All", "Close Others" and "Close Tabs to the Right" close modified documents without the save question, and do not end the terminals, browser sessions and (for Close Others and To the Right) UI Studio sessions of the tabs they close. Only `closeTab(at:)` and `closeDocuments()` ask and release. | `TabsController.swift` `closeOtherTabs` (475), `closeTabsToRight` (481), `closeAllTabs` (495); callers `TabBarView.swift:114, 213, 216, 224` call them directly |
| L2 | high | S | The bug intake takes the next `BUG-nnn` before it waits for the assistant (up to minutes) and writes afterwards with a call that replaces an existing file; `FeatureStore.createBug` (the `markview_create_bug` tool, UI Studio) takes its number from the same folder meanwhile. Two reports can get one id. | `FeatureIntake.swift` `newBug`: id at 293, `await structured` at 316, `front.writeFile` at 339; `FeatureStore.createBug` 644-650 |
| X1 | high | S | Three read-modify-write functions read a text file with a default for failure and write the result back, so a file that exists but cannot be read or is not valid UTF-8 is replaced by only the new entry: a feature's `discussion.md`, the repository's `.gitignore`, and the person's `~/.ssh/known_hosts`. | `FeatureStore.appendDiscussion` (721-727), `GitClient.ignore` (466-473), `DeploymentExecutor.trust(lines:)` (210-219) |
| C4 | high | M | A change to the Cockpit run record waits for a Bool flag by sleeping 50 ms at a time and is dropped without an error when the wait runs out. | `CockpitExecution.swift` `updateRecord` 649-653 (`mutatingRecord`, 22 uses) |
| W6 | medium | S | The Finder Quick Action poll starts once at launch and stops when the last window closes; nothing starts it again, so a request made with no window open waits until the next launch. The two comments beside the start and the stop contradict each other. | `MarkViewApp.swift:113` (only `start`), `WindowSessionController.swift:187` (`stop`) |
| J8 | medium | S | One of four sanitizer guards fails open: the selection-result popup inserts assistant output rendered with raw HTML enabled when `window.sanitizeMarkdownHTML` is missing; the other three sites fall back to escaped text. | `markview-find.js:150-153` |
| J12 | low | S | Page errors are reported to the app twice: two files of the same bundle register `error` and `unhandledrejection` listeners that both post `jsError`. | `markview-early.js:11, 21`; `markview-bridge.js:39, 51` |
| C7 | low | S | The Cockpit pause card has a "Resume" button that sends a command the executor refuses (`control` accepts only pause, stop and retry). It is unreachable today because nothing produces the action that shows it. | `CockpitDeliveryViews.swift:260`; `CockpitExecution.swift` `control` 265-266 |

## 6. The patterns behind the findings

The 95 findings of section 7 are mostly instances of ten patterns. A fix for a pattern is worth more than a fix for an instance,
and each pattern can be held by a ratchet once its first instance is fixed.

**P1. One type in many files.** The main type of a feature holds view state, use cases, prompts, parsing, persistence and the
process or page it drives; at the size cap it was cut into extension files or into "parts" that share its state through a
back-reference. Instances: `CockpitSession` 2,774 lines in 4 files (C2), `StudioSession` with nine `unowned let session` parts (S1),
`FeatureAssistant` about 3,000 lines in 5 files (L1), `ArchitectureStore` 1,999 lines (A2), `ResearchJobs` 1,796 lines in 3 files (R2),
`TerminalSession` (R1), `EditorView.Coordinator` (W2), `FeatureStore` (L7), `QARunModel` (S9), `PrototypeSession` (S6),
`markview-organism-view.js` (J1), `createScene` (J2). Measure: lines of a type summed over its files and extensions; `@Published` per type (X10).

**P2. Use cases without an address or ports.** The flow of one operation is a closure of 150 to 250 lines inside a store, calling
files, processes and the assistant directly, so it runs only inside the app. Instances: C3, S4, A1, A7, R2, L12, W4, S8, C12.
Consequences: T1 (41% of `Models` is Foundation-only yet in the app target), T2 (22 `#if MARKVIEW_HOSTED_TEST_HOST` seams), X8 (10
statics set only by tests), L4 (the lifecycle's 23 assistant calls cannot take a fake), T3 (hosted test scripts with 529 sleeps).
The models to copy exist: `QARunner` with `QACheckMachine`, `DeploymentExecutor` with its factory, `DiscussionsHost`, `PollingScheduler`.

**P3. State and decisions as strings.** Statuses, step keys, node kinds, commands, outcomes and reasons are literals compared in
many files. Instances: C1 (why a run is paused), C6 (the supervisor's remedy chosen from words in an agent's message), C7, L8, L9, A9,
S11, R4, X7, W10, W12. Measure: `(status|state) == "literal"` (about 90), `kind == "literal"` (about 100 in X-Ray).

**P4. Untyped assistant answers and tool arguments.** About 500 uses of `[String: Any]` for the app's own schema-validated answers
and MCP arguments, with empty defaults written to disk, while `AIOperation where Output: Decodable` exists. Instances: X3, L3, L10,
A8, W8, J5 (the bridge contract types the envelope and stops at `action` for 112 actions).

**P5. One idea, several implementations.** Starting a dev server twice (S2); four declaration tables, three import resolvers, two
Myers diffs and two diff parsers for source code (A3); six git runners (A4); two layout engines (A5); three progress mappers and
three usage accountings (S5); three element pickers (S7); three JSON salvage routines (L11); eight "go on from step N" transitions
(C5); four approval gates (C10); seven copies of one operation template (A1); five of another (R4). Copy-paste detection reports 0.16%
because the copies differ in shape, so only reading finds them.

**P6. Program text in string literals.** About 2,900 lines of JavaScript and Node inside Swift (S3), 580 lines of JavaScript inside
a JavaScript template literal (J9), prompts and JSON schemas inside methods (L1, A2, C12). None of it is linted, type-checked or
tested in its own language, and three pairs of twins must agree by hand.

**P7. Failures that leave no trace.** A failure becomes `nil`, `""`, `[:]`, a dropped change or one overwritable message, and
the caller carries on. Instances: X1, X2, X4, L6, A11, A4, C4, C8, J12. Three quarters of the 1,236 `try?` are harmless; the cost
is that the roughly 45 that discard a write look the same.

**P8. Waiting by sleeping.** 32 hand-written sleep loops outside `PollingScheduler`, a Bool used as a lock, and seven fixed delays
that stand in for a completion signal (X5, C4, C8, W10, R1).

**P9. JavaScript without modules.** 48 files concatenated into one scope, views that take over the page by wrapping each other's
global entry points, 156 `typeof` guards and a 602-entry type-error allowance (J3, J4, J7, J11). The build tooling for the step to
real modules is already in the repository.

**P10. Rules that are met without the design changing, and properties nobody measures.** The file-size cap is fitted to
(five files at 1,984 to 2,000, long lines and joined statements to stay under it: A2, A6, T6); two rules are cleared by a comment
(116 sites); nothing measures function size, type size, UI imports in `Models`, published state per type or the share of tests
that need the app (T7). `CLAUDE.md` states edit counts that no longer hold: a tool is 4 to 7 edits, not 2 (W7); a bridge message is
6, not 4 (W8); an MCP tool has no line at all (L10); two paths in it are stale (W6, T8).

## 7. Findings by slice

Each entry: id, severity, effort, category, then evidence, fix and acceptance count. "Keep" lists what is well made in the slice and should stay the model; "Not examined" lists what the pass did not read.

### 7.1 Cockpit

Slice numbers: 101 functions CCN>10, 49 longer than 50 lines; CockpitSession = 2,774 lines in 4 files, 98 functions, 33 @Published.

**C1** · critical · L · state

Pause reason never stored. `CockpitRun.Status.paused` covers 9+ situations; rebuilt by `CockpitPauseHandoff.make` (CockpitRecoveryAndSubstitution.swift:1086-1316, CCN 66, 231 lines) from step statuses, six optional fields and substring checks on reason text (:1280, :1308 `contains("fix bugs is off")`, `contains("limit")`). Three more derivations: `CockpitRunPhase.init` (Views/Cockpit/CockpitRunList.swift:13-27), `CockpitAutopilot.pauseKey` (CockpitAutopilot.swift:34-43), `CockpitPauseHandoffCard.actionRow` (CockpitDeliveryViews.swift:180-282, CCN 63). Persisted `pauseHandoff` set at 9 sites wins over derivation. Fix: `enum PauseReason` with payloads stored in CockpitRun; make() becomes total switch. Accept: `contains("` in make = 0 (today 4); `status = .paused` without reason = 0. Related bugs: BUG-143/146/148/149/150.

**C2** · critical · L · responsibility

`CockpitSession` one type in four files (1,593 + 822 +Recovery + 208 +Conversation + 151 +Autopilot), 34 `tasks.store` keys, internal vars only so extensions reach them (:77 decidedPauses, :83 reconcilingRunID, :97 reviewedExecutions). 13 responsibilities (plan editor, draft store client, planner prompt builder, feasibility cache, launcher, step executor `perform` :584-738, managed gate :1322-1403, recovery, conversation, autopilot, notifications, navigation, opening results). Seven busy flags act as ad-hoc mutual exclusion. Fix: extract CockpitPlanEditor, CockpitStepRunner, CockpitRunController; session = facade. Accept: @Published <= 12 (today 33); lines <= 800.

**C3** · high · M · use-case

Step pipeline `CockpitSession.perform` (:584-738, CCN 57, 155 lines) lives in the window's ObservableObject; 82 `execution?.` reads; `CockpitWindow` port leaks `NSWindow?`, `FeatureStore`, `QAModel`. Hosted tests call pure deciders (CockpitRecoveryPlanner 22x, CockpitAutopilot 34x) but never the glue: handleStepFailure 0, reconcileInterruptedRun 0. Fix: CockpitStepRunner with ports StepAgentRunning, DeliveryProbing, QARunning, RunJournal, FeatureMarking. Accept: tests driving a failed step through fakes >= 1 per CockpitRecoveryDecision case (today 0); concretes in CockpitWindow = 0 (today 3).

**C4** · high · M · state

Run record has nine writers; `CockpitExecution.mutatingRecord` Bool (22 uses) with 50 ms sleep-poll as lock (:649-652, :352, :453-462); `updateRecord` drops the change silently after 30 s (:653). `CockpitRunStore.save` from 9 sites; `load` also mutates (prepareAfterRestart, interruptStoppedMembers, CockpitRunStore.swift:22-30); seven `(try? load) ?? run` stale fallbacks. Fix: one `CockpitRunJournal` per run id owning memory + file. Accept: mutatingRecord = 0 (today 22); save sites outside journal = 0 (today 9); `?? run` = 0 (today 7).

**C5** · high · S · duplication

Eight "go on from step N" transitions in CockpitRun.swift (start 225, continueAfterInterruption 653, continueManaged 725, creditVerifiedInterruptedStep 754, retryVerifiedCleanInterruptedStep 786, applyDelegatedSubstitution 811, applyRevision 881, resumeWithApprovedWrite 908) each reset a different subset of flags; three leave pendingWriteApproval, two lack a status guard. pauseAtBoundary/resumeAtBoundary/retryPrerequisite (:479-511) have callers only in tests. Fix: one private `reenter(at:...)`. Accept: `status = .running` assignments <= 3 (today 10); mutating funcs with no app caller = 0 (today 4).

**C6** · high · M · types

Supervisor policy reads prose: `evidenceSupportedRemedy` (CCN 72, 11 params, :462-627) picks remedy from substrings ("lint", "timeout", "flaky"), backed by ~330 lines of home-grown tokenizer/stemmer (:646-978); `CockpitStep.verifiesCI` infers from title words in two languages (CockpitPlan.swift:232-240); `CockpitFeasibility.requires*` phrase lists (:494-538); verdict strings built with prefixes and parsed back (CockpitReconciliationAndCompletion.swift:393, 468, 721, 955). Fix: require typed failureCause, planner emits step capabilities, typed DeliveryGap. Accept: `contains("` in CockpitRecoveryAndSubstitution.swift = 0 outside legacy decoder (today 15); `hasPrefix("` on verdict strings = 0 (today 2).

**C7** · high · S · types

`CockpitExecutionState.status: String` compared with literals at 30 sites (12 in views); two vocabularies mixed in `CockpitRunPhase.init`; `control(_ command: String)` accepts pause/stop/retry but pause card has `Button("Resume") { session.control("resume") }` (CockpitDeliveryViews.swift:260) which would always throw (currently unreachable: nothing produces `.resumeRun`/`.pausedByUser`); agents looked up by display name at 9 sites. Fix: enums CoordinatorStatus, RunCommand. Accept: quoted status literals = 0 (today 30); `control("` = 0 (today 9).

**C8** · medium · S · duplication

Four copies of stop-then-poll with different deadlines (+Recovery:681-691 100x100ms; :469-473; :505-509; CockpitSession.swift:1516-1519 150x200ms no forced shutdown); `returnToVerification` polls 60 s then `guard else { return }` (:1547); three 5 s UI polls (:919-943). Fix: `CockpitExecution.stop() async -> Bool`, `nextRecord(where:)`. Accept: `for _ in 0..<N ... Task.sleep` loops in CockpitSession*.swift = 0 (today 8).

**C9** · medium · M · use-case

Owner actions decided in three layers: `recommendedActions:` literals at 18 sites; cause-to-actions switch written 3 times; card `actionRow` (CCN 63) re-decides with 6 boolean locals; autopilot consults the same list; `CockpitPlanScreen.approvalBar` (CCN 42) reads status strings. Fix: pure `CockpitOwnerActions.available(run:live:)`. Accept: literal sites = 1 (today 18).

**C10** · medium · S · duplication

Approval gate written four times (CockpitSession.swift:398-421 start, :757-776 revisionApproval, :1200-1217 approveDraft, +Recovery:784-808). Fix: one `approve(plan, at:, intent:, confirmations:)`. Accept: `CockpitApproval(plan:` user-approval sites = 1 (today 4).

**C11** · medium · S · function

Step result travels as 13 loose parameters (`CockpitRun.complete(...)`, CockpitRun.swift:249; `completeCurrent` CCN 41 with three interacting booleans; `goesOn` six-term boolean :309); mapping from CockpitHostResult repeated 4 times; `diagnose` 17 params, `planPostVerification` 12; `CockpitFeasibility.evaluate` (CCN 74, 307 lines) = ten independent rules inlined; `CockpitExecution.start` CCN 64. Fix: pass StepOutcome; `enum AfterFailure`; RecoveryContext struct; rule functions. Accept: functions with > 6 params in Models/Cockpit = 0 (today >= 8); max CCN in CockpitFeasibility.swift <= 15 (today 74).

**C12** · medium · M · responsibility

`CockpitAgentAttempt` configured by 13 closures (:160-171) plus 11 settable fields set one by one (CockpitSession.swift:656-694); `run` (137 lines) inlines the agent prompt (:261-286) between PTY and watchdog; `finish` (:356-427) tears down and applies policy; read-only rule computed twice; stale contradictory comments (:205 vs CockpitSession.swift:539). 26 commits. Fix: `StepBrief` value with pure prompt(); pure `StepVerdict`; one `StepEvents` protocol. Accept: closure params <= 1 (today 13); prompt snapshot test without TerminalSession = 1 (today 0).

**Keep:** CockpitStepPulse (pure, injected now); CockpitRun value type with guarded mutating transitions; CockpitFeasibility evaluate/probeEnvironment split; pure deciders returning decision enums; CockpitRunStore on SchemaVersionedStore.

**Not examined:** CockpitTelemetry.swift (1,009 lines), most of CockpitManagedRun/Plan/Conversation/Planning/Supervisor, CockpitPlanScreen.swift (944), Go runtime, hosted Cockpit tests (6,222 lines, searched only).

### 7.2 Architecture, X-Ray and Code Organism (Swift)

Slice numbers: 1,341 functions, 266 CCN>10, 63 >25, 15 >50.

**A1** · high · M · use-case

`CodeOrganismStore.swift` (1,819 lines): seven operations repeat one template (build 273-348, compareRevisions 353-426, selectSnapshot 430-471, captureLocalSnapshot 475-522, importTrace 551-595, selectRecording 599-660, compareRecordings 664-718: bump generation, flag, Task + Task.detached, guard ticket, switch). `applyLoadedSnapshot` (991-1038) takes 12 params, 9 are fields of `LoadedPayload`. Use cases are `private nonisolated static ...OffMain` functions (1040-1775, ~735 lines). Phase = three booleans (loading/building/importing). `build(mode: String?)` compares `mode == "commit"`. Store depends on bridge type `XRayCommand.OrganismMappingSave`. Fix: one `run(key:phase:work:onSuccess:)`; Phase enum; move OffMain functions to a package `CodeOrganismWorkspace`. Accept: `self.applyLoadedSnapshot(` sites 7 -> 1; `nonisolated static func .*OffMain` = 0; params <= 3.

**A2** · high · L · responsibility

`ArchitectureStore.swift` 1,999 lines (1,998/1,990/1,994/1,999/1,999 over last five commits), 29 commits, hotspot 13,833: store + two persistence paths + scan merge (17-argument ArchitectureSnapshot init 275-291) + assistant call with disk cache and SHA256 key (`xrayCall` 641-692) + prompts and JSON schemas as [String: Any] (522-620, 731-863) + automatic pipeline with watcher/scheduler (1178-1350) + payloadJSON (1659-1722). Compression to stay under cap: 21 lines over 140 columns (longest 245), joined statements (152, 1691), orphaned doc comment at 126. Sub-stores reach back via 15-member `ArchitectureHost` (130 host.* calls across four files). Fix: extract XRayAssistant, DeploymentMapper/ClusterNamer, SnapshotRepository, AutomaticCodeAnalysis, XRayPagePayload. Accept: lines <= 900; `"type": "object"` 7 -> 0; SHA256/JSONSerialization = 0.

**A3** · high · L · duplication

Several independent source-code readers: four per-language declaration regex tables in the app (ArchitectureScanner.functionPatterns 619-634, XRayDigest.declarationPatterns 262-275, XRayContent.codePatterns 95-104, CodeNavigator.definitionPattern CodeNavigation.swift 159-189) plus package `StaticSymbolExtractor` (1,466 lines; detectCFamilyDecl CCN 64, detectJSTSDecl 58, extractBraceSymbols 50, detectRustDecl 49) and extractors in OrganismModelBuilder (591-733). Three import resolvers (ArchitectureScanner.swift 922-997 CCN 37; OrganismModelBuilder.resolve*Imports 949-1229; StaticImportParser StaticSymbolIndex.swift 504-644); JS extension list copied (ArchitectureScanner 1012, OrganismModelBuilder 1014). Language identity: strings + StaticCodeLanguage enum + mapper (1288-1299) + FileType.swift 181 + CodeNavigation.swift 127. Two Myers diffs (TextDiff.swift 120-160; PRWorkflowDirectAnalyzer 831-956 CCN 51); two unified-diff parsers. jscpd sees none (structural). Accept: import resolvers 3 files -> 1; declaration tables in Models/Architecture 3(+1) -> 0; Myers = 1.

**A4** · high · M · boundary

Git through at least six private runners; failures collapse to nil: ArchitectureScanner.runTool (246-251, 8 call sites), ChangeSource.git (13-18), GitHubClient.execute(git: true), CodeOrganismStore.resolveGitCommitOffMain (1689-1700), PRWorkflowImpactRunner.swift 287, direct `Subprocess.runBlocking(executable: "git")` in the package (OrganismAnatomyAnalyzer 1878, 1911; OrganismModelBuilder 263, 337, 431, 443, 469; OrganismTraceImporter 469). `rev-parse --verify` written 4 times, `ls-files -co --exclude-standard -z` 3 times; timeouts differ (10, 15, 25, 30, 0); stderr discarded, `String?` returned; `resolveHeadCommitIfGitRepo` returns forty zeros for both "not a repo" and "git failed". Package analyzers are not pure. Fix: `protocol GitRepository` + SubprocessGit + typed GitError. Accept: `executable: "git"` in package Organism*.swift 8 -> 0; `"rev-parse"` in <= 1 file.

**A5** · medium · M · duplication

Two layout engines: OrganismLayoutEngine.swift (1,050) and OrganismAnatomyLayout.swift (1,295) share eight same-named private helpers (packFiles differs in 3 constants), two carry-forward functions (CCN 36 / 29). Which engine runs depends on entry path (live/git revision = anatomical; captured snapshots and trace imports = sphere). build -> enrich -> layout -> carry forward -> save written in three places. Fix: one OrganismPacking with Parameters; one OrganismSnapshotBuilder. Accept: duplicated private helpers 3 each -> 0; layout call sites outside builder 6 -> 0.

**A6** · medium · M · function

`OrganismAnatomyAnalyzer.swift` (1,986 lines; 90 lines over 140 columns, longest 611: cap met by line width): classifyPhysiologicalSystem CCN 67, inferOrganRole 77, noiseCategory 63, classifyVesselChannel 55 (12 params); weights as literals. The "generic" analyzer names MarkView's own types ("TypedWebBridge", "WebViewBridge", "mvBridge", "SemanticDatabase", "AIOperation", "CLICompletion", "markview_", tokens "cockpit", "uistudio", path "resources/editor", "tools/web-vendor/") — so results for other projects depend on rules tuned to MarkView (by reading). Needle lists copied 3-4 times. `ExternalRule` (1425-1460) is already the right table shape. Fix: SignalRule/SystemRule tables; MarkView needles in a named separate set. Accept: `"TypedWebBridge"` 3 -> 1; functions CCN > 25 in file 10 -> <= 4; lines > 140 cols 90 -> <= 10.

**A7** · medium · M · state

`XRayFilterStore.understand` (269-435, CCN 45, 167 lines) use case inside a store with 12 token guards; one run's state over nine dictionaries keyed by filter id; ratings in three places; state as strings ("loading"/"ready"/"failed"). Fix: UnderstandingRun value + use case emitting events. Accept: `understandingTokens[id]` 14 -> <= 2; `state = "` = 0.

**A8** · medium · M · function

76 X-Ray actions tunnel through one bridge message: `XRayCommand.parse` (154-440, 287 lines, CCN 209) over [String: Any]; contract types only `action`; field rules repeated by hand (trimming 23 times, length limits 17); `CodeAndXRayCoordinator.perform` (502-714, CCN 87) mirrors the switch; validation split between them; untyped second dispatch `handleCodeAction(_ action: String, payload: [String: Any])`. New action = 5 edit sites. Fix: Payload field readers; split by family into nested command enums. Accept: CCN of parse and perform <= 15; `payload[` in coordinator = 0 (today 20+).

**A9** · medium · M · types

ArchNode.kind / ArchEdge.kind / ArchView.id / status / layer are strings: `kind == "file"` 39 times, `view("modules")` 20; doc comments listing legal values are stale; id prefixes ("p:", "c:", "dep:") concatenated by hand. Accept: `kind [!=]= "` in Models/Architecture ~100 -> 0; `view("` 38 -> 0.

**A10** · medium · S · state

Page refresh is a counter bumped by hand at 116 sites (CodeOrganismStore 31, ChangeReviewStore 27, ArchitectureStore 19, XRayFilterStore 18, ProcessGraphStore 11, CodeExplainer 10); four separate counters. Fix: didSet on state. Accept: `revision += 1` in CodeOrganismStore <= 2.

**A11** · medium · S · error-handling

`ArchitectureStore.xrayCall` catches every AIOperationError and returns `[:]`, so failed = found nothing; 24 `try?` in the file; `payloadJSON` ends `?? "{}"` (1721). Accept: `try?` <= 8; `return lastCandidate` = 0; `?? "{}"` = 0.

**A12** · low · S · function

`StaticDependencyTracer.stripLexicalTrivia` (CCN 112, 294 lines) has five near-identical literal scanners; `StaticLexer.tokenize` CCN 78; token comment wrong (`->` documented as dot, emitted as other). Pure and tested, so low risk. Accept: CCN <= 30 / <= 25.

**Keep:** XRayCommand as a closed enum with path confinement; CodeXRayHost narrow protocol; keyed TaskBag + run lease in ArchitectureStore; ExternalRule table; pure Static* files and `buildFromFiles` entry.

**Not examined:** ChangeReviewStore, ProcessGraphStore, many X-Ray helper files, ArchitectureStore 900-1650 and 1724-1999 (outline only), Views/Architecture, several Organism* package files, tests.

### 7.3 First-party JavaScript

Slice numbers: paths under MarkView/Resources/Editor/js/.

**J1** · critical · L · responsibility

`markview-organism-view.js` one IIFE (7-9391; 906 functions, summed CCN 4,335, 25 commits): DOM scaffold (47-735), 85 closure-level state bindings (739-835) reachable by all 215 top-level functions, scene lifecycle, controls, playback, inspectors (5785-9016), listeners. `selectAndInspect` (1419-1504, CCN 70) rewrites 12 bindings; `syncSceneData` (1680-1833, CCN 81) filters model + builds DOM + posts to Swift + repairs selection; `renderControls` (1995-2334, CCN 96, 340 lines); `renderModuleInspector` (6596-7116, 521 lines); keydown handler (9050-9122, CCN 67). 36 `A.post(...)` and 147 `sceneApi.` references. Fix: one state object with named transitions returning effects (DOM-free file); inspectors as `render(container, viewModel, actions)` files. Accept: closure-level `let` in state block = 0; no function CCN > 25 (today 30+); file < 2,000 lines.

**J2** · critical · L · function

`createScene` in markview-organism-scene.js (1476-6046, 4,571 lines): 67 nested functions, 173 closure bindings (62 mutable), 216 `new THREE.`; placeSceneLabels (469 lines, CCN 119), updateLOD (CCN 115), updateOrganShaders (97), pickAtPointer (87). `dispose` names 40+ resources by hand. `createCanvasFallback` (906-1469) is a second renderer with the same 38-method API. Fix: extract pure geometry (label placement, interior layouts, LOD decision) into tested functions; resources object that disposes itself; builders, camera controller, picker, frame loop. Accept: longest function <= 150 lines; hand-written `.dispose()` lines = 0.

**J3** · high · M · boundary

Views take over the page by monkey-patching global entry points: `window.setContent` (markview-bridge.js:66) re-wrapped by markview-canvas.js:63-69, markview-code.js:1308-1312, markview-architecture-toolbar.js:553-560, markview-data.js:1077-1082, markview-research-map-entry.js:164-173; ~25 wrap sites over a dozen entry points; 30 cross-view `leave*View` calls behind typeof guards. Visible surface is not a state anywhere; order = order of tools/web-vendor/editor-inputs.json. Fix: one `surfaces` registry (register/show). Accept: wrap sites ~25 -> 0; `leave*View(` outside registry = 0.

**J4** · high · M · dependency-rule

No module system: tools/web-vendor/build-editor.mjs concatenates 48 files and runs esbuild `transform` (not bundle); 16 fragment files share one lexical scope (free names `state`, `DOM`, `md`, `sendToSwift`); 97 distinct `window.X =`; 122 `typeof X === 'function'` guards + 34 undefined guards; type baseline tools/web-vendor/editor-type-errors.json allows 602 diagnostics (499 TS2339). Fix (tooling exists: esbuild, tsc --checkJs, CI rebuild + diff): entry file with imports, `esbuild --bundle --format=iife`; convert namespaced families first. Accept: files without import/export 48 -> 0; type-error baseline 602 -> toward 0; typeof guards on first-party names = 0.

**J5** · high · M · boundary

Bridge contract types the envelope but not the 112 actions (arch 76, code 15, researchMap 21); `mvBridge.send` ignores unlisted fields; `post(action, fields)` (markview-architecture-model.js:97-103) merges arbitrary fields and silently adds `fromPR: true`; 36 organism post sites with ad-hoc objects. Swift-to-page direction undeclared: 34 distinct `JS.call("...")` names defined across >= 12 files. Fix: per-action field sets in the contract; `inbound` section; one file assigns Swift-called globals. Accept: actions without declared fields 112 -> 0; undeclared JS.call names 34 -> 0.

**J6** · high · M · boundary

UI half of Code Organism (view + scene = 15,443 lines) has no JS-level test seam; tools/tests/code-organism-web-tests.mjs (2,312 lines) loads seven pure files (8,173 lines) only; only path is hosted WKWebView test (CodeOrganismHostTests.swift, 3 methods). markview-code.js, markview-data.js, markview-architecture-*.js, markview-structured.js, markview-canvas.js have no JS test; `window.MVDataViewers` is exposed (markview-data.js:1083) and unused by any test. Accept: organism lines not loadable in node 15,443 -> < 6,000; MVDataViewers suite >= 1.

**J7** · high · M · state

markview-architecture-*.js "five parts" share one mutable `ui` object (47 fields, 563 read/write sites, 119 assignments in four files); `renderDetails` (markview-architecture-details.js:12-270, CCN 170) picks among ~10 panels and posts a `describe` command to the app during rendering (112-117); `nodeLabel` CCN 78. Fix: pure `detailsMode(ui, payload)`; move describe to selection handler; setters. Accept: `post(` inside `render*` = 0; renderDetails CCN <= 20.

**J8** · medium · M · types

HTML by string concatenation with hand-placed escaping at 93 innerHTML sites (data 18, code 14, book 11, canvas 9, insight-srcdoc 8, discussion 7, d3-mermaid 7, render 6). No unescaped interpolation found in the sites read. One fail-open sanitizer guard: markview-find.js:150-153 `showSelectionResult` inserts unsanitized AI output when `window.sanitizeMarkdownHTML` is missing (other sites fall back to escaped pre). Contrast: organism view has 0 innerHTML. Fix: `h(tag, attrs, ...children)` builder; direct sanitizeHtml call; lint ratchet. Accept: fail-open guards 1 -> 0; non-literal unsanitized innerHTML ratcheted from ~45.

**J9** · medium · M · function

Insight iframe program: `buildInsightSrcdoc` (markview-insight-srcdoc.js:138-798, 661 lines) with ~580 lines of JS inside a template literal (invisible to ESLint/tsc), three-shape signature for one caller; handler in markview-insight-handlers.js:292-459 one 168-line function CCN 66. Accept: template-literal JS > 20 lines = 0; params = 2.

**J10** · medium · M · function

Large "pure" organism model functions: atlasAnatomy (CCN 129, 254 lines), atlasCounts (119), systemIndex (89, 261 lines), indexExchange (89, 8 params), evaluateVitalFlow (751 lines, CCN 58); keys built as `JSON.stringify([a, b])`. Tested, so safe to split. Accept: functions CCN > 50 in organism model/atlas/exchange 6 -> 0.

**J11** · low · S · duplication

WebGL scene and canvas fallback return identical 38 keys, yet the view has 39 `typeof sceneApi.x`/`&& sceneApi.x` probes; `markview-organism-model.js:4336` exports a DOM helper from the DOM-free model; `syntheticLargeModel` (test fixture, :2139) ships in the app. Accept: probes 39 -> 0.

**J12** · low · S · error-handling

66 one-line empty catches (ui-studio-browser 11, ui-studio-core 10, insight-handlers 8, render 4); `markview-early.js:11-31` and `markview-bridge.js:36-63` both register window error/unhandledrejection listeners so every page error is reported twice (by reading); stale comments (markview-state.js:58 "CDN may fail"; markview-bridge.js:33 /tmp diag log). Note: ESLint's 175 no-unused-vars overstates dead code (cross-file globals). Accept: error listeners 2 -> 1; no-empty in render/insight 12 -> 0.

**Keep:** mvBridge + contract (page never bypasses it); process-graph family (model/layout/viewport/panel/view as small files, pure ones tested in node); pure organism modules and node suite; CI ratchets (check:editor type baseline, bundle rebuild diff, .github/workflows/ci.yml:43-49); createElement + textContent DOM building in organism view and architecture details.

**Not examined:** markview-ui-studio-*.js (injected into foreign pages; most of the 783 `var`, possibly deliberate), research-map files, book/discussion/terminal/themes/edit, inspector and mesh-builder bodies, HTML markup/CSS.

### 7.4 Application shell and bridge

**Verdict on AR-14:** decomposition is real. WorkspaceManager named in 39 files (72 refs), 17 inside Models/Workspace; outside the shell only 3 views take it concretely. Its 12 host protocols have 1-23 members. Per-tool hosts small (CockpitHost 73 lines, UIStudioHost 66, PrototypeStudioHost 100). Not decomposed: tab lifecycle, EditorView.Coordinator, FeatureFlowCoordinator, residue on WorkspaceManager.

**W1** · high · S · duplication · possible data loss, by reading

Bulk tab closes skip the save prompt and per-kind teardown. `TabsController.closeTab(at:)` (415-456) is the only full path. `closeOtherTabs` (475-478), `closeTabsToRight` (481-484) cancel Cockpit only; `closeAllTabs` (495-499) cancels Cockpit + closes UI Studio then reset(). None calls `resolveUnsavedChanges` (closeDocuments 488-492 does). Callers TabBarView.swift:114, 213, 216, 224. By reading: Close All/Others/To the Right discard modified documents without asking, leave tab shells and browser/Insight sessions alive; a UI Studio tab closed by Close Others never closes (dev server keeps running). Fix: one `release(tab)` + one `close(indices:)`. Accept: `switch tab.kind` teardown sites = 1 (now 1 full + 4 partial).

**W2** · high · M · responsibility

`EditorView.Coordinator` (Views/Workspace/EditorView.swift, 1,147 lines, 35 commits) is the editor page controller inside a view: navigation delegate, load state machine `loadContentIfNeeded` (386-505, CCN 35), four per-feature Combine routers (routeInsight 629-797 = 169 lines; routeArchitecture CCN 26), six NotificationCenter observers (161-227), 25-method WebViewBridgeDelegate impl (880-1132), 20+ mutable fields; `lastLoadedContent` is both text and a mode key built with "\u{1}". `didFinish` (286-316) runs a 20-line diagnostic JS probe on every load in every build. Related BUG-031/BUG-043. Fix: `EditorPageController` in Models with `EditorPage` protocol; `enum Shown`; per-feature feeds. Accept: EditorView.swift <= 300 lines; AnyCancellable fields in Coordinator 6 -> 0; `lastLoadedContent` refs = 0.

**W3** · medium · M · responsibility

`FeatureFlowCoordinator.swift` (638 lines, 49 functions, 8-parameter init): navigation + intake + seven assistant hand-offs (405, 428, 441, 468, 590, 603, 626) + GitHub wiring + raw git via `GitHubClient.execute([...], git: true)` (502, 552, 608-609) + inline prompt (614-621); five functions return error as `async -> String?`. Accept: `GitHubClient.execute(` in Models/Workspace 4 -> 0; `sendToAssistant` sites 7 -> 0; init params <= 5.

**W4** · medium · M · use-case

Residue on WorkspaceManager (777 lines, 73 funcs + `+AIToolRuns` 325 lines with prompts, AIOperation calls, 123-line runAudit, AtomicFile.write on the window object); `openWikiLink` (397-432, CCN 18, walks tree with FileManager.enumerator), `openCanvasFileReference`, `setNotesView`, `removeMetadata`; 64 one-line forwarders; comments still say "still moving out (AR-14 steps 2-7)". Change relay: ProjectContext forwards fileTree.objectWillChange -> WindowComposition.changes -> WorkspaceManager.objectWillChange, observed by 800-line root view (ContentView.swift:222). Accept: `extension WorkspaceManager {` without conformance 2 -> 0; `@ObservedObject var workspaceManager` in Views 5 -> 0.

**W5** · medium · M · boundary

Two ways to reach the tabs and index-based API: `activeTabIndex` settable @Published with -1 sentinel, 62 refs in 9 files, 15 writes outside TabsController (BrowserHost.swift:107, 138, 165, 206, 320; ToolTabsRouter.swift:121; PrototypeStudioHost.swift:82; TabBarView.swift:85, 107, 193, 195; ContentView.swift:802, 809); 15 `openTabs[` subscripts outside. An index captured before an await can point at another tab. Accept: writes outside 15 -> 0; subscripts outside 15 -> 0.

**W6** · medium · S · state

Open-from-outside runs on static mutable globals (MarkViewApp.swift:428-434 `pendingFolderURL`, `pendingNewProject`, `pendingOpenURLs`), read/cleared by a view (ContentView.swift:470-481, 863-880); second id-keyed mechanism in WindowSessionController (47, 79). Finder poll: one start (MarkViewApp.swift:113), one stop (WindowSessionController.swift:187 when entries empty) — by reading, after the last window closes the poll never restarts, so a Quick Action request is not taken until relaunch. CLAUDE.md gives the wrong path for FinderOpenRequests.swift (it is in the package). Accept: `static var` in MarkViewApp.swift 4 -> 0.

**W7** · medium · M · boundary

"A tool takes 2 edits" holds for none of the 8 tools: ToolTabViews.Context carries whole WorkspaceManager (+ one tool-specific field); ToolTabsRouter.swift:38-48 stored property per tool, `opener(for:)` 6 cases, projectOpened/Closed/close name tools; DocumentState.swift:47-61 session tools are own TabKind cases; three hand-written kind lists in views already disagree (ContentView.swift:343 includes `.data`, :805 omits it). Real cost 4-7 edits. Fix: `protocol ToolModule`. Accept: tool-naming cases in ToolTabsRouter 6 -> 0; multi-case TabKind lists in Views 5 -> 0.

**W8** · medium · M · types

Typed bridge ends at `action`: CodeAction/ArchitectureAction/ResearchMapAction payload is only `let action: String` (PageMessages.swift:89-104); rest handed on as `rawDictionary` (WebViewBridge.swift:95-107); `payload["..."] as?` 15 in CodeAndXRayCoordinator, 12 in ResearchMapController, 2 in EditorView. `registerHandlers` (28-152, CCN 30) = 27 closures -> 26-method WebViewBridgeDelegate with one conformer. Swift->JS has no contract: 32 distinct "window...." names as literals. New message = 6 edits, not the 4 CLAUDE.md states. Accept: rawDictionary uses 3 -> 0; delegate methods 26 -> <= 10.

**W9** · medium · M · responsibility

`FileTreeView.swift` (1,399 lines, 19 commits, 47 functions in one struct) keeps a view model in @State: 20+ @State incl. caches, ProjectChangeMonitors, TaskBag; recomputation driven by hand-built string keys joined with "#" and "|" (160-171, 248-252). Pure half already separate (FileBrowserModel.swift). Accept: @State <= 6; key builders 3 -> 0; file <= 700 lines.

**W10** · medium · S · types

Window-scoped commands as untyped notifications: 8 names (MarkViewApp.swift:598-609), userInfo dictionaries, six observers in EditorView.swift:161-227 each repeating the scope check; `.scrollToHeading` observed and never posted; `openWikiLink` waits a fixed 600 ms before posting (WorkspaceManager.swift:427). Accept: Notification.Name constants <= 2 (now 8).

**W11** · low · S · dead code

MarkViewApp.swift: `MarkViewApplication` (16-61) never instantiated (Info.plist NSPrincipalClass = NSApplication), `onOpenURLs` (64) never called, `openFolder()` (450-484) no caller, `MarkdownDocument` (612-629) unused, CLI flag dispatch written twice (156-186). `WebViewBridge.logInsightDiag` (303-308) calls FileManager.removeItem on /tmp/markview-insight-diag.log on every call (25 call sites, incl. once per streamed Insight chunk), in Release too. (Periphery independently flags MarkViewApplication, MarkdownDocument, DDEIndexerRunner.)

**W12** · low · S · naming

One concept, six suffixes for "what a part asks of its window" (…Host, …Window, …HostWindow, …Tabs, …Presenter, …Services) while …Host also names the opposite role; `BrowserHost.register()` registers the whole window's agent tools; `runAITool(named: "architecture")` 9 sites though `WorkspaceAITool` enum exists; `leftPanel: String`; ten `async -> String?` error returns; DDE prefix survives.

**Keep:** WindowComposition (163 lines, constructor injection, one connect(), one ordered close()); TabsEvent; ToolDescriptor/ToolRegistry; TypedWebBridge + contract + JS.call; UserPrompts injected everywhere and WindowCommands as @Environment.

### 7.5 AI layer and feature lifecycle

Slice numbers: 139 files, 39,571 lines, 2,436 functions.

**L1** · high · L · responsibility

`FeatureAssistant` ~3,000 lines over FeatureAI.swift (1,984 lines, 65 functions, 17 commits) + extensions in FeatureIntake.swift:49 (709), FeatureIngest.swift:11 (204), FeaturePreviewAI.swift:6 (188), FeatureBugValidity.swift:6 (82): job registry (6 @Published + parallel sets) + 22 prompts as literals inside methods + JSON schemas as [String: Any] (431-471, 603-611) + answer interpretation + Markdown body templates (21 `"## Section\n\n"` literals; `FeatureObject.requirementBody` exists at FeatureModels.swift:97 but is rebuilt by hand at FeatureAI.swift:487, :852, FeatureIntake.swift:229) + workflow moves + GitHub calls + a WhisperClient. 101 `store.` calls. `answerBatch` (722-827) 106 lines CCN 37. Fix: one use-case struct per step (prompt, Decodable answer, pure apply). Accept: FeatureAI.swift <= 600 lines; `extension FeatureAssistant` = 0.

**L2** · high · S · duplication · possible data loss, by reading

A new bug report has two writers and the intake reserves its id minutes before writing. `BugReportWriter` (BugReportWriter.swift:19, "the one writer", AtomicFile.create never overwrites) vs `FeatureAssistant.newBug` (FeatureIntake.swift:290-366): takes id at 293 (`nextNumbered("BUG")`), awaits the assistant at 316 (timeout up to 400 s), writes at 339/358 with `front.writeFile` which replaces an existing file. `FeatureStore.createBug` (FeatureStore.swift:646; MCP `markview_create_bug`, UI Studio) calls the same nextNumbered meanwhile. By reading: two bugs can get the same BUG-nnn or one overwrites the other. Accept: `set("type", "bug")` writers = 1; `FeatureAssistant.nextNumbered` uses = 0.

**L3** · high · M · types

Structured answers read as [String: Any] with silent defaults; AIOperation's typed path (Decodable + validate + repair, AIOperation.swift:408-429) bypassed: all 23 calls go through `run` (FeatureAI.swift:207) -> `AIOperation.ask` (no parse/validate, 0 repairs). 47 `as? [String: Any]`, 73 `as? String` in the file. Missing fields become empty text on disk (`r["statement"] as? String ?? ""`, :487); missing severity becomes "medium". Accept: dictionary casts 47 -> 0; `.ask(` in Lifecycle 1 -> 0.

**L4** · high · M · boundary

AIOperation is a port only for five features that pass a runner (DocumentTranslator, QAGenerator, PrototypeAI, DiagramAI, DiscussionsHost). FeatureAssistant init takes only `store`; default runner is a static calling CLICompletion.run; substitute only via lock-guarded global behind `#if MARKVIEW_HOSTED_TEST_HOST`. `CLICompletion.Request/.Result/.Failure` named 272 times in 55 files outside Models/AI; 43 effort string literals. Accept: `setTestRunner` = 0; files naming `CLICompletion.` outside Models/AI 55 -> 0.

**L5** · high · M · dependency-rule · performance, by reading

Every write through @MainActor `FeatureStore` ends in `reloadSync` (312-326): re-reads the feature and ALL bug reports (`loadBugs`, :321) synchronously on the main actor; 25 call sites; ProjectToolRunner.swift:125 calls it for nearly every MCP tool call; `answerBatch` issues one update per question/decision/requirement. This repo has 157 bug files and 63 feature folders. Accept: `reloadSync(` 25 -> 0; no loadBugs in a sync @MainActor function.

**L6** · high · M · error-handling

Store mutators return Void; failure is one overwritable `lastError` string (15 assignment sites); callers carry on: in `answerBatch` (814-825) `appendDiscussion` runs whether or not the preceding update wrote; `decideRest` (914-933) marks discovery finished after updates that may have failed. 143 `try?` in Models/Lifecycle. Accept: `lastError = ` 15 -> <= 2.

**L7** · medium · L · responsibility

`FeatureStore` (931 + 924 lines in +Lifecycle) = repository + per-project UI preferences persisted in didSet + file watcher + 60 s poll + git config reader + GitHub evidence sync; mutual ownership with IssueLifecycleCoordinator; 61 files in 12 domains name the concrete type; no protocol. Accept: files naming FeatureStore 61 -> <= 25; GitHubClient in FeatureStore.swift = 0.

**L8** · medium · M · types

A running AI step is identified by a hand-built string key ("explore:" + slug ...): 18 prefixes, ~120 literal occurrences (32 FeatureAI, 17 + 10 in FeaturePanel views, 6 ControlToolRunner+Flow, 6 NewProjectSheet); view spells the key twice, step a third time; `title(for:)` recovers title by splitting on ":" and misses 7 prefixes; six parallel collections keyed by it. Accept: `(start|isRunning)("x:"` ~60 -> 0.

**L9** · medium · M · types

Object statuses and stage names as strings: 68 `status ==/!= "..."` comparisons in slice (95 app-wide); "active requirement" spelled three ways; NewProjectSheet.swift:388 filters by "cancelled" which is not a legal decision status; 9 `moveFeature(slug, to: "review"|...)` literals, only one checks the workflow knows the stage (by reading: in a project whose workflow has no `review` stage the transition is requested and the result discarded). Accept: comparisons 95 -> 0; literal moves 9 -> 0.

**L10** · medium · M · duplication

MCP tool surface = 185-line definition array (ProjectAgentTools.swift:46-230) + four levels of string dispatch: AgentToolServer.perform (182-234, CCN 30), LifecycleToolRunner.handles (claims markview_set_status only when args["id"] is empty), ProjectToolRunner.run (122-186, CCN 43, 27 cases); 81 tool names, 261 occurrences; 78 `args["x"] as? T`. Adding a tool = 2-4 edits agreeing by spelling; CLAUDE.md How-to-Add has no line for it. Accept: edits per tool = 1; `case "markview_` = 0.

**L11** · medium · S · duplication

Three JSON-from-text salvage routines (AIJSONSalvage AIOperation.swift:29-64; ACPAssistant.parseJSON 357-384; DiagramAI.swift:415) and two repair loops (ACPAssistant.run 113-119, then AIOperation.execute 347-359). By reading: whether a fenced JSON answer is accepted depends on which assistant produced it. Accept: `firstIndex(of: "{")` in Models/AI 4 -> 1.

**L12** · medium · M · use-case

Guided-flow preconditions decided at each entry point (ControlToolRunner.flowRun 291-370 CCN 31; FeaturePanelBuildViews.swift:15-18 computes the same coverage in a view body); step methods return Void so the MCP caller guesses the reason ("Nothing was asked: a question is still open, or discovery is done."); IntakeSheet view runs `gh pr view` under try? (FeatureNavigatorView.swift:823). Fix: `run(step) -> StepOutcome` + pure `refusal(for:feature:)`.

**Keep:** assistant providers (one protocol + capability protocols + one list; shared JSONMCPConfigHelper); DiscussionPrompt + DiscussionsHost (prompt/parse in a small Foundation-only type, runner by init, TaskBag, AsyncStream events) — the shape L1 should converge on; FrontMatter with isLossless and schema stamping; issue-level lifecycle as data (ProjectWorkflow, TransitionRequest, typed ApplyResult); AIOperation.execute loop.

### 7.6 UI Studio, QA, Prototype, Browser

Slice numbers: 2,954 functions in slice.

**S1** · critical · L · responsibility

`StudioSession` (UIStudioSession.swift exactly 2,000 lines, 30 @Published, 140 functions, + `+Screens` 345, `+Tracking` 224, `+Review` 74) is still one object: nine extracted "parts" each hold `unowned let session: StudioSession` and call back (UIStudioChangeFlow.swift 155 uses of 43 members; UIStudioRequestPath 135 of 26; UIStudioRepairing 97 of 33; ElementPicker 36 of 15; Captures 30 of 13). Session forwards parts' API (lines 286-378, ~40 forwarding members); `adopt()` (280) republishes every part's objectWillChange as the session's. Owns WKWebView, dev server process, gateway listeners, clock file, content rules. UIStudioView.swift (1,984 lines, 13 views) reads 98 distinct `session.` members in 240 places. Hotspot 10,735. Fix: narrow protocol per part; StudioServerLifecycle (lines 399-808); views observe the part they show. Accept: files with `unowned let session: StudioSession` 9 -> 0; @Published 30 -> <= 12.

**S2** · high · M · duplication

Two implementations of "start dev server and wait for its address": `StudioSession.startServer` (UIStudioSession.swift:469-574, CCN 35; StudioDevServer, 180 s, 500 ms rounds, `isListening`, PORT via environment) vs `BrowserHost.browserSession(_:startWebApp:)` (Models/Workspace/BrowserHost.swift:252-309; TerminalSession + DevServerWatch, 180 s, 700 ms, `firstAnswering`, `"PORT=\(port) " + command`). Both repeat BUG-156 steps by hand. Outcomes modelled twice (WebPreviewState vs StudioSessionState + stateDetail strings at 12 places). Fix: one `DevServerStart` use case with output-source protocol. Accept: `addingTimeInterval(180)` 2 -> 0; `portBesideOtherServer(` call sites 2 -> 1.

**S3** · high · M · boundary

Shipping JavaScript/Node programs in Swift string literals, ~2,900 lines unlinted and untested: QARegressionExporter.swift 710 of 1,591 (`renderRuntime` 674-1254 = 581-line regression-runtime.mjs with its own PNG decoder); PrototypeRuntime.swift 655 of 750; QARegressionReplay.swift 488 (driverScript 648-1125); QAWebActor.swift 436 (recordedTargetScript 312-635); BrowserAgentExecutor.swift 321; QAPageEvidence.swift 270; PrototypeStudioView.swift:800-863 pickScript in a view file. Hand-kept twins: `QARegressionTest.changesHash`/`normalizeTarget` (QARegressionTest.swift:359-375) vs JS versions (comment "byte for byte"; different algorithms: URLComponents vs new URL().toString()); `QAVisualDiff.compare` vs `comparePNGs`; recorder getRole/getAccessibleName vs replayer implicitRole/accessibleName. UI Studio already uses resource files (StudioRuntime.source). Fix: move each literal to Resources/Editor/js; one shared role/name file; Node-vs-Swift table test. Accept: renderRuntime length 581 -> < 10; script lines in literals -> < 100.

**S4** · high · M · use-case

`StudioChangeFlow.change` (UIStudioChangeFlow.swift:32-272): 241 lines, CCN 60, one closure; `for attempt in 1...3` steered by seven mutable locals; 16-argument editPrompt call; 15 separate `return session.historyStore.append(operation)` exits. Fix: pure `StudioEditRound` state machine (like QACheckMachine); three outcome functions. Accept: CCN <= 15, length <= 60; append exits <= 3.

**S5** · medium · M · duplication

Assistant step run three ways: three Activity-to-progress mappers (UIStudioWork.swift:72-81, QAModel.swift:464-479, PrototypeProgress.swift:33-71); QA's comment records a bug the UI Studio mapper still has (.run shows fixed text; .webSearch/.webFetch dropped). Usage accounting three ways (triple closure at 7 UIStudio sites). `PrototypeAI` static functions with 17 (`revise` :891), 14 (`call` :171), 13, 11, 10 parameters, same eight values threaded through. Fix: one AssistantProgressText; AssistantUsage; `PrototypeAI.Run` value. Accept: `case .read(let path)` mappers 3 -> 1; functions > 8 params in Models/Prototype 9 -> 0.

**S6** · high · M · state

`PrototypeSession` (@MainActor, 1,049 lines, 28 @Published) does synchronous file I/O on the main actor (init 212-231 loads manifest + decodes every attachment; accept 724-744 snapshots whole site folder; revert 640-654; send 560-568; `hasSite` 174 = fileExists in a computed property read by views 17 times). `isBusy = stage != nil` where stage is the display string set from 9 places. Does not own its page: WKWebView belongs to `PrototypePreview.Coordinator` in the view (PrototypeStudioView.swift:797-1054); model pokes it via counters and waits with time limits (8 s, 240 s). Fix: RunState enum; async file calls; PrototypePreviewController owned by session. Accept: `stage = "` 8 -> 0; sync PrototypeFiles calls on main 6 -> 0.

**S7** · medium · M · duplication

Three element pickers (markview-pick-element.js 117 lines; markview-ui-studio-select.js 289; PrototypePreview.pickScript); two Electron stand-ins with the same default list in two languages (BrowserSession.swift:356-382 and markview-ui-studio-diagnostics.js:148-384); `BrowserAgentExecutor.Scripts.type`/`.backgroundType` (:582-618) same 15 lines. Accept: `'electronAPI', 'bridge', 'desktop'` 2 -> <= 1; native-setter lines 2 -> 1; nth-of-type in PrototypeStudioView 1 -> 0.

**S8** · medium · S · function

`QARunner.check` (QARunner.swift:348-556) CCN 74, 209 lines: baseline restore, sign-ins, conditions/fault arming, step loop with inline API executor; ~20 exits; literal "Stopped by the person." 7 times. Fix: four phase functions. Accept: CCN <= 15; literal count 1.

**S9** · medium · M · responsibility

`QARunModel` (766 lines, 21 @Published, 32 private vars) = view state + composition root + post-run pipeline; `#if MARKVIEW_HOSTED_TEST_HOST` test seam compiled into `start` (273-351). Fix: `QARunDependencies` injected; `QARunCompletion` use case; `QARunRecorder`. Accept: MARKVIEW_HOSTED_TEST_HOST in QARunModel.swift = 0; @Published <= 14.

**S10** · medium · L · dependency-rule

Ports per domain: UIStudio 3 (for 47 files), Prototype 0, Browser 2, QA 10. Six mutable `static var` test overrides (StudioSession: preparationLimits 92, expectedStateTimeout 94, nodePreloadURL 211, runtimeFolder 221; BrowserSession 220, 224). Direct FileManager.default: UIStudio 40, QA 29, Prototype 28, Browser 12. BrowserSession (854 lines, 19 @Published) carries tab + preview state machine + agent control + passwords + downloads. Fix: StudioEnvironment value; small store protocols when extracting use cases; BrowserAgentState. Accept: static test overrides 6 -> 0.

**S11** · low · S · types

`RequestRecord.outcome: String` with legal values in a comment (UIStudioSession.swift:48-49), 8 literal writes; `StoredMessage.role` string with nested ternaries; `[String: Any]` 103 in UIStudio, 53 QA, 32 Browser, 26 Prototype; `BrowserAgentExecutor.run(_ tool: String, _ args: [String: Any])` is also the Swift API QAWebActor uses (QAWebActor.swift:699-703); `try?` 206/84/71/49; `PrototypeFiles.saveConversation` drops three failures (PrototypeFiles.swift:278-282). Accept: outcome literals 9 -> 0.

**Keep:** QARunner with its ports and pure QACheckMachine; QARegressionReplay protocols + adapters; StudioStore (one place for paths, versioned, backs up unreadable files); UI Studio page runtime as resource files and JS.call; QAWebActor reusing BrowserSession; WebAppPreview as one pure detector.

**Not examined:** UIStudioSession.swift 830-2000 line by line, UIStudioChannels/Gateway/GraphQL/Simulation/EnvironmentMap/AuthMock bodies, QANativeTree.render, QAScenario.problems (CCN 60), QAPlan.make (CCN 55), QAViews bodies, PrototypeAI.build/syncChanged, BrowserPasswords.

### 7.7 Cross-cutting concerns

Slice numbers: counts re-measured at 8c8cd6a8.

**X1** · high · S · error-handling · possible data loss, by reading; code re-read

A file that cannot be read is treated as empty and then overwritten: `FeatureStore.appendDiscussion` (FeatureStore.swift:721-727, discussion.md; the write is also `try?`), `GitClient.ignore` (GitClient.swift:466-473, the repository's .gitignore), `DeploymentExecutor.trust(lines:)` (DeploymentExecutor.swift:210-219, the person's ~/.ssh/known_hosts). Pattern `(try? String(contentsOf:)) ?? default` then write back: a file that exists but is not valid UTF-8 or is unreadable is replaced by only the new entry. Fix: one text read in CoreFiles returning missing / unreadable / text; write nothing on unreadable. Accept: read-with-default followed by a write to the same URL 3 -> 0 (new lint rule `read-default-overwrite`).

**X2** · high · M · error-handling

A failed save is discarded while in-memory state moves on: 9 `try? save` sites (CockpitExecution.swift:230, 257, 395, 714; CockpitSession.swift:1275; PrototypeSession.swift:503, 974; PrototypeBaseline.swift:360; ProjectOperationWrites.swift:38) plus CockpitSession+Recovery.swift:486. By reading: a run stopped in memory can stay `running` on disk and recovery then works from the stale record. Accept: `try? ...save(` in MarkView 9 -> 0.

**X3** · high · L · types

Assistant answers and tool arguments as [String: Any] with empty defaults: 1,046 occurrences, 498 `as? [String: Any]` casts (AI 210, AgentTools 136, Lifecycle 131, Architecture 105, UIStudio 103, QA 53); `dict["key"] as? T ?? default` 363 times in Models (Lifecycle 117). Of 46 AIOperation instantiations 25 are the untyped pass-through and about 8 name a domain type. After classification: ~170 foreign JSON (fine), 74 schema literals (fine), ~500 the app's own validated answers and tool arguments (the problem). Accept: untyped pass-through operations 25 -> plain-text ones only; `] as? T ?? ` in Models/Lifecycle 117 -> 0.

**X4** · medium · M · error-handling

`try?`: real count 1,236. Stratified sample of 78 read sites: 76% harmless (cleanup, sleep, regex, probes), 14% lose a reason the caller needs, 10% hide loss or corruption. Worst outside X1/X2: `FeatureObject.load` returns nil and is compactMapped (FeatureModels.swift:197, 536) so an unreadable requirement file vanishes from the feature and its readiness counts; `createIssue` treats any failure as "label missing" (FeatureIntake.swift:279-282); `try? data.write` after a save panel (DiscussionThreadView.swift:109); 8 index writes as `try? execute` (SemanticDatabase.swift:198-237, 303). Not problems: 45 of 48 `try!` are regex literals; all 7 fatalError are init(coder:); 0 empty catch blocks; the 59 silent-decode sites each have a stated reason. Errors flattened to text early: 52 `error|lastError: String?` properties, 389 `localizedDescription`, 0 `Result<`. Fix: `silent-write` ratchet starting at 44.

**X5** · medium · M · state

Waiting by sleeping outside PollingScheduler (docs/architecture/concurrency.md calls it "the one place that polls"): 125 Task.sleep sites, 32 inside hand-written while/repeat loops in 26 files; `mutatingRecord` Bool as a lock (22 refs); "wait until no run is active" written three times (ProjectOperationsStore.swift:121, WorkspaceManager.swift:496, WindowSessionController.swift:321); 7 of 20 asyncAfter are fixed delays standing in for a missing completion signal (TerminalSession.swift:598 Enter 0.25 s after paste, :731 startup command 0.4 s after shell; MarkViewApp.swift:469, :123; SharedSearchView.swift:27; ContentsPanelView.swift:411; PrototypeStudioView.swift:1019). Justified after reading: all 39 @unchecked Sendable carry an invariant comment; both nonisolated(unsafe); semaphores and Thread.sleep are on background threads. Accept: sleep loops outside PollingScheduler ratcheted from 32.

**X6** · medium · L · dependency-rule

Models and UI in both directions. Models: 59 of 465 files import a UI framework; ~26 are UI-side adapters in the wrong folder (WebKit hosts, window types, `Book/PDFReader.swift` containing a PDFView subclass), ~19 need only a value type or nothing (GitHubStore, DeploymentStore, ResearchJobs, AgentToolServer, CockpitNotifier ... use no AppKit symbol), ~14 fuse policy with UI services: 34 direct NSWorkspace.shared / NSPasteboard.general / NSSavePanel / NSOpenPanel / NSApp calls in 21 files (e.g. CockpitSession.swift:133 `NSApp.isActive` decides a notification; WorkflowEditorModel.swift:58 returns a SwiftUI Binding). 164 Models files (35%) call FileManager.default / Subprocess / URLSession / AtomicFile directly. Views: 17 real I/O sites in 13 files, incl. network in a view (DDESettingsView.swift:526-548 `verifyOpenAIKey` with URLSession.shared). Fix: drop unneeded imports; one `SystemActions` port beside UserPrompts; move PDFView subclass to Views. Accept: UI-service calls in Models outside Workspace 34 -> 0; URLSession in Views = 0.

**X7** · medium · M · types

Statuses as string literals: 249 `(status|state|phase|kind|type|stage) == "literal"` comparisons (~90 status/state/phase/stage); 29 `var status|state: String`; `effort: String` in 19 signatures. Accept: `(status|state) ==/!= "..."` ~90 -> 0 outside foreign-JSON decoders.

**X8** · medium · M · state

41 mutable `static var`: ~18 registries keyed by window or project inside enum namespaces (AgentToolServer.swift:14-21; ControlToolRunner+Flow.swift:27-28 `[UUID: ...]`; CockpitAgentRegistry; ProjectOperationsStore.swift:97 ...), 4 launch hand-offs in MarkViewApp.swift, 10 assigned only from hosted tests (BrowserSession.captureScriptURL/pickScriptURL, DeploymentStore.approvalTimeout, TerminalSession.pageURL, StudioSession.* ...). The 20 `shared` singletons are mostly sound (documented, injectable init); NotificationCenter is not a problem (12 names). Accept: static var assigned only from tests 10 -> 0.

**X9** · medium · M · function

101 functions with > 8 parameters: 52 are memberwise inits (harmless), 49 real: PrototypeAI.revise 17, CockpitRecoveryPlanner.diagnose 17, UIStudioPrompts.editPrompt 16, PrototypeAI.call 14, CockpitRun.complete 14 (four Bool flags whose combinations the body branches on), DiagramAI.generate 13. 45 functions take two or more Bools. Accept: non-init functions > 8 params 49 -> 0.

**X10** · medium · L · state

548 @Published in 84 types; 6 types hold 154 (28%): CockpitSession 33, StudioSession 30, PrototypeSession 28, GitHubStore 22, QARunModel 21, GitClient 20. CockpitSession encodes one flow as six independent Bools (64 combinations). Accept: types with >= 20 @Published 6 -> 0.

**X11** · low · M · boundary

The "pure domain" package is one target with three kinds of code: 4 files import UI frameworks (WebHost.swift, PollingScheduler.swift, DictationInsertion.swift, Settings.swift); one feature (19 Organism* files, 14,581 lines) is 56% of it; meanwhile ~400 UI-free Models files stay in the app target. Fix: split into MarkViewCore (Foundation only) and MarkViewCoreUI. Accept: UI imports in MarkViewCore 4 -> 0.

**X12** · low · S · naming

Of 2,031 identifier_name hits, 1,222 are conventional short names; ~200 are non-conventional one- or two-letter names inside functions longer than 50 lines (98 functions; OrganismLayoutEngine 24, OrganismAnatomyLayout 22, OrganismAnatomyAnalyzer 16, FeatureAI 11). Role-free type names are rare (1 *Manager, 2 *Helper, 0 *Util). Two names mislead: `WorkspaceManager` (it is the window) and `CodeAndXRayCoordinator`.

**Keep:** @unchecked Sendable discipline (invariant comment on each); UserPrompts port; typed store reads (SchemaVersionedStore, PlainJSONFile, StoredJSON); `AIOperation where Output: Decodable`; `UIStudioPreparation.acquireSlot` (continuation plus deadline instead of a sleep loop).

### 7.8 Tests, lint rules and the remaining domains

**T1** · high · L · boundary

41% of Models is Foundation-only but lives in the app target: 223 of 465 files (61,404 of 148,478 lines) import only Foundation/MarkViewCore and have no @MainActor/ObservableObject; the package holds 26,148 source lines. Package: 47 test files, 273 tests. MarkViewHostedTests: 103 files, 80,863 lines, 558 tests; ~60 hosted files name no WKWebView/NSWindow/NSApp/WorkspaceManager. E.g. DeploymentDiscovery.swift:7-8 says "Foundation only" yet is tested in WorkspaceStateHostTests.swift:1656. A rule check costs an xcodebuild HostedTests run instead of `swift test`. Fix: move pure files per domain into the package (Deployments first, then Lifecycle 10,589 pure lines, Cockpit 8,664) with their tests. Accept: Foundation-only files under Models 223 -> 0 (new ratchet).

**T2** · high · M · dependency-rule

Test doubles compiled in with `#if MARKVIEW_HOSTED_TEST_HOST` (22 sites in 11 files) and set through process-global statics: AIAssistantRunner.run (AIOperation.swift:175-195; the shipped `CLICompletion.run` branch is never compiled into the tested binary), GitHubClient.swift:516-518 setTestGHExecutable, AssistantProviderRegistry.swift:9-11, RemoteTerminalConnection.swift:7-8; test-only stored properties in FeatureStore.swift:741, QARunModel.swift:144-145, QAModel.swift:56. Accept: MARKVIEW_HOSTED_TEST_HOST sites 22 -> 0.

**T3** · high · L · function

Hosted tests are long scripts: QAScenarioHostTests.swift 1,720 lines, 1 test, 572 checks; UIStudioSessionHostTests 4,455 lines, 6 tests; ResearchMapTranslationHostTests 3,807 lines, 9 tests, 1,027 checks; CodeOrganismHostTests 2,817 lines, 3 tests. `func check` redefined 205 times; 66 private wait helpers (`spin` copied 13 times); 529 sleep calls in 72 of 103 hosted files; only 7 shared support files. Accept: `func check` definitions 205 -> 1; test functions > 150 lines = 0; sleep sites ratchet from 529.

**T4** · medium · M · boundary

Tests scrape source text: PrototypeRuntimeHostTests.swift:73-78 and PrototypeWebHostTests.swift:201-207 regex a script out of PrototypeStudioView.swift; StructureRevealTests.swift:15-18 cuts a function out of markview-structured.js; ResearchMapTranslationHostTests.swift:2780-2785 parses `static let iconIDs = [` text though the symbol is callable; WelcomeScreenHostTests.swift:214-218 asserts `keyboardShortcut("...")` text in MarkViewApp.swift (text-presence test, against CLAUDE.md rule 4); RepositoryHygieneTests.swift is a structural lint inside a test target. Accept: source-scraping tests 5 + 1 script -> 0.

**T5** · medium · M · duplication

30 of 44 tools/tests/*.sh wrap xcodebuild by hand (same derivedData line 28 times); success decided by grepping log lines for test method names (16 greps); three scripts assemble ad-hoc executables with swiftc repeating a 20-file list (qa-playwright-export-tests.sh:1276-1297, qa-playwright-export-e2e.sh:842-863, remote-workspace-tests.sh:9-19); run.sh:166-193 puts a swiftc shim on PATH; 8 scripts absent from manifest.json; manifest has 1,533 hand-kept `sources` entries; 115 of 601 app files covered by none. Accept: scripts calling xcodebuild 30 -> 1; swiftc suites 3 -> 0.

**T6** · medium · M · boundary

Lint rules satisfiable without fixing the design: `file-size` counts lines per file, five files sit at 1,984-2,000 (UIStudioSession 1,983 -> 1,986 -> 1,999 -> 2,000 over four commits); `unowned-task` cleared by a `// task:` comment (74 sites); `unchecked-sendable` cleared by a comment (42); `silent-decode` matches only `try?` + `decode(` on one line (59 of 1,247 try? lines); `tabs-direct`/`window-wiring` match by variable name; `nsalert-in-models` matches NSAlert only while 30 lines in 18 Models files name NSOpenPanel/NSSavePanel/NSPasteboard/NSWorkspace.shared; `window-shutdown-order` compares statement text; the Process rule has two implementations. Fix: type-size measure (type summed over extensions); justified sites as shrinking ratchets. Accept: files within 20 lines of cap 5 -> 0; Process rule implementations 2 -> 1.

**T7** · medium · M · boundary

Unmeasured properties: function size/complexity (no rule), UI imports in Models (46 AppKit, 12 SwiftUI, 12 WebKit), @Published per type, ambient time and file system (365 `Date()` and 458 `FileManager.default` in Models; no Clock/FileSystem protocol; `now:` injected at 99 sites), share of tests needing the app (558 hosted vs 273 package), test-only API in production. Fix: new ratchets function-size, models-ui-import, published-count, ambient-clock, test-seams.

**T8** · low · S · comments

58 comments point at 37 test scripts that no longer exist (issue-lifecycle-tests.sh 10 mentions, cockpit-policy-tests.sh 3, ...); CLAUDE.md names missing `bridge-contract-tests.sh`. Accept: missing tools/tests paths named in sources 37 -> 0.

**R1** · high · M · responsibility

`TerminalSession` (Models/Terminal/TerminalSession.swift:48-773, ~45 stored properties, 20 commits): PTY owner (forkpty, fds, reaping 322-458) + remote transport + WKWebView page host with output batching + paste queue with time heuristics (1 s / 2 s / 45 s / 0.6 s / 0.4 s constants, bare Date(); 586-699) + assistant model tracker + Cockpit probes (shellInForeground, screenTail) + dictation. Cockpit liveness depends on facts readable only through an object owning a WKWebView. Fix: PTYProcess (package), PasteQueue value type with injected now, TerminalPage. Accept: file names neither forkpty nor evaluateJavaScript; stored properties <= 15.

**R2** · high · M · use-case

`ResearchJobs.start` (ResearchMapJobs.swift:20-275, CCN 62, 256 lines) one closure: create file, copy attachments, plan, seed nodes, task group of branch agents, merge into six accumulators, fallback pass, verify claims, compose reason string, write. ResearchJobs is one 1,796-line type over three files. No test names it. `GraphRAG.buildSkeleton` (GraphRAG.swift:208-459, 252 lines) same shape. Fix: `DeepResearchRun` struct with typed ResearchOutcome and two ports.

**R3** · medium · S · function

`DeploymentDiscovery.scan` (86-205, CCN 69): 14-arm if-chain on file names with file reads inside the loop, five more passes over unnamed tuples, magic confidences, Django marker passed through file text (`"# django\n"`, 134 / 240). Fix: DeploymentDetector registry. Accept: CCN <= 15; edits per platform = 1.

**R4** · medium · M · duplication

`GitHubStore`: five hand copies of load-and-drop-stale (208-223, 255-271, 307-327, 329-336, 338-352) with diverging guards, one shared `lastError`; 22 of the file's 39 @Published; string states (`prState = "open"`, `review(action: String)`, `merge(method: String)`, GitFileStatus.status "M, A, D, ?"); concrete gh client rebuilt per access. Fix: generic RemoteList<Query, Item>; protocol GitHubAPI; enums.

**Keep:** PollingScheduler (clock and sleep as init parameters); DeploymentExecutor + factory + fetching protocols with scripted doubles and no #if; the ratchet mechanism of architecture-lint.sh (tested on fixtures); StaticDependencyTracerTests (20 focused tests); TaskBag lifetimes in GitHubStore.

## 8. Decisions for the owner

95 findings: 5 critical, 34 high, 47 medium, 9 low. For each one the owner chooses: **report only** (it stays here), **record** (a feature or bug in MarkView, worked in
the normal flow), or **fix now**. The recommendation column is the author's default: the defects of section 5 are fixed now,
critical and high findings are recorded, the rest stay in this report until their file is next changed.

| Id | Sev. | Eff. | Finding | Recommended | Decision |
|---|---|---|---|---|---|
| C1 | critical | L | Pause reason never stored | record | |
| C2 | critical | L | `CockpitSession` one type in four files | record | |
| J1 | critical | L | `markview-organism-view.js` one IIFE | record | |
| J2 | critical | L | `createScene` in markview-organism-scene.js | record | |
| S1 | critical | L | `StudioSession` | record | |
| A1 | high | M | `CodeOrganismStore.swift` | record | |
| A2 | high | L | `ArchitectureStore.swift` 1,999 lines | record | |
| A3 | high | L | Several independent source-code readers | record | |
| A4 | high | M | Git through at least six private runners | record | |
| C3 | high | M | Step pipeline `CockpitSession.perform` | record | |
| C4 | high | M | Run record has nine writers | fix now | |
| C5 | high | S | Eight "go on from step N" transitions in CockpitRun.swift | record | |
| C6 | high | M | Supervisor policy reads prose | record | |
| C7 | high | S | `CockpitExecutionState.status | fix now | |
| J3 | high | M | Views take over the page by monkey-patching global entry points | record | |
| J4 | high | M | No module system | record | |
| J5 | high | M | Bridge contract types the envelope but not the 112 actions | record | |
| J6 | high | M | UI half of Code Organism | record | |
| J7 | high | M | markview-architecture-*.js "five parts" share one mutable `ui` object | record | |
| L1 | high | L | `FeatureAssistant` ~3,000 lines over FeatureAI.swift | record | |
| L2 | high | S | A new bug report has two writers and the intake reserves its id minutes before writing | fix now | |
| L3 | high | M | Structured answers read as [String | record | |
| L4 | high | M | AIOperation is a port only for five features that pass a runner | record | |
| L5 | high | M | Every write through @MainActor `FeatureStore` ends in `reloadSync` | record | |
| L6 | high | M | Store mutators return Void | record | |
| R1 | high | M | `TerminalSession` | record | |
| R2 | high | M | `ResearchJobs.start` | record | |
| S2 | high | M | Two implementations of "start dev server and wait for its address" | record | |
| S3 | high | M | Shipping JavaScript/Node programs in Swift string literals, ~2,900 lines unlinted and untested | record | |
| S4 | high | M | `StudioChangeFlow.change` | record | |
| S6 | high | M | `PrototypeSession` | record | |
| T1 | high | L | 41% of Models is Foundation-only but lives in the app target | record | |
| T2 | high | M | Test doubles compiled in with `#if MARKVIEW_HOSTED_TEST_HOST` | record | |
| T3 | high | L | Hosted tests are long scripts | record | |
| W1 | high | S | Bulk tab closes skip the save prompt and per-kind teardown | fix now | |
| W2 | high | M | `EditorView.Coordinator` | record | |
| X1 | high | S | A file that cannot be read is treated as empty and then overwritten | fix now | |
| X2 | high | M | A failed save is discarded while in-memory state moves on | record | |
| X3 | high | L | Assistant answers and tool arguments as [String | record | |
| A10 | medium | S | Page refresh is a counter bumped by hand at 116 sites | report only | |
| A11 | medium | S | `ArchitectureStore.xrayCall` catches every AIOperationError and returns `[:]`, so failed = foun | report only | |
| A5 | medium | M | Two layout engines | report only | |
| A6 | medium | M | `OrganismAnatomyAnalyzer.swift` | report only | |
| A7 | medium | M | `XRayFilterStore.understand` | report only | |
| A8 | medium | M | 76 X-Ray actions tunnel through one bridge message | report only | |
| A9 | medium | M | ArchNode.kind / ArchEdge.kind / ArchView.id / status / layer are strings | report only | |
| C10 | medium | S | Approval gate written four times | report only | |
| C11 | medium | S | Step result travels as 13 loose parameters | report only | |
| C12 | medium | M | `CockpitAgentAttempt` configured by 13 closures | report only | |
| C8 | medium | S | Four copies of stop-then-poll with different deadlines | report only | |
| C9 | medium | M | Owner actions decided in three layers | report only | |
| J10 | medium | M | Large "pure" organism model functions | report only | |
| J8 | medium | M | HTML by string concatenation with hand-placed escaping at 93 innerHTML sites | fix now | |
| J9 | medium | M | Insight iframe program | report only | |
| L10 | medium | M | MCP tool surface = 185-line definition array | report only | |
| L11 | medium | S | Three JSON-from-text salvage routines | report only | |
| L12 | medium | M | Guided-flow preconditions decided at each entry point | report only | |
| L7 | medium | L | `FeatureStore` | report only | |
| L8 | medium | M | A running AI step is identified by a hand-built string key | report only | |
| L9 | medium | M | Object statuses and stage names as strings | report only | |
| R3 | medium | S | `DeploymentDiscovery.scan` | report only | |
| R4 | medium | M | `GitHubStore` | report only | |
| S10 | medium | L | Ports per domain | report only | |
| S5 | medium | M | Assistant step run three ways | report only | |
| S7 | medium | M | Three element pickers | report only | |
| S8 | medium | S | `QARunner.check` | report only | |
| S9 | medium | M | `QARunModel` | report only | |
| T4 | medium | M | Tests scrape source text | report only | |
| T5 | medium | M | 30 of 44 tools/tests/*.sh wrap xcodebuild by hand | report only | |
| T6 | medium | M | Lint rules satisfiable without fixing the design | report only | |
| T7 | medium | M | Unmeasured properties | report only | |
| W10 | medium | S | Window-scoped commands as untyped notifications | report only | |
| W3 | medium | M | `FeatureFlowCoordinator.swift` | report only | |
| W4 | medium | M | Residue on WorkspaceManager | report only | |
| W5 | medium | M | Two ways to reach the tabs and index-based API | report only | |
| W6 | medium | S | Open-from-outside runs on static mutable globals | fix now | |
| W7 | medium | M | "A tool takes 2 edits" holds for none of the 8 tools | report only | |
| W8 | medium | M | Typed bridge ends at `action` | report only | |
| W9 | medium | M | `FileTreeView.swift` | report only | |
| X10 | medium | L | 548 @Published in 84 types | report only | |
| X4 | medium | M | `try?` | report only | |
| X5 | medium | M | Waiting by sleeping outside PollingScheduler | report only | |
| X6 | medium | L | Models and UI in both directions | report only | |
| X7 | medium | M | Statuses as string literals | report only | |
| X8 | medium | M | 41 mutable `static var` | report only | |
| X9 | medium | M | 101 functions with > 8 parameters | report only | |
| A12 | low | S | `StaticDependencyTracer.stripLexicalTrivia` | report only | |
| J11 | low | S | WebGL scene and canvas fallback return identical 38 keys, yet the view has 39 `typeof sceneApi. | report only | |
| J12 | low | S | 66 one-line empty catches | fix now | |
| S11 | low | S | `RequestRecord.outcome | report only | |
| T8 | low | S | 58 comments point at 37 test scripts that no longer exist | report only | |
| W11 | low | S | MarkViewApp.swift | report only | |
| W12 | low | S | One concept, six suffixes for "what a part asks of its window" | report only | |
| X11 | low | M | The "pure domain" package is one target with three kinds of code | report only | |
| X12 | low | S | Of 2,031 identifier_name hits, 1,222 are conventional short names | report only | |

Suggested order when recording: P7 and P3 first (small, they remove defect classes: X1, X2, C1, C5, C7), then one P1 extraction per
hot feature in hotspot order (J1/J2 with J6, C2/C3, A2, S1, L1), each bringing its use case under a package test (P2), then P4.

New ratchets proposed (each a count that may only fall; none is added by this document):
`function-size` (complexity above 25 or longer than 100 lines; start 209 and 123), `type-size` (a type over its files and
extensions), `published-count` (types with 20 or more `@Published`; start 6), `models-ui-import` (start 59 files),
`models-ui-service` (start 34 calls), `status-literal` (start about 90), `silent-write` (start 44), `read-default-overwrite`
(start 3), `sleep-loop` (start 32), `test-seams` (start 22 `#if` sites and 10 statics), `foundation-only-in-app` (start 223 files),
`script-in-literal` (start about 2,900 lines), and for JavaScript `no-empty`, `eqeqeq` and `typeof` guards on first-party names.

## 9. Reproducing the measurements

```bash
python3 -m venv /tmp/audit-venv && /tmp/audit-venv/bin/pip install lizard
/tmp/audit-venv/bin/lizard -l swift MarkView Packages/MarkViewCore/Sources --csv > lizard-swift.csv
/tmp/audit-venv/bin/lizard -l javascript MarkView/Resources/Editor/js -x "*/editor.bundle.js" -x "*.min.js" --csv > lizard-js.csv
npx jscpd MarkView Packages/MarkViewCore/Sources --format swift --min-lines 10 --min-tokens 100 --reporters json
brew install periphery
periphery scan --project MarkView.xcodeproj --schemes MarkView --format csv --retain-swift-ui-previews > periphery.csv
swiftlint lint --config <a config with only `included:`> --reporter csv > swiftlint.csv
git log --since=2026-11-15 --name-only --format= -- 'MarkView/*.swift' 'Packages/MarkViewCore/Sources/*.swift' \
  'MarkView/Resources/Editor/js/markview-*.js' | sort | uniq -c | sort -rn > churn.txt
```

The hotspot score joins `churn.txt` with the summed complexity per file from the lizard CSV (column 2 summed by column 7).
