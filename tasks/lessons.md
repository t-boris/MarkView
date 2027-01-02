# Lessons

Rule book by topic, distilled 2026-11-16. The verbatim chronological text up to 2026-11-16 is `tasks/archive/lessons-2026-11-chronological.md`; `[A: heading words, date]` names the archive heading a rule came from (date: in the heading, else the heading's commit date). Append new lessons under the matching topic, or a new topic, as: date, rule, why.

## 2027-01-02: Ollama provider, two slips of mine

- In Swift `"\r\n"` is ONE `Character`. `prefix { $0 != "\r" }` on a header line never stops, `Int(...)` gives nil, and a stub HTTP server
  reads a body length of 0 and answers before the body arrives (the two tests that read the request body failed with an empty body while
  the answer still came back). Split header text with `components(separatedBy: "\r\n")`; when a check on a request body fails, print what
  was received (paths and body sizes) before suspecting the client.
- `./tools/tests/run.sh --changed --tier gui` starts the suites in parallel and they share one DerivedData folder: all five failed in 12 s
  with `failed to deserialize Info.plist task context`. Always pass `--jobs 1` for GUI suites (the 2026-11-26 rule below already says so).
- A hosted test that is skipped outside its own script fails the CI lane (`unexpected skips`). Put and restore the setting inside the
  test (as `CockpitModelChoicesHostTests` does) instead of gating it on an environment variable.

## 2026-12-24: a test that blocks the main thread hangs when the code under it starts to use the main actor

`QAScenarioHostTests.runAsync` waited on a `DispatchSemaphore` on the main thread. Since 7.78.0 `AIOperation.execute` reports the start and
end of each assistant call to `AssistantQuestions` on the main actor, so the call could never begin and the lane ran into its 20-minute limit.

- A synchronous test waits for async code with `wait(for:timeout:)`, never with a semaphore: the run loop turns, and a hang is a failure.
- A CI lane that is cancelled for time gets the same look as a red one: compare its suites' times with the previous run and find the last
  started test. The lane's log is printed only when a suite ends, so run that suite locally to see it.
- After a change to a shared path such as `AIOperation`, run the whole general hosted suite on the final commit before merging.

## 2026-12-28: a type is never decided by a name alone, and never by a substring

Boris: "Вообще не определяй тип только по названию и уж никогда по подстроке." X-Ray showed "AI · 39" in a project with no
AI: `\w*(?:LLM|Llm|_llm)\w*` matched `INSTALLMENT`, and that alternative was itself the patch for an earlier false hit
(`fillMode`). UI Studio waited three minutes for a printed address and guessed ports while the server it had started
was listening on another port.

- What a piece of code is (AI, database, cache, a kind, a role) comes from a fact: an import, a resolved call, a service
  address, a declaration. A name may support a fact, never decide alone. No `\w*word\w*`, no `contains("word")`.
- When a false hit of a word rule is reported, the rule is replaced by the fact, not narrowed: a narrowed list fails on
  the next project.
- What the machine can be asked is asked, not read from text: which ports a started process listens on is in its
  sockets, not in what it prints or in the defaults of its framework.
- A fix for a project that was never seen (BUG-184: "its output was never seen") is a guess: ask for the project or its
  output before building, and run the real start once.

## 2026-12-30: a figure measured from state that a restart rewrites is lost by the restart (BUG-200)

- **What happened.** Boris stopped a Cockpit run, gave a step to another agent and continued. The 30 minutes and 2.85M
  tokens of the first agent left every figure: a step had one time window, each new attempt wrote it again, and the
  statistics were measured from it. Tokens were found by time alone, so every session of that assistant on the Mac was
  counted into the step (26.5M shown, 15.2M its own).
- **Rule.** What was spent is kept as an append-only list of the units that spent it (here: attempts) and every shown
  figure is a sum over that list. A field that describes where something stands now (a step's window, its agent) is never
  the source of a figure about the past.
- **Rule.** A figure read from a source many things write into (an assistant's logs) is attributed by identity (the
  session), never by time alone. When the identity is unknown, nothing is shown: a guess reads like a measurement.
- **Rule.** An event is counted when it happens. A count derived from a log that keeps only its latest entries is right
  only for short runs.
- **Rule.** Something saved in the background names the exact record it belongs to (the attempt's id), never "the current
  one": by the time it is written, the current one may be the next.
- **Check that found the most.** Counting the same thing by hand from the raw files and comparing it with the app's own
  code on those files. It showed the first step had three attempts in the window where one was assumed.

## 2026-12-30: an agent whose own program refuses to answer looks like an idle agent (BUG-199)

- **What happened.** A Cockpit step's agent got its provider's refusal for every message. Its program wrote the refusal
  into its own session log; Cockpit read only whether the agent called MarkView, saw silence, typed a reminder into the same
  conversation and would have restarted the step with the same agent.
- **Rule.** Before treating silence as "slow" or "stuck", read what the agent's own program recorded about its last turn. A
  turn that ended with an error is a fact with a cause, and the cause decides the remedy (another agent, not a reminder).
- **Rule.** A remedy that exists only when the failing party asks for it is not reached when that party cannot speak. The
  host must be able to name the cause from its own evidence.
- **Said too late.** Boris asked to change the plan of his running flow; no tool edits a live run's plan from outside the
  app. That should have been said in the first answer, with what he could do in the app (Edit plan), before fixing the cause.

## 1. Process and communication with Boris

- Read the whole report and list every ask in it; a validity summary or a "not a cause" note narrows nothing, and a bug with several outcomes has one checklist line per outcome.
  Why: BUG-108 shipped only the clipping fix and dropped the dictated half. [A: A report's "Original description", 2026-11-08]
- Match a loose UI word ("filter", "panel", "explanations") to the screen the person is on, name it back, and extend the existing tool before adding a panel; list every kind of
  noise a filter covers. Why: a Topic panel was built where X-Ray's filter was meant, and the wrong panel was fixed.
  [A: Новую возможность встраивать, 2026-09-25 | Confirm which panel, 2026-09-24 | "Filters" means, 2026-11-08]
- Describe a new concept as one concrete scene (what he types, what he sees) and confirm it before reusing the nearest feature. Why: a Discussion was built as "question -> Insight
  page"; he meant a conversation. [A: Discussion was built as, 2026-10-23]
- Grep the code before trusting a spec sentence or an `implemented` status; for two specs on one issue keep one. Why: a spec assumed unopenable files were hidden
  (`FileType.isOpenable` is true for every regular file); another was `implemented` with no code. [A: "Filters" means, 2026-11-08 | A spec's `implemented`, 2026-09-27]
- A message that arrives during a tool call is a request: answer it in the same turn. Before creating or finishing a bug `git fetch` and read `docs/bugs/` on origin/main (ids
  collide between sessions). Change a planned step only by saying so in the plan and the report; answer "why not X" from the invariant recorded in the code.
  [A: BUG-050, a prototype, 2026-11-03]
- For anything that runs over time, write down at the start what is measured per step, what the person SEES and where results appear; after each stage say what is visible and what
  is missing. [A: A feature that runs something, 2026-11-09]
- A screen the person supervises draws the thing (steps, who runs each, model, status, times) with raw text underneath, editable parts first, configuration folded; look at a
  picture of every state before "done". Why: the Cockpit plan was text cards and raw JSON. [A: A screen the person supervises, 2026-11-14]
- Every outcome of an input feature (success, empty, each error, silence) must show where the user looks, not in a tooltip, and name the setting that decides it. Why: dictation
  without a key looked like "heard nothing". [A: A feature that can fail silently, 2026-11-02]
- A status names the task and the concrete step ("Thinking" is never enough) and sits on each item (tab, file, job); check it with two items. [A: A status must say, 2026-10-12]
- A defect I can see in my own render is fixed in the same change, never listed as a "known limit"; if a live run on his own project shows the headline feature failing, fix it
  before release or say it does not work there. Why: both were filed as limits and both came back from Boris (the second as "it does not work").
  [A: a defect visible in my own render, 2026-11-09 | A finding that blocks, 2026-11-14]
- A feature that cannot run is not delivered: run a pipeline (generate, plan, run) end to end on a fixture with the real assistant before release; a run Blocked with 0 steps is my
  bug. [A: A feature that cannot run, 2026-11-10]
- Every sentence in a prompt, guide or label that says what the app does ("recorded automatically") names a function and its caller; a rule with no caller is a promise. Have a
  reader who did not write the code review spec plus file list before final verification. [A: Text that promises, 2026-11-05 | say "automatic" only, 2026-11-08]
- A change deletes the code it replaces (branches, flags, fallbacks, the tests that pinned them) and counts outside uses of every public declaration it touched; a test-only use is
  dead code or a double for `tools/tests/`. Why: Boris: "Don't leave old code." [A: A change removes the code, 2026-11-05]
- Never give UI directions from a grep: say "according to the code, not seen on screen", name a control that surely exists, and say first why I cannot do the step. Why: the
  Lifecycle button I named sat collapsed and he could not find it. [A: Do not give directions, 2026-11-09]
- "Close it" means check first: read requirements, criteria and status history; a requirement added to an `implemented` feature moves it back to `implementing`; tick criteria in
  the release that proves them. [A: UI Studio "implementing", 2026-11-05]
- Status is the progress bar: attach a new bug or feature and set it in progress before analysis; `fixing` at start, `fixed` only after the release is verified, for every bug a
  release closes. The app moves feature status (the tool stops at `ready`); only the `status:` line of `overview.md` may be hand-edited (Boris, 2026-11-03).
  [A: Take the issue into work, 2026-11-09 | Move the bug status, 2026-11-03 | Feature status: the app, 2026-11-03]
- Never restore, stash or reset a file the lifecycle tools wrote (it records an "external edit, unverified"); copy it byte for byte and fix a wrong status through the tools with a
  reason. Read a record back after each record-tool write (a malformed parameter list can store stray markup). [A: BUG-107, 2026-11-08 | BUG-052, 2026-11-03]
- Integrations (GitHub, ...) are opt-in, off by default, active only with a folder open: off means no `gh` call, no polling, no UI change. Why: MarkView can be a plain Markdown
  viewer on one file. [A: Интеграции опциональны, 2026-09-26]
- When scope grows mid-release, stop the running build, write requirement and decision records first, extend `tasks/todo.md`, publish once; independent pure modules go to agents
  with a written contract, shared-file wiring stays with one author. [A: One release for a growing, 2026-11-05]
- Pace: after the focused suites and the build, open the PR, merge, release; run no more harnesses and wait on no more checks than he asked. When a template step ("wait for CI")
  conflicts with a standing rule, ask once and write the answer into the plan header. [A: A report's "Original description", 2026-11-08 | "Filters" means, 2026-11-08]

## 2. Git, worktrees and the PR flow

- Docs-only changes (README, `docs/`, `tasks/`, records) go straight to main (no branch, PR, bump or DMG), including docs another session left uncommitted: check `git diff --stat`
  is docs only, use a throwaway worktree of origin/main, never force. [A: Documentation goes straight, 2026-11-03 | Documentation always goes, 2026-11-05]
- Compare versions with `git show <ref>:path`, `git grep <ref>` or a worktree; never `git stash` or `git reset --hard` in the shared tree (a stash of an untracked file did nothing
  and the pop would have applied another session's stash; a reset wiped statuses). [A: Never use `git stash`, 2026-09-24 | Bug status is a merge event, 2026-11-02]
- Run a red harness from `git worktree add --detach <dir> origin/main` before chasing it, and remove that worktree only after the background work reading it has ended.
  [A: Real streams, real machines, 2026-11-04 | `pgrep -f`, 2026-11-10]
- Push once per PR, batch docs commits, add no workflow or build step unasked (on 2026-11-08 a push started nine workflows). Do not wait for CI before merging (Boris, 2026-11-04
  and 2026-11-08), but read `gh pr checks` within minutes and fix a red check at once. [A: Every push starts, 2026-11-08 | merging without waiting, 2026-11-08]
- After a push that prints "Internal Server Error" compare `git ls-remote … refs/heads/main` with HEAD; the exit status is not proof. Build fake keys in fixtures at run time
  (`"sk_" + "live_"`) so push protection stays quiet. [A: GitHub can reject a push, 2026-11-04 | Fake credentials, 2026-11-04]
- A shallow clone's oldest commit looks like a root with the whole tree added, so an unreadable file list is "unknown", never "everything"; choose "the last commit" by topology
  (`rev-list --first-parent`), never by timestamp. [A: BUG-106, 2026-11-07 | feature-3, 2026-11-08]
- Bug status moves at merge: write the PR body before queueing a branch, keep a merge driver out of a session shell (it dies with the session), tell Boris the sequential-PR shape
  once. Conflict-marker checks match `<<<<<<<` only at line start with a branch name. [A: Bug status is a merge event, 2026-11-02 | Conflict-resolution scripts, 2026-11-04]

## 3. Build, project file and CI

- After a hand edit of `project.pbxproj` run `plutil -lint` (must say OK), quote paths with `+`, give each new file its four entries; never run XcodeGen (retired, it rewrote every
  ID). Why: an unquoted `ControlToolRunner+Agents.swift` broke CI ("Unable to read project"). [A: A file added to project.pbxproj, 2026-10-25 | HSplitView ignores, 2026-09-26]
- Never call the environment broken from truncated output (`| head`): read the last lines and exit code for the clean tree and mine; the "CoreSimulator is out of date" warning is
  harmless. Without xcodebuild: `swiftc -parse-as-library` over `MarkView/**/*.swift`, Info.plist, ad-hoc codesign. [A: "Unable to read project", 2026-10-25]
- A new top-level page in `Resources/Editor` goes into the "Build Web Editor" script in `project.pbxproj`, or `Bundle.main.url` is nil and the web view is blank; after a build
  `ls <App>/Contents/Resources/Editor/`. [A: New files in Resources/Editor, 2026-09-24]
- The CI compiler is not the local one: three or more `+` operands with a ternary, `??` or closure fail "unable to type-check" on CI only; use `+=`, interpolation, a named closure
  with `-> String`, typed steps in hot loops. Push early so CI compiles the branch; compare a long CI step with earlier runs before calling it a hang.
  [A: GitHub's compiler, 2026-10-25 | The CI compiler is not the local, 2026-11-04]
  2026-11-27: before committing, grep the added lines for that pattern (`git diff -U0 | grep '^+'`, two or more ` + ` with `?`, `??` or a
  closure) and rewrite every hit; the local `-warn-long-expression-type-checking=100` does not report them (CI has Xcode 26.6, local 27.2).
  Why: PR #458 merged with such a chain and turned main red (build, hosted-build, cockpit, backdrop); fixed in 7.13.1.
- A change to a file in a `.github/workflows/*.yml` `paths:` runs every `bash tools/tests/...` line of that workflow before merge (a failing step hides the rest); a new tool also
  updates the tool-count tests and classification table. Why: PR #400 merged with two other workflows red. [A: Cockpit gate, 2026-11-14]
- A file that gains a dependency breaks every standalone suite that compiles it, far from the cause: `grep -l <file> tools/tests/*.sh`, run each, add the file or a stub to its
  script (SourceKit "cannot find type" is noise until a compile); a stand-in class in a test file needs the members the shipping code now calls. Run
  `./tools/tests/run.sh --changed` without `--tier`, and the gui tier once on the integration tip before a release.
  [A: A model file that gains, 2026-11-03 | a moved or re-wired file, 2026-11-15]
- A red shard on main after a green PR run: compare the merge commit's tree with the PR head (`git rev-parse A^{tree} B^{tree}`), read the assertion and look up
  its history in earlier failed runs before acting; never rerun it blindly. `WelcomeScreenHostTests` animated-frame checks stall on runners (matrix 11-18, aurora
  then bugs 11-25, identical tree green on the PR). Why: a blind rerun failed again on another backdrop ("Failed again!!!"). [A: PR #438 main run, 2026-11-25]

- 2026-11-26: before pushing a change to Swift sources, run CI's two log checks on a clean build: `./tools/lint/build-warnings.sh --log
  <app build log> --log <swift test log>` and `python3 tools/ci/unused-import-changes.py --base <base> --compiler-log <app build log>`.
  Why: a grep of the xcodebuild output for warnings missed an unused `addTaskUnlessCancelled` result and an unused import in a new
  Core file, so the build job of PR #453 and main failed and needed 7.10.1. [A: SideBySide, 2026-11-26]
  2026-11-27: "Unused-import baseline has slack in the selected files" (exit 1) means a change made an allowed import used; the CI
  wrapper has no `--tighten`, so run `./tools/lint/swiftlint-unused-import-ratchet.py --compiler-log <log> --files <changed files>
  --tighten` and commit the shorter `swiftlint-unused-import-allowlist.txt` with the change. [A: PR #460, 2026-11-27]
- 2026-11-27: hosted tests that open the control socket need a short `MARKVIEW_SOCKET_DIR` (`mktemp -d /tmp/mvhost.XXXXXX`, as the
  suites do): a socket under the session scratchpad is 134 characters, over the 104 a Unix socket path may have, and
  `testRemoteRelayAndControlSocket` stops with "the control socket is not listening". [A: PR #461, 2026-11-27]
- 2026-11-27: a test appended at the end of a test file can land in another class (`ControlToolRunnerTests.swift` ends with
  `RemoteBrowserHostTests`); an `-only-testing:` selector with the wrong class runs 0 tests and still "passes". List the file's classes
  (`grep -n "^final class"`) before adding, and check that the test name appears in the "Test Case" lines. [A: PR #461, 2026-11-27]
- 2026-11-27: CI's unused-import analyzer takes about 300 s for `ArchitectureStore.swift` (87 s on this Mac, the same before and after
  PR #460), the per-file limit: a run that analyzes it can time out whatever changed (main 9477785d). Time the file locally against
  the old content with the same compiler log before blaming a change. [A: PR #460 main run, 2026-11-27]

- 2026-11-27: to see whether Codex started subagents, read the `collab_tool_call` items of its `--json` stream (`wait` while it waits
  on them); watching `~/.codex/sessions` during the run showed nothing even for the parent in 8-30 s runs, so the rollout is not a
  live signal. [A: PR #462, 2026-11-27]
- 2026-11-27: two hosted tests of one suite share the fixture's folder; a test that counts files or log lines there must count only
  what it left (a baseline taken at its start), whatever order XCTest runs the methods in. [A: PR #462, 2026-11-27]
- 2026-11-26: a tool added to a CLI run changes its output stream; replay a recorded stream of that tool through the provider's
  parser before shipping. Why: Claude's parser treated every tool input except the known read tools as the streamed answer, so the
  `Agent` tool's subagent task would have reached `answerDelta`; the red run showed it live. [A: ClaudeStreamParser, 2026-11-26]
- 2026-11-26: write source code through a quoted heredoc (`<<'EOF'`). Why: an unquoted heredoc turned Swift's `$0` into `/bin/zsh`
  and cost a hosted build. [A: shell, 2026-11-26]

## 4. Testing: harnesses, real data, evidence

- A new check is evidence only if it fails without the fix: show it red on origin/main or under a deliberate mutation, in the same run as green; run a suspect check ten times.
  [A: Replacing a blocked script, 2026-11-07 | X-Ray comparison by date, 2026-11-08 | a defect visible in my own render, 2026-11-09]
- Run a new check or heuristic over every real unit (all prototypes, the person's snapshot, the reported file), choose thresholds on the real haystack and name the corpus; fixtures
  prove geometry, not text. Why: a lint that looked clean on 12 screens flagged 7 of 40 real ones.
  [A: Measure a heuristic, 2026-11-03 | A narrow rule needs, 2026-11-03 | A layout fixed on a clean, 2026-11-04 | A source map must be checked, 2026-10-31]
- Test an outside program's contract against the real program (a pty for a CLI, real `claude -p`/`codex exec`, the real stream-json): a stand-in proves only the app side, and check
  the state an action leaves behind. Verify on the tool, model and effort the app uses, with the real history, over several runs.
  [A: A stand-in that writes, 2026-11-03 | Check a prompt against the real, 2026-11-03 | "MarkView eats all resources", 2026-11-04]
- Assert the exact state against what the real consumer accepts: a test of what the code happens to produce pins the bug (`hasSuffix(".")`), and a check that accepts the failure
  state ("degraded") proves nothing. [A: A test value must keep, 2026-11-04 | UI Studio automatic repair, 2026-11-14]
- Do not pin facts that drift (a line number): derive them from the fixture at run time; run every harness that touches a changed module before committing; a harness compiled from
  the main tree runs OLD code, so compile from the worktree and check the first output. [A: Harness checks must not pin, 2026-09-30 | Prototype audit, 2026-11-03]
- "Known failure, not mine" is still a failure: run every suite at the start, write down the red ones, fix them in their own branch; find the commit that broke a test and read its
  message to decide test or app, and change the app only with approval. [A: five suites that were, 2026-11-08]
- Harness hygiene: `WKWebsiteDataStore.nonPersistent()` and two runs in a row; an empty `"${1:-}"` is absent, `git status` after a new harness; no `timeout` on macOS; quote `=====`
  in zsh. In `main.swift` declare top-level `let`s above the `Task`/`application.run()` entry (segfault otherwise); `orderOut`, not `close()`; a window-less WKWebView cannot
  snapshot; print unbuffered with named steps and a time limit.
  [A: five suites that were, 2026-11-08 | UI Studio automatic repair, 2026-11-14 | The CI compiler is not the local, 2026-11-04]
- Watch progress, not total time (stop after 120 s without a reported check, cap 20 min); give timing assertions a window; compare extracted text without white space; use a
  `window` marker plus DOM node identity, not `performance.timeOrigin`. The first CI run is part of the verification.
  [A: X-Ray comparison by date, 2026-11-08 | Beautiful PDF export, 2026-11-07 | A palette that reads, 2026-11-08]
- Feed awkward and oversized inputs: a 207 s recording (`isFinal` held only the last minute), overlapping folders and symlinks, damaged entries, long unbreakable labels and ids.
  [A: The final result, 2026-11-02 | a collection that is keyed, 2026-11-08 | New optional fields, 2026-11-04 | A layout fixed on a clean, 2026-11-04]
- Reproduce a layout bug on the real view: host the shipping view in a borderless `NSWindow` far outside the displays, read the frames of the AppKit hosts, write a PNG
  (`cacheDisplay`, `ImageRenderer`); gestures need `orderFrontRegardless()`. [A: A fixed sheet width, 2026-11-08 | BUG-107, 2026-11-08 | a drawing in a flexible, 2026-11-08]
- `cacheDisplay` renders no blur or compositing filter: judge only gradients, opacity, shadows. Motion without a screen: read `presentation()` twice, or render it twice and compare
  pixels; test Reduce Motion by swapping the `NSWorkspace` getter and posting the notification. [A: a picture from `cacheDisplay`, 2026-11-09]
- A harness that clicks through `window.sendEvent` depends on key-window state (the CI runner dropped every click): hit test and call `mouseDown`/`mouseUp` on the hit view; use a
  DOM click for session checks. [A: Harness clicks through, 2026-11-04]
- A "fixed" bug that returns: list every UI that edits the same state and read the stored data for which wrote it; for "not saved" read stored files and history first; when "this
  is not what I did", run the code on the real data before asking for examples.
  [A: A "fixed" bug reported, 2026-09-30 | A bug without a repro, 2026-09-30 | Data the person asked for, 2026-11-04]
- A separate process does not see the app's settings: read `~/Library/Preferences/com.markview.MarkView.plist` with `plistlib` and print one named key (it holds API keys); never
  `defaults read | grep` a suspected key; "key absent" from `defaults` is not proof. [A: A separate process does not, 2026-11-03 | Prototype audit, 2026-11-03]
- To prove "never starts X" make X impossible to start (binary absent) and read the tool's source for flags that promise "only X"; never `curl` a dev server a Studio session uses.
  [A: Proving "never starts X", 2026-10-01 | A model-written rule, 2026-11-04]

- A `URL` value caches its resource values (`resourceValues(forKeys:)` returns the modification time of the first read), so a test that reads a file signature twice through one long-lived `URL` sees a stale time; build a new `URL` for each read, as the store does. [A: xray-content-tests, 2026-11-16]

- 2026-11-24: drive a recovery path (Retry, Continue) through the real runtime before trusting it. Why: Cockpit's "Retry prerequisite"
  had never saved a retried step's result (`saveHostResult` needs a running step, the record stayed paused/failed) and every retry ended
  interrupted; only the new integration check that answers an Ask me gate and retries found it.

- 2026-12-17: never keep a file a long-lived process needs later in `/tmp`. `com.apple.tmp_cleaner` runs at 00:00 and removes
  files there that were not touched for about three days (sockets survive); reading a file does not count on APFS. Why: the
  Cockpit runtime's TLS identity in `/tmp/mvt-<uuid>` vanished while its server ran, every request failed and a paused run
  could be neither revised nor ended (BUG-142). Keep such files in Application Support with a lifetime lock, and when a run
  "cannot start", read the run file, the plan screen through Accessibility and the runtime's own tool before guessing.
  [A: BUG-142, 2026-12-17]
- 2026-12-17: insert a new test method by the class's own closing brace, never by an anchor near the end of the file, and
  compare "Executed N tests" with the methods the suite lists. Why: an anchor-based insert put the BUG-142 check inside a
  private actor below the class; the suite passed with 4 of 5 tests and the new one never ran. [A: BUG-142, 2026-12-17]
- 2026-12-17: run `tools/lint/architecture-lint.sh` and `./tools/tests/run.sh --tier pure` on every PR of a series before its
  merge, not only on the first. Why: #524 added `try? ... decode(` (silent-decode, AR-36), was merged without the lint, turned
  main's `cockpit` and `pure-tests` checks red and cost a fourth PR and a second release (7.54.4). [A: BUG-142, 2026-12-17]

- 2026-12-17: when a fix also normalizes records on load, a test that reads the result back through that loader cannot see
  whether the writer was fixed; check the in-memory record (what the screen shows) as well. Why: BUG-143's runtime check passed
  with `stop()` unfixed, because `CockpitRunStore.load` settled the step; the negative check caught it. [A: BUG-143, 2026-12-17]

- 2026-11-26: run several GUI suites with `./tools/tests/run.sh --jobs 1 <names>`. Why: on BUG-130 two of three suites failed in the
  build ("database is locked" on `MarkViewHostedTestsDerived/.../build.db`) because the runner started them at once in the same derived
  data; read a red suite's first error before blaming the change. [A: BUG-130, 2026-11-26]
- 2026-11-26: when a status or rule in two layers must agree (Temporal workflow and Swift record), let one decide and send its decision
  to the other (`continuesAfterFailure` before the step, `continuedAfterFailure` overwritten after it), and keep running histories on the
  old rule with `workflow.GetVersion`. Why: the planner prompt promised "only a prerequisite pauses" while the workflow paused on every
  failure, and a vivaa run waited a day. [A: BUG-130, 2026-11-26]

- 2026-11-26: most hosted test files are `extension EditorHostTests`, so `-only-testing:MarkViewHostedTests/<FileName>` silently runs
  only the files that are real classes. Select their methods as `EditorHostTests/<method>` and compare "Executed N tests" with the
  number you meant to run. [A: parallel work, 2026-11-26]
- 2026-11-26: a concurrency test must fail when the work runs one at a time: assert the overlap (peak > 1, or a barrier every call
  waits behind), never `peak == limit` (equal at limit 1); answer later items first so an order bug shows; prove it red by setting
  the limit to 1. Why: three new tests passed with the limit at 1 until the assertion changed. [A: one-shot runs side by side, 2026-11-26]
- 2026-11-26: a path that checks the real CLI login first (the X-Ray automatic pipeline) cannot run on CI; check it once live with
  a temporary hosted test that wraps the real `CLICompletion.run` and logs each call's start and end, then delete it (no test-only
  switch in the app). [A: one-shot runs side by side, 2026-11-26]

- 2026-11-27: many Cockpit hosted tests are `extension EditorHostTests` in files named after another class (`CockpitPolicyHostTests.swift`,
  `CockpitHostBridgeHostTests.swift`, `CockpitChildHostTests.swift`): `-only-testing:MarkViewHostedTests/CockpitPolicyHostTests` selects
  nothing and still reports success. Select `EditorHostTests/<method>` and check the "Executed N tests" count. A suite script that names
  its test methods (`cockpit-runtime-integration-tests.sh`) runs a new method only when it is added there. [A: parallel steps, 2026-11-27]
- 2026-11-27: in zsh an unquoted `$sel` holding several `-only-testing:` flags is one argument (xcodebuild: "Unknown build action"); build
  the list as a bash array inside `bash -c`. `XCTAssert*(await …)` does not compile (autoclosure): bind the value to a `let` first.
  [A: parallel steps, 2026-11-27]

## 5. The app-probe and live checks (no visible windows, no crashes)

- Never drive UI in the user's live app: automate the Debug build in `/tmp/MarkViewDerivedData` or a scratch copy, confirm first which window and folder is key, and leave
  destructive actions (close, delete, discard) to the person. [A: Don't drive UI in the user's live app, 2026-09-24]
- A scratch copy has its own `PRODUCT_BUNDLE_IDENTIFIER`, a unique process name (System Events addresses by name), a throwaway project and a short `MARKVIEW_SOCKET_DIR` (`sun_path`
  holds 104 bytes); `HOME` alone does not move app data (the probe sets `HOME` and `CFFIXED_USER_HOME`). Drive it by pid through AX, never by coordinates.
  [A: Check a second instance, 2026-11-03 | A Unix socket path, 2026-10-25 | Driving a background test copy, 2026-09-27]
- Kill only a pid whose `ps -o command=` shows the scratch path, listed in the same command, never one remembered from an earlier turn (a launch test once killed Boris's app);
  clean up test files by identity (the session id the run reported), never by "small and recent".
  [A: Launch tests must never, 2026-09-26 | Check a second instance, 2026-11-03 | A stand-in that writes, 2026-11-03]
- Capture only the test window (`screencapture -l<id>`, id from `CGWindowListCopyWindowInfo` by pid), never full screen or `-R`; a blank occluded WebKit page is not a bug by
  itself. [A: Never take a full-screen, 2026-10-11 | Live checks without disturbing, 2026-10-01]
- Before saying "not checked in the app" run `tools/tests/app-probe` (alpha-0 windows, accessory policy, empty HOME, own socket dir; steps in its README): a hosted copy of one view
  is not the app (in the real pane the tile list was taller than the window). [A: drive the real app invisibly, 2026-11-09]
- The probe keeps the app inactive, so synthetic mouse events reach SwiftUI Buttons but not a `DragGesture`, wheel or pinch: rebuild such a gesture in a lab with the app activated,
  never activate the real app, list it as "not driven in the real app". `snap` shows model layers, `frame` what the render server shows.
  [A: The invisible probe cannot drive, 2026-11-10]
- A probe must never crash (a hidden window does not hide the system crash dialog): validate step arguments, pass `bridge-contract-tests` and `bridge-contract-web-tests` first, and
  after each run `ls -t ~/Library/Logs/DiagnosticReports | head -3` for a new `MarkView*.ips`. [A: a probed test copy crashed, 2026-11-15]
- A probe reads Keychain attributes, never a secret: the system prompt window is not hidden and the main thread waits behind it (Keychain reads belong off the main thread). `agy`
  keeps its sign-in in the Keychain: link only what a check needs. [A: A probe must never make, 2026-11-10 | Never run a signed-out test, 2026-11-14]
- Test a signed-out path with the output redacted from the first run, never print a login link or pasted code, and say in one line what the test is; an empty HOME means signed out
  for `agy`. [A: Never run a signed-out test, 2026-11-14]
- An environment-injected harness gates itself on `getprogname()`: applications the app launches inherit `DYLD_INSERT_LIBRARIES` (a fixture's windows went alpha 0). A blank picture
  of another process: read its env (`ps eww`) first. [A: An application the app launches, 2026-11-10]
- A blank or tiny snapshot of a window I just opened is a finding: run `windows`, read its frame, exercise every path twice (open, open again). `pick` is 0-based over visible
  windows: read the project name in each snapshot and run the script on the previous build. [A: An odd snapshot, 2026-11-10 | UI state belongs to a window, 2026-11-10]
- When window counts look odd, run the same steps on a baseline copy of the shipped build (`ditto`, new bundle id, ad-hoc codesign) before changing code and keep the log field that
  tells branches apart; afterwards `defaults delete`, remove `MarkView-<id>`, `lsregister -u`. [A: A file open already gets, 2026-11-02]
- Click each new control once in a second instance, and make sure its parent supplies every environment object it reads: a build and a screenshot run no actions.
  [A: A new control in a view, 2026-10-14]
- `pgrep -f`/`pkill -f` match their own command line (exit 144, a Monitor that never ends): wait by pid (`kill -0`) and kill the pid you started; a background script must not
  outlive the worktree it reads. [A: `pgrep -f`, 2026-11-10]
- Run probes few times and hidden, never in loops on his own application (Boris: "stop creating StrikeDesk windows"); `alphaValue` 0 stops page rendering, so check a hiding trick
  against the baseline. [A: A hidden "Script error.", 2026-11-04 | Data the person asked for, 2026-11-04]

- 2026-11-24: a real agent in the probe's empty HOME stops at Claude Code's folder-trust prompt ("No, exit" is the default) and the step
  then waits with no sign of life. Give the probe HOME a copy of `~/.claude.json` with `hasTrustDialogAccepted` for the fixture path
  (never edit the real file), unset `CLAUDECODE`/`NO_COLOR`, and drive buttons below the fold with the cockpit-e2e probe's `press`
  (AXPress), not app-probe's `clicklabel` (it clicks coordinates outside the window).

- 2026-11-24: an app probe's `MARKVIEW_SOCKET_DIR` must be short (`mktemp -d /tmp/mvs.XXXXXX`): a socket path over ~104 characters
  makes `AgentToolServer.socketPath` nil, so agent terminals start without `--mcp-config` and say the MarkView tools are unavailable.
- 2026-11-24: unit and runtime tests passed while every managed step that commits failed with a real agent: the existing "Fix bugs"
  audit forbids commits. Run a feature that changes how agents work through the real agent on a fixture before the PR, and read the
  step's failure text, not only the status.

## 6. Release and install

- Never quit, kill, restart or reinstall the running MarkView (Boris works in it with live terminals): build into `/tmp/MarkViewDerivedData` or `./release.sh` without `--install`
  and let him install. An install ends the Claude Code session in its terminal and any background agent: install only when none runs.
  [A: Never restart the user's, 2026-09-24 | Installing MarkView ends, 2026-11-04]
- Relaunch with `env -u NO_COLOR -u FORCE_COLOR open -a …`, never by running the binary from an agent shell (`NO_COLOR=1` turned every terminal black and white); when output
  "suddenly" changes read the app's env (`ps -E -ww -o command= -p <pid>`). [A: A launch from an agent shell, 2026-09-27]
- Before deleting other copies run `spctl -a -vvv -t exec` on the one that stays and check `xattr` for quarantine; `release.sh` notarizes with the `markview-notary` profile.
  [A: Keeping one installed copy, 2026-09-29]
- After every publish run `gh release view v<version>`: `gh release create` can fail with HTTP 500 while `release.sh` exits 0; rerun only that line from the same clean worktree.
  [A: `gh release create`, 2026-11-04]

## 7. Swift concurrency, processes and task ownership

- Never call `Process.waitUntilExit()` or run git synchronously on the main thread, and read the pipe concurrently with the wait (64 KB buffer deadlock); everything starts through
  `Subprocess`. Why: opening a 1,200-file folder hung. [A: Зависший UI, 2026-05-31]
- Process exit and pipe EOF have different owners: a bounded runner watches the exit apart from EOF, drains both streams without blocking and escalates an ignored SIGTERM; forked
  terminal children close unrelated descriptors. Test a child whose descendant keeps stdout open and a hung child. [A: Process completion and pipe EOF, 2026-10-29]
- A `terminationHandler` needs the `Process` retained by a process-wide owner, not an instance of a short-lived object; `Subprocess` holds it.
  [A: Process.terminationHandler требует, 2026-05-30]
- `/bin/sh -c "exec <cmd>"` changes the exit status of a compound command: run the line as given, put the process group on the shell (`POSIX_SPAWN_SETPGROUP`), `killpg`, pass the
  folder as `$1`. [A: `exec` in front of, 2026-11-04]
- `defer { busy = false }` has not run when the Task chains into a job guarded by the same flag: clear the flag before the chained call. A step whose caller needs its result waits
  for the running one; never "skip if already running". [A: `defer` in a Task, 2026-09-24 | "Skip if already running", 2026-10-04]
- Whatever starts behind a prompt or callback captures a generation and does nothing if it changed (microphone, stream callbacks, overlapping loads checked after every await); a
  cancellable timeout task returns on cancellation without resuming the NEXT waiter.
  [A: Cancel must reach async, 2026-09-26 | X-Ray comparison by date, 2026-11-08 | UI Studio automatic repair, 2026-11-14 | Understand answers and image, 2026-09-27]
- Recordings, streams and processes are owned by the model, not by a view's `@StateObject`; temp files are unique and deleted after use. [A: Долгоживущие вещи, 2026-09-26]
- A write to a non-blocking descriptor has an owner for the unsent part: keep order, finish on a write source (EINTR retry, wait on EAGAIN), never block the main thread. Why:
  prompts over 1 KB were cut at 1022 bytes. [A: Write to a PTY, 2026-09-26]
- Queue external requests (Finder open) durably and drain at every moment the receiver may become eligible; a notification is only a "check the queue" signal and never branches on
  "is a window visible". Verify with `open -n -a <DerivedData app> <path>` and a log grep. [A: Fire-and-forget notifications, 2026-09-17]
- A step that starts by itself after another is background work with a banner, never `busy`; later steps wait for earlier ones. [A: A simulation must answer, 2026-11-14]
- Loops over many files or lines that create Foundation objects run in `autoreleasepool` (8 MB chunks; measure peak memory with `/usr/bin/time -l`); do not hash large or binary
  files; skip build caches and worktrees. Why: 650 MB of logs peaked at 1.18 GB, then 92 MB. Work on every line of a child's output runs off the main actor, coalesced.
  [A: Scanning large files, 2026-09-26 | "MarkView eats all resources", 2026-11-04]
- Make a list unique where it is built if it will be keyed (`Dictionary(uniqueKeysWithValues:)` aborts on a repeat); read a crash report's faulting-thread frames first.
  [A: a collection that is keyed, 2026-11-08]
- Never dispatch on `Any` downcasts of collections (an empty array matches every `as? [T]`); tell booleans from numbers with `CFGetTypeID == CFBooleanGetTypeID()` (`NSNumber` 0 and
  1 match `is Bool`); `await manager?.activate() ?? "error"` turns success into the error when nil means success.
  [A: An empty array passes, 2026-10-24 | JSONSerialization numbers, 2026-09-26 | Optional-success closures, 2026-09-27]

- 2026-11-26: a helper that takes `isolation: isolated (any Actor)? = #isolation` runs its task-group body (and so its callbacks) on
  the caller's actor only when it passes `isolation:` to `withThrowingTaskGroup` and the body uses the parameter; without that the
  callback ran off the main thread. Assert `Thread.isMainThread` in the callback of such a helper's test. [A: SideBySide, 2026-11-26]

- 2026-11-27: a struct whose methods call a `@MainActor` class must be `@MainActor` itself, or the call is "main actor-isolated in a
  synchronous nonisolated context". A barrier that members wait behind (`CockpitGroupAudit`) needs a way out for every member that
  will not arrive: an `abandon()` on early returns (a `defer`) and on cancellation, or the others wait forever. [A: parallel steps, 2026-11-27]

## 8. UI: SwiftUI and AppKit

- A view that shows an object's state observes that object (`@ObservedObject`/`@EnvironmentObject`) and nested observables forward `objectWillChange`; an action over 0.5 s shows
  progress at once. [A: Прогресс не виден, 2026-09-26 | Optional-success closures, 2026-09-27]
- `.toolbar` content does not get the window's `environmentObject` (SIGTRAP at launch): pass objects as parameters, launch the built app after toolbar changes. Menu enabled/checked
  state comes from a value-typed `.focusedSceneValue`, not a property of a focused object. [A: Содержимое .toolbar, 2026-09-26 | Menu commands don't observe, 2026-09-24]
- A view that mirrors state which can change while it is unmounted reconciles from the state on appear (compare the one value that matters, not a derived string).
  [A: A change observer must not live, 2026-11-02]
- An edit has one owner: never mutate an `NSTextView` and its `inout` binding in one call (text flashed in and vanished); async text goes only to the originating window's first
  responder; an image-only paste needs `readablePasteboardTypes`.
  [A: Never edit a text view, 2026-09-26 | Cancel must reach async, 2026-09-26 | Understand answers and image, 2026-09-27]
- `HSplitView` ignores `idealWidth`: restore widths with `NSSplitView.setPosition` after first layout (`LeftPanelWidthKeeper`). Two flexible siblings split width equally: bound the
  secondary pane with `maxWidth`, give a sheet `idealWidth`/`idealHeight`. [A: HSplitView ignores, 2026-09-26 | BUG-107, 2026-11-08]
- Never let a data-driven label set a width: `fixedSize()` on such text is a latent overflow, a fixed-width frame centres the overflow and cuts both edges, a fixed-size drawing
  sets its container's minimum (measure an empty box, draw scaled in an overlay). Bound labels (`frame(maxWidth:)`, `lineLimit(1)`, `.help`) and test the widest data.
  [A: A fixed sheet width centres, 2026-11-08 | a drawing in a flexible, 2026-11-08]
- State one window's user can change lives in that window's model (`PanelLayout`, `@WindowStorage`), never in a shared `@AppStorage` (UserDefaults only seeds the next window);
  project data is keyed by the full path; window-scoped notifications carry the window (`post(_:for:)`, `isFor`); no `static var`/`.shared` holds what a window shows; web
  `localStorage` is shared too (`EditorWindowPrefs`). Test "the other window keeps its value" by reading the key in the second window AFTER the first changed it.
  [A: UI state belongs to a window, 2026-11-10 | @AppStorage is app-wide, 2026-09-27 | A file open already gets, 2026-11-02]
- A palette that reads global state cannot differ per window: publish it in the environment and set `NSWindow.appearance`; migrate mechanically with a masking script (dry run
  first) and the compiler as oracle. [A: A palette that reads, 2026-11-08]
- Never replace `NSWindow.contentViewController` of a window the person may have resized (it collapsed to 249 pt wide): keep one hosting controller and swap `rootView` with a new
  `.id`. [A: An odd snapshot, 2026-11-10]
- Use one shared component for repeated wiring (`DictationInput`, `IntakeAttachmentBar`); it must not need `workspaceManager` in the environment (sheets and panels lack it); for
  "make X everywhere" grep every place text goes to the assistant and list file and line first. [A: One shared component beats, 2026-11-10]
- A nested `LazyVGrid` below the fold crashed on the advertised `AXScrollToBottom`: use an eager `Layout` for bounded collections and invoke advertised scroll actions after
  resizing. [A: Exercise advertised, 2026-11-11]
- A new view maps the approved prototype's layout and behaviour onto the app's own tokens (read `:root`), labels primary actions visibly (▼ means fold, use "⋯" for a menu), shows
  by default what a reader can take in (dense AI relations only around the selection), and is looked at beside a neighbouring view on a folder of the person's size.
  [A: A new view uses, 2026-11-04 | The first picture decides, 2026-09-30]
- A diagram uses the room the window has: derive zoom from the width, scale text and lines together, size it from every quantity that fills it, show trigger, actor and what
  MarkView does beside each arrow; "no overlap" is not "enough room". [A: a transition diagram must, 2026-11-08 | a defect visible in my own render, 2026-11-09]
- A file the app itself puts outside the project (PR cache, temp copy) counts as part of the open project (`isFileInCurrentWorkspace`), or opening it switches the workspace.
  [A: Файл вне папки проекта, 2026-09-26]
- A popover or list that is a private part of a big view cannot be rendered alone: make it its own `View`; give a view that depends on a big session object the one function it
  needs. [A: a flow that is only data, 2026-11-09 | A field's height is measured, 2026-11-04]

## 9. WKWebView, the JS bridge and editor pages

- Check editor UI in real WebKit (off-screen `WKWebView` over a local server or scheme handler), not Chrome; an element toggled with `hidden` whose CSS sets `display` needs
  `[hidden]{display:none}`, with `!important` against `!important` libraries (CodeMirror). [A: Verify editor UI in WebKit, 2026-09-24]
- A flex item holding a canvas needs `min-width: 0`; a user-resizable field in a flex column needs `flex: none` and a plain `height` (`border-box`); fit a growing field last
  (twice, plus `ResizeObserver`), border included. [A: Confirm which panel, 2026-09-24 | A resizable field, 2026-11-05 | A field's height is measured, 2026-11-04]
- A hidden page has `visibilityState: hidden`: transitions and entrance animations stall. Add `* { transition: none !important }` before a screenshot; QA windows report visible
  occlusion while ordered in. Never pace work with timers in an off-screen web view (use a `MessageChannel`).
  [A: A field's height is measured, 2026-11-04 | Offscreen WebKit windows pause, 2026-11-11 | Beautiful PDF export, 2026-11-07]
- In a hidden page a node can lie under a panel or outside the viewport (expand, centre and pan before pointer tests), and a focused field refuses a snapshot overwrite (blur
  first). [A: Cleanup that compares, 2026-11-05 | A node card is built, 2026-11-04]
- A bare "Script error." has three causes: scripts loaded from per-file `file:` URLs (serve one origin via a `WKURLSchemeHandler`), our own injected script (a name declared as both
  `var` and `function`; try/catch recording the stack), and a runtime rethrowing the page's error with `setTimeout(throw)` (use `reportError`). A UI check waits a frame and asserts
  no `error` event. [A: "Script error." is WebKit, 2026-11-03 | A hidden "Script error.", 2026-11-04 | A runtime that calls, 2026-11-04]
- The app serves a resource the page cannot read at a URL (`markview-doc:`); the editor's text stays byte for byte what is on disk, an address rewritten for display keeps the
  author's value in a data attribute, and after finding such corruption search the person's repositories. [A: A document's text is never, 2026-11-03]
- A file kind the page may send is checked in Swift by its first bytes, never by name or the page's claim (SVG refused); a stored path is one relative path (no `..`, no scheme),
  validated first so a refusal changes nothing. [A: Cleanup that compares, 2026-11-05]
- Measure the round trip before promising an editable preview of a structured Markdown file (the converter replaced front matter by a table); text selected in the rendered view is
  not the Markdown source. [A: A resizable field, 2026-11-05 | Text selected in the rendered, 2026-09-27]
- Update the one element that holds a changed value (`entry.label.textContent`), never `textContent`/`innerHTML =` on a container that gained children; test every edit path with
  all parts present; give a new control its own class before its CSS (a copied `rm-desc` broke 15 checks); do not clear the value a cleanup function compares against.
  [A: A node card is built, 2026-11-04 | Cleanup that compares, 2026-11-05]
- Two screens of one page need their own state keys (`stateKey()`), clear mode-only state on enter and leave, and key a "do once" guard by everything that makes the work valid
  again. [A: X-Ray comparison by date, 2026-11-08]
- A render step whose cost grows with page size is paid per item (a `<style>` element restyles every element): draw in chunks with the body hidden (about 600 ms), measure "frozen"
  with a timer-gap meter, time the real reported file, check the other side of the bridge (per-block SQLite writes took 28.8 s under a lock).
  [A: A render step whose cost, 2026-11-07]
- A main-frame load blocked by a content rule list fails with `WebKitErrorDomain` 104 (report a policy block); `loadHTMLString` under a rule list is blank (serve from loopback); a
  blocked parser-inserted script fires `error` after `load` (install the stand-in when the tag enters the document) and an allowed address is never replaced.
  [A: A main-frame load blocked, 2026-11-04 | Replacing a blocked script, 2026-11-07]
- Zoom by scaling the container's bounds, not `pageZoom` (the CSS viewport must not change); a fragment-only navigation keeps the old document (load `about:blank` first,
  `StudioPageLoad`); a switch set in the current page is lost on the next page (keep it in the runtime config, reinstall the user script; replays crossing a page load run step by
  step and count `didCommit`). [A: Zoom a WKWebView, 2026-11-04 | UI Studio automatic repair, 2026-11-14 | A page loaded during recording, 2026-11-04]
- WebKit asks `decidePolicyFor` about a redirect target before `didReceiveServerRedirect` (take the "from" in `didStartProvisionalNavigation`); an unhandled rejection's
  `reason.stack` has no message line (add `name: message`). [A: WebKit and the UI Studio log, 2026-11-04 | UI Studio "implementing", 2026-11-05]
- Terminal OSC 8 links go through `Terminal.options.linkHandler` (plain URLs through WebLinksAddon): reserve Cmd+click, resolve relative links against the live cwd, and replay the
  emitter's exact bytes (BEL vs ST, `id=`) against the pre-fix page. [A: Terminal OSC 8, 2026-09-26 | Terminal escape-sequence tests, 2026-09-26]
- A sanitizer that strips attributes can break a library's output (KaTeX): allow what the library writes by property name, never by a pattern that rejects bad values. In PDF check
  text with `pdftotext` (the system font wrote U+0138 in place of a Cyrillic letter) and detect the language from running prose only. [A: Beautiful PDF export, 2026-11-07]

- A page that asks the person for something (a file chooser, `alert`, `confirm`) must be answered where nobody sees the window: `WKUIDelegate.runOpenPanelWith` showed a system `NSOpenPanel` inside the off-screen QA player and the step hung. Route every such question through `UserPrompts` (the app shows a panel, a player answers itself, no prompter cancels); a closure property on the session trips the `window-wiring` lint. A web player needs the control to be listed in the snapshot: a hidden `input[type=file]` is shown through its visible `label`. [A: QA runner could not upload a file, 2026-11-16]

## 10. SQLite, stores, file writes and paths

- A column added to an existing table needs a migration (a new step at the end of `SemanticSchema.migrations`, `addMissingColumns`), tested on a copy of an old database;
  `CREATE TABLE IF NOT EXISTS` skips an existing table. [A: New columns need a migration, 2026-09-24]
- A stored Codable gets a lenient `init(from:)` (unknown values fall back, missing fields empty): one bad element fails the whole file and the store is replaced. Round-trip test
  every new field and load a file written before it. [A: New optional fields, 2026-11-04 | Themes: a new manifest field, 2026-11-03]
- A file both the person and the app edit: read-modify-write from disk at the moment of change; new files `.withoutOverwriting` with a number above every name on disk and every
  mention; background reads carry a generation counter; never recreate a deleted file; do not rewrite YAML that cannot be rewritten losslessly.
  [A: Файлы, которые правит, 2026-09-26 | Real streams, real machines, 2026-11-04]
- Data the person asked for outlives the next reopen and change: the next session opens on the state he built (per project, never committed); the app carries what does not change
  and the model returns only what it adds (never make it copy bulky data). [A: Data the person asked for must outlive, 2026-11-04]
- A save that removes a status or variant in use is two steps (the file, then the reassignment); a crash between leaves items readable as "unknown" and the next start finishes the
  move. [A: feature-3, 2026-11-08]
- A scripted edit reads into a variable, edits, writes once (`open(p,'w').write(open(p).read())` emptied a 4,500-line file), asserts `old in s` per replacement and checks
  `git diff --stat`; before deleting a span or a file list every declaration in it and grep each. [A: Scripted edits, 2026-10-01 | Range deletes by marker, 2026-09-24]
- Record a user-triggered event at the action with what is known then, never after an in-memory wait, and share one status rule across every entry into a state; for each automatic
  trigger find the code that produces the transition and prove it on live data. [A: A lifecycle event that waits, 2026-09-27 | Автоматическая фиксация, 2026-09-26]
- Never show or log an API response body or any part of a key (only presence and length): map HTTP status and the provider's identifier-shaped code to a sentence, a next step and a
  short tag. [A: Never show an API response, 2026-09-27 | Хардкод абсолютных путей, 2026-09-03]
- A tolerant parser accepts exactly the expected error (type and path of a requested field) and fails on everything else; read the real answer first and make a fake `gh` answer
  like the real one. Why: one NOT_FOUND field rejected 40 good ones. [A: An all-or-nothing guard, 2026-11-07]

## 11. AI assistants, prompts and CLIs

- Run assistant work headless through `CLICompletion`/`AIOperation` and let the app own the result: a schema, Swift validation (ids, edges, budget, paths that exist), a re-ask
  listing the problems, the app writes the file; a smaller true diagram beats a bigger guessed one. [A: A diagram is useful, 2026-10-07]
- A stateless loop puts the primary sources (his words, every recorded answer, the transcript) into every call; questions come from the feature's open decisions, in rounds with a
  recommended answer; log label, seconds, tokens. [A: A stateless AI loop, 2026-09-30]
- An AI step that settles something writes it into the artifact the next step reads, shows the reviewer settled items and "empty is expected", and gives it an "implementer decides"
  boundary; count what each round produced. [A: An AI loop must write, 2026-10-04]
- An empty or insubstantial answer is a failure: validate substance before caching, keep the previous result and say so. Optional AI detail never holds up a local analysis (build
  the outline first, cache by file signature, bound the explicit AI wait). [A: AI answers: an empty, 2026-09-29 | Optional AI detail must not, 2026-09-29]
- Code reads what names and exports tell (route files, folders), completely and in milliseconds; the model gives it meaning and its list is completed by the scan. A request that
  waits for a model answers in seconds ("preparing"); hand the model the file it would search for; count a deadline per attempt from when it gets a slot, never the queue.
  [A: Do not make a model find, 2026-11-04 | Application deadlines are shorter, 2026-11-04]
- A contract that never varies belongs to MarkView: code in a folder the assistant cannot write (zero-specificity `:where()` rules), never a prompt sentence or a patch appended to
  a model-owned file; baseline-neutral, applied wherever the site is built or opened. [A: A contract that never varies, 2026-11-03]
- Do not make the model emit large fixed code as escaped JSON; check whether a complete answer already parses before asking for more (Copilot over ACP streams its internal
  continuations as one answer); recover truncated files through small valid fragments. [A: Copilot over ACP, 2026-11-03 | Truncated prototype files, 2026-11-03]
- Size the result before designing the request (45 files cannot be one answer): fan out per unit with a router listing `remaining`; never discard what the model said (an empty
  change with a `summary` is an answer); replay the exact request on the real CLI. [A: BUG-051, 2026-11-03]
- When a prompt lets the assistant decline into a field, the caller acts on it or the prompt forbids it; split work by what each problem names; a repair that leaves problems says
  so in the header. [A: A repair path must not, 2026-11-03]
- A model-written rule is checked against the data it serves; prompts state coverage and the mock-up policy wherever they can refuse; a Swift check after preparation is the real
  guard; a schema field the assistant fills needs its meaning in the prompt and a validator. [A: A model-written rule, 2026-11-04 | A finding that blocks, 2026-11-14]
- State a required language by name from a deterministic recogniser (`QALanguage`) and check it on the real assistant over several runs; an open language lets the model pick.
  [A: Name the language, 2026-11-10 | BUG-052, 2026-11-03]
- A prompt that conditions on "uncommitted changes" lists what the app itself owns (`.dde/`, statuses it just set) as expected; verify with headless `claude -p` in a fixture repo.
  [A: Prompts that make the AI check git, 2026-09-27]
- Show small data whole (a shortened list made the assistant refuse), add a deterministic guard, and verify on the app's own tool, model, effort and history over several runs: a
  fix must not depend on the model. [A: "MarkView eats all resources", 2026-11-04]
- Headless `claude -p` needs `--allowedTools WebSearch,WebFetch` and its `permission_denials` read; Codex `error` events are not fatal (only `turn.failed`): unwrap the nested
  message and test model choices with a real `codex exec`. [A: Headless `claude -p`, 2026-09-27 | Codex "error" events, 2026-09-24]
- Never hard-code a path to an external CLI: settings override, candidates (every `~/.nvm/versions/node/*/bin`), then a login-shell `command -v`; configurable in the UI; "not
  found" names what, where and how to fix; check auth with `claude auth status`/`codex login status`; log in through an executable `.command` and `NSWorkspace.open`, not
  `NSAppleScript`; know what a CLI does signed out before polling it. [A: Хардкод абсолютных путей, 2026-09-03 | Never run a signed-out test, 2026-11-14]
- Do not depend on a client's process model (MCP discovery by ancestry): add a path that does not (the app's socket plus the agent's folder) and a one-command diagnosis; a shared
  daemon's cwd is not the agent's, so make the agent say its folder. [A: Don't tie a feature to, 2026-10-05 | A server's working folder, 2026-10-14]
- An operation started for the person reads the setting he made (`CLICompletion.Assistant.chosen`), not what a running session reports, and sends only the current session's turns.
  Open as of 2026-11-14: BUG-048 (`remember` writes a `/model` switch into the project setting).
  [A: An operation tied to a window, 2026-11-14 | Assistant memory must not, 2026-11-04]
- A progress line maps every `CLICompletion.Activity` case (test with both assistants) and always shows an elapsed clock; before "stuck" look at the process (`ps`,
  `/usr/bin/sample`); a refusal based on recent output waits for quiet. [A: A progress line must, 2026-11-10 | A status heuristic must give, 2026-10-25]
- Long prototype runs have explicit, optional deadlines (BUG-030: end on completion, Stop or a provider error; test ACP and native transports); count before trusting a summary (400
  of 891 files were sent) and hand the model original artefacts to copy verbatim. [A: Long prototype runs need, 2026-10-29 | BUG-050, a prototype, 2026-11-03]
- Distinguish the process host from the tool execution host; verify a read-then-edit in fresh and resumed threads, refresh saved context through the provider API, keep the native
  sandbox. [A: Verify remote edits, 2026-10-28]
- A line protocol over a model's stream gets its breaks from events that end a text block, tried on every backend's real stream; a status written at the start of a long run needs a
  way back when the run dies with the app. [A: Real streams, real machines, 2026-11-04]

- 2026-11-26: live checks per CLI: Claude Code's first run in a new folder shows the trust dialog with "No, exit" selected; a PTY
  driver strips ANSI and spaces, matches "itrustthisfolder" and "entertoconfirm", then sends Down and Return. Copilot's configured
  model can disappear (`claude-sonnet-4.5`) and `--model auto` may hit the monthly quota: check both first or report Copilot as not
  run. A `claude -p` prompt after `--tools` is read as a tool name: send it on stdin. In `-p` with `--tools Read,Grep,Glob,Agent`
  the subagents get exactly those tools. [A: parallel work, 2026-11-26]

## 12. Product areas: X-Ray, maps, Studios, workflow

- X-Ray: a file is a leaf (no file content in the map; the file viewer shows changes with the "why"); aggregation stops at `kind === 'file'`; a diff overlay shows the diff's own
  version or maps lines by content; a one-click open is gated on what the node is, not the tab.
  [A: PR X-Ray: файл, 2026-09-26 | Nodes inside files, 2026-09-24 | A loaded diff goes stale, 2026-09-24 | X-Ray comparison by date, 2026-11-08]
- Reproduce map layout bugs on the stored snapshot (`.dde/state.db`, shipping `CodeArchitecture.view`, hidden WKWebView or headless cytoscape-elk) and measure bounding boxes; count
  parts per layer before deciding what is "layout"; long unbreakable labels get `overflow-wrap: anywhere`; use a placement routine's returned size below it.
  [A: Layout bugs: replay, 2026-09-28 | A layout bug is reproduced, 2026-11-04 | A layout fixed on a clean, 2026-11-04]
- Enforce presentation thresholds in the shared node builder for every outline source (keep item ids and positions); a model path and a draft path that build one view agree on
  structure. [A: Normalize cached outlines, 2026-09-28 | A layout bug is reproduced, 2026-11-04]
- UI Studio simulation: describe how the application reads answers once (`envelopes`), never wrap what is already in its shape, make anything a button changes state plus a change
  event, review stored environments once when a field is added, and give an Electron renderer run as a page a simulated preload bridge (a no-op hands it proxies).
  [A: A simulation must answer, 2026-11-14]
- UI Studio dev server: its endpoints (lazy compilation, HMR, `*.hot-update.*`) pass, never simulated; framework data requests (`_rsc`, `next-action`) belong to it; Next 16 allows
  one `next dev` per folder; a past test clock breaks file watchers (webpack/Rspack/Rsbuild keep the real clock).
  [A: Framework data requests, 2026-11-04 | Next.js 16 refuses, 2026-11-04 | A test clock in the past, 2026-11-04 | A runtime that calls, 2026-11-04]
- UI Studio state: probe readiness by TCP connect, not by rendering the page; classify a dev overlay by the framework's own label and a build failure only from compile or bundle
  lines; a restore owns the state until it ends; a selection is a fingerprint, never a position.
  [A: A readiness probe must not, 2026-11-04 | A dev overlay is not, 2026-11-04 | A selection is identified, 2026-11-04]
- UI Studio repair: a route with a placeholder is a family of pages (never load or save it as prepared); module-loading failures are code or server, never data; "current" is a
  question about contracts only; a replacement test value keeps the shape libraries check (a signed JWT).
  [A: UI Studio automatic repair, 2026-11-14 | A test value must keep, 2026-11-04]
- Prototype Studio: "styled" is not "looks like the real app" (render both at one viewport, list the differences); pair "content exists" audits with a geometry check of clipping
  boxes and a check of file content (BUG-053); a unit's sync is "unknown", never "in sync", when its sources are not fully known; run an incremental sync once with the real
  assistant on a change that touches shared data.
  [A: "No longer raw HTML", 2026-11-03 | BUG-053, 2026-11-03 | Prototype audit, 2026-11-03 | Sync baseline, 2026-11-03 | Incremental sync, 2026-11-03]
- Moving a hard-coded table into data: move the old table first and run the unchanged suites, then grep every status literal (`== "closed"`, `isPastExplore`) and replace each with
  a role or workflow lookup; when code and a record disagree fix the record through MarkView and tell Boris. [A: feature-3, 2026-11-08 | a flow that is only data, 2026-11-09]
- A harness that drives UI by labels breaks with each wording change: update `tools/tests/cockpit-e2e` in the same change and give unlabeled controls an accessibility label.
  [A: A screen the person supervises, 2026-11-14]
- 2026-12-10: an example in Boris's request (a Go service, a payment run) is not the scope; a feature record that names one language, framework or project in its
  title, requirements or out-of-scope list is checked against "would this work on any repository MarkView opens?". Reworking a feature record: the MarkView tools change
  the title, Idea, understanding states and objects, not Problem, Scope, understanding notes, decision `applied` or the slug; those need his consent for a hand edit
  (rename the folder plus every `feature:`/`id:` line, then read the feature back). Why: the intake built "Go Execution Map" from his Go example; he renamed it Code Organism.

## 13. Diagnosing hangs, performance and crashes

- A hang or beachball: `/usr/bin/sample <pid> 3` first and read thread 0; `ps -o %cpu,state` (0% and `S` is blocked, high CPU is a busy loop); use full paths `/usr/bin/sample`,
  `/usr/bin/log` (a zsh wrapper shadows the short names). Why: three guesses wasted cycles, the stack named `GitClient.refresh` at once. [A: Зависший UI, 2026-05-31]
- A slowness complaint: get the scale (seconds or minutes) and read timestamped logs before a hypothesis; a cause must explain the observed order of magnitude (parsing costs
  seconds; blocking and per-item `main.sync` cost minutes). [A: Диагностика перформанса, 2026-05-30]
- "Eats all resources": measure each process (`footprint <pid>`, `vmmap --summary`, `top -o cpu`, `*cpu_resource*.diag`) before blaming one: CPU reports first, then `sample`, then
  a benchmark of the suspect on a copy of real data; a loop over work items must not re-read a file; keep `markview_*` calls few while diagnosing MarkView.
  [A: "MarkView eats all resources", 2026-11-04 | For a slow or spinning app, 2026-11-09]
- Both processes idle while the run is slow means waiting: sample both; measure the cost model before changing a threading rule.
  [A: Beautiful PDF export, 2026-11-07 | A render step whose cost, 2026-11-07]
- When a report names a suspect, measure it before fixing; when a fix is scoped to one flow, grep the sibling flows that share the mechanism; trust no diagnosis (mine included)
  until the real collector ran on real data. [A: A guard fixed for one entry point, 2026-09-27 | BUG-106, 2026-11-07]
- 2026-11-25: when a bug or feature handoff arrives, call `markview_issue_context` first and move the status (`ready`/`fixing`) before the first edit; read it again after
  Boris changes it. Why: on BUG-129 the context said `done` (MarkView matched unrelated PRs), I noted the mismatch, Boris reset it to `backlog`, and I worked through
  a merged PR with the bug still in the backlog until he asked. [A: BUG-129, 2026-11-25]
- 2026-11-26: a newly filed bug can turn `done` by itself within seconds when an older PR's branch reuses its number (BUG-130 from PR #436,
  `fix/bug-130-workflow-default-process`, merged a week before the report existed). Read `markview_issue_context` right after filing; an AI
  cannot reopen it (done → ready needs regression evidence), so tell Boris and name the wrong PR. [A: BUG-130, 2026-11-26]
- 2026-11-27: when a change defers work behind other work (answers saved in list order, a walk that queues nodes), every check
  that guarded the old write must still run at the moment of the write, against the state the work started from. UI Studio's
  "files changed while the assistant worked" check moved to answer time, so an answer that waited minutes behind earlier screens
  could be saved with stale sources; the review caught it and a red test now pins it. [A: PR #464, 2026-11-27]
- 2026-11-27: a test that times concurrency with sleeps (hold 150 ms, wait 20 ms twice) fails on a slow CI runner. Hold each run
  on a gate the test opens (an AsyncStream) and wait for the observable state instead. [A: PR #463, 2026-11-27]
- 2026-11-27: to learn a CLI's slash command without spending a model call, run it in a pseudo-terminal in a folder it already
  trusts (a new folder stops at a trust prompt), type the command without Enter and read its hint from the screen; the binary's
  strings and the vendor's source give limits (Codex: 4000-character goals). [A: PR #467, 2026-11-27]
- 2026-11-27: before asserting a prompt's shape (one line), read how the real path assembles it: Fix with AI appends the bug's
  lifecycle block after a blank line, so the check is "the request is inside the goal part", as the Claude case already did. And
  never use an API without checking it exists (`URL.path(relativeTo:)` does not). [A: PR #467, 2026-11-27]
- 2026-11-27: every message to Boris is in Russian, however long the session and however English the material (logs, code,
  records); only code, comments and documentation are in English. After the context was summarized I drifted into English
  status messages for a whole release and an investigation until Boris said "All explanations in russion only code, commments and
  documentation in english". Check the language of each reply before sending it. [A: session 2026-11-27]
- 2026-11-27: a check that rejects a whole AI answer over details the app could fix itself (an unknown path next to real ones, a
  wildcard, a line past the end of a file) costs a second full call each time: X-Ray's code analysis asked again in 31 of 45
  runs, 12-16k output tokens each. Fix what is mechanical before judging, ask again only for what is left, and show the fixed
  answer. And look at what a call reads before turning on subagents for it: for one model of the whole code every subagent
  re-reads the same files (1.3M input tokens instead of 110-230k). Measure on the app's path (`tools/tests/xray-code-live.sh`)
  before and after. [A: BUG-135, 2026-11-27]
- 2026-11-27: work that must happen after a Stop (saving a run, filing its bugs) must not run inside the task the Stop cancels: a
  cancellation check further down (`QABugFiler.file` refuses while `Task.isCancelled`) quietly turned "stop the checks" into "drop
  what they found", and the existing Stop test only counted the keys looked up, never the reports written. Run the finish detached
  (`await Task.detached { ... }.value`; an awaited `Task { }` is the task-ownership lint's pointless hop), decide on purpose what a
  project change files, and assert the written result. [A: BUG-133, PR #470, 2026-11-27]
- 2026-11-27: a bug I file or find in a session is part of the batch: it goes into `tasks/todo.md` the moment it is filed, and
  the report at the end of a batch lists every bug still in backlog with what happens to it. I released 7.21.2 with BUG-134 (filed
  by me that day) and BUG-131 (found by a hosted test the night before, cause already named) silently left in backlog; Boris asked
  "why did you leave 2 bugs in backlog?". Before the final report, run `markview_list_bugs status=backlog` and account for each.
  [A: session 2026-11-27]

## "Don't block on CI" is not "don't look at CI" (2026-11-27)

Boris: "A lot of CI failed" and "what happened to CI, why is it so slow?". Eight CI runs in a row failed on the same step (unused
imports in changed and recompiled sources: 35-117 files, 35-minute limit), 35-71 minutes each instead of 12-26, and I merged
PR after PR without reading why. Rule: after each merge, read the previous PR's CI result before the next push. When the same
job or step fails twice in a row, stop the batch, find the cause (`gh run view <id> --json jobs`, then `--log` of the failed
step), and tell Boris with the numbers. A step whose run time grows with the change (per-file analysis of dependants) is a
cost to report, not a flake.

## A bug I work on or file is never left in backlog (2026-11-27)

Boris: "BUG-134 is fixed, so why is its status backlog?" and "you opened 2 more bugs, why are they in backlog?". I wrote the
BUG-134 fix and test without moving the record, and filed BUG-137/138 as found-alongside bugs and left them there. Rules:
the moment I start code or a root-cause investigation for a bug, `markview_attach_issue` + ready + in-progress (backlog to
in-progress is refused; go through ready). A bug I file during a batch is taken into the batch at once: ready + in-progress
with the plan, or a question to Boris in the same message when the fix is his decision. "Fixed" in a message to Boris means
merged; before that say "the code and test are ready, the PR is not merged".


## Read the last PR's CI before the next push, every time (2026-11-27)

I pushed and merged PR #477 twelve minutes after PR #476's CI had failed (`hosted-tests (4)`), without reading it: the rule
"read the previous PR's CI result before the next push" was in my notes and I skipped it under batch pressure. Before every
`git push` of a PR branch: `gh run list --limit 6` and read the conclusion of the last PR run; a failure is diagnosed (and
named to Boris) before the next push, even when it looks unrelated. Adding a hosted test shifts how the tests are split into
parts, so two tests that share a setting can start running at the same time in a CI pair: a new failure next to a new test
is first checked for that.

## Try every flag combination a provider builds against the real CLI (2026-11-30)

BUG-140: MarkView passed `--model <id> --effort <level>` to agy, and agy refuses that pair for every id `agy models` lists (the
id carries its effort, or the model has none). BUG-136 switched the menu to those ids and was checked by listing them, not by
running one with an effort. When a provider's model list or arguments change, run the real CLI once per argument shape the
launch builds (default model, a chosen model, with and without an effort): a refusal costs no tokens, and the error names the
rule.

## A failed CI check keeps a record from done (2026-11-28)

MarkView lets an AI session move a bug or feature to done only when every linked pull request's checks passed. A CI flake on a
merged PR (the hosted-pair race of PR #468-#477) or a failing new test therefore leaves the record in-review, and Boris's "move
everything to done" was refused for five bugs. When a PR's CI fails, name it in the report at once and say it will block done;
a flake fixed later (like #478) does not clear the old PRs' failed checks.

## A hosted test that passes on one macOS may fail on the CI runner's (2026-11-28)

`testAClosedWorkspaceWindowLetsGoOfItsView` passed on macOS 27.2 and failed on the macos-26 runner three times. Check the
runner's image (`Image: macos-26-arm64` at the top of a job log) before guessing, and make a failure that cannot be reproduced
here carry its own evidence (the test runs `leaks --traceTree` on itself and logs the window's direct holders), so one CI run
answers instead of a series of guesses.

## A view's @State that holds its own window is a loop (2026-11-27)

BUG-138: `@State private var hostWindow: NSWindow?` in the window's root view kept the closed window, its whole SwiftUI view
graph and the `WorkspaceManager` the graph owns alive (window -> hosting view -> graph -> state -> window). `leaks --traceTree`
showed dozens of SwiftUI "holders" (focused values, menu items, captured views) that were all parts of that one graph, and
`leaks` reported 0 leaks because its conservative scan reaches the loop from type-metadata caches. What found it: count objects
with `heap` in the app probe, change one suspect in a scratch build, count again, and compare with a build of main. A view keeps
its window weakly (`WeakWindowRef`). In a hosted test of the real `ContentView`, close the window only after its session has
taken it (`window.delegate is WindowCloseDelegate`): closed earlier, the session's `attach` takes the closed window, brings it
to the front again and `NSApp` keeps it in its open windows.

## A probe copy never keeps the installed app's bundle id (2026-11-27)

For BUG-138 I copied a fresh Debug build as `app-now.app` and skipped the README's `PlistBuddy ... com.markview.MarkViewProbe`
step. The copy shared the installed MarkView's preferences (cfprefsd ignores the probe's empty home): it restored Boris's
`broker-fabric` window from `workspace.lastFolder`, wrote into that project's `.dde/state.db` (quick_check ok) and put the probe
folder into `workspace.recentProjects` and `workspace.lastFolder`. I told Boris, and with his approval removed the two
entries and restored `lastFolder`. `tools/tests/app-probe/run.sh` now refuses a copy with `com.markview.MarkView`. Every copy:
re-identify it first, then check `PlistBuddy -c "Print :CFBundleIdentifier"` before the first run.

## Prove an isolation mechanism before recommending it (2026-11-27)

I recommended "a home of its own per paired CI host" (`CFFIXED_USER_HOME`) to separate the hosts' preferences, and Boris chose
it. A five-minute check afterwards showed the host's `UserDefaults` still landed in the real
`~/Library/Preferences/com.markview.tests.apphost.plist`: preferences go through `cfprefsd`, which a Cocoa home does not
move (only `NSHomeDirectory()` and files under it do). The app probe had already shown it (its prefs file has to be deleted by
hand). Before offering a mechanism as the fix, run the smallest check that it does what the option says, and put that
evidence in the question.

## Finding what keeps a closed window alive in the real app (2026-11-27)

A hosted test proves one holder at a time; the real app has more. Use the app probe (`tools/tests/app-probe`, `close` and
`fds <text>` steps) and, while its app is still running, `heap <pid> | grep <Type>` to count live objects, then
`leaks --traceTree=<address> <pid>` on the window or the `WorkspaceManager` to read who holds it. Traps met on the way: two probe
runs with the same name share a home folder and end each other; the probe's app gets no events of its own, so the last event
stays `NSApp.currentEvent` and holds the window it names (the `close` step now posts an empty event); compare with a build of
main before calling a holder fixed. SwiftUI's own structures (focused values, menu items, a captured view) can keep a closed
window alive too.

## A conversation with the assistant is one turn, not the pipeline behind a button (2026-12-02)

Boris: in the bug discussion "it re-processes the existing bug instead of answering my questions and asking the right ones"
(BUG-141). Each message ran the validity check, a reply and a full rewrite of the report, because the discussion had been wired
into the same gate as Investigate. Three calls, 2.5 minutes, and replies that repeated the verification. When a person talks
to the assistant, the turn answers what they said, records what is agreed and asks the next question, in one call. Heavy steps
(checks against main, rewrites) stay behind their own buttons. Before wiring a chat into an existing pipeline, read
`ai-calls.jsonl` for a real conversation and count the calls per message.

## Profile the whole run before optimizing a slow analysis (2026-12-10)

The Code Organism analysis of a 1500-file repository took 171 s. I first rewrote the part I suspected (regular expressions
rescanned per channel) and the time did not move. A 3-second `sample` taken over the whole run showed the cost elsewhere:
`String.contains` on Swift strings, called for a few hundred needles per file in five scans (code hints, outside peers,
security, protocol signals, messaging). Byte comparison (`memmem` on the UTF-8 bytes, `OrganismTextScan`) brought it to 11.7 s.
Sample the entire run first, read which frames own the time, then change those; a substring test of ASCII needles in a hot
loop compares bytes, never `String.contains`.

## Match open files by physical path (BUG-145, 2026-12-17)

`URL.resolvingSymlinksInPath()` strips a leading `/private` ("/private/var/folders/..." becomes "/var/folders/..."), while the
kernel (`proc_pidfdinfo` with `PROC_PIDFDVNODEPATHINFO`, `lsof`) names an open file by its physical path. A prefix match of open
files against a folder resolved that way finds nothing under the temporary folder, so the test failed while the live check under
`/Users/...` passed. Resolve the folder with `realpath(3)` before comparing it with paths the kernel reports.

## A preview keeps the dimensions of the view it replaces (2026-12-17)

Boris asked to refactor the Code Organism Shell view and agreed to an HTML preview first. I drew a flat SVG of a view that is a
rotating 3D scene, and he answered "you made 2D instead of 3D". A flat mock hides what the redesign has to prove: lines that
pass behind organs, labels that follow the camera, how a ring or a legend reads at any angle. Build the preview of a 3D view
with the same vendored library the app uses (`vendor/js/three.bundle.js`, `window.MVThree`) and the same camera controls, and
check it with headless Chrome (`--enable-unsafe-swiftshader --use-angle=swiftshader`) before showing it.

## Labels are measured, and the check runs in the engine that ships (2026-12-18)

The label placer of the Code Organism Shell view guessed a label's width from its number of letters. Headless Chrome counted 0
overlaps on three projects; the hosted WebKit test of the app counted 11: WebKit draws the same labels wider, and one reached
over the legend. A second red run came from panel rectangles cached for half a second while the test had just resized the
window. Rules: place a label by the size it really has (measure once per class and text, cache it); read what can move (panels)
on every re-placement that is not the frame loop; and count overlaps in the hosted WKWebView test before believing a count made
in another browser. A check built from the DOM (`getBoundingClientRect` of labels and panels) needs no test-only API.

## A gate that asks for evidence at one exact revision is checked against the plan's own commits (2026-12-18)

Cockpit's merge and release gate counted a fix only when it was verified at exactly the delivered revision, while the same plan
bumped the version after the verification and told every agent to commit the feature's records as it went. The gate could not
open in any run with a finding, and a continued run repeated the full review, which found new problems each time (BUG-146:
568 minutes, 18 fix cycles). When a rule compares revisions, list every commit the workflow itself makes between the check and
the gate, and prove with a test that the gate opens after the normal sequence. A loop that repeats an open-ended search (a full
review) cannot converge: repeat the bounded check (the findings already found) instead.

## A new agent tool changes a pinned count: run the tool-list test before the merge (2026-12-18)

Adding `markview_cockpit_findings` broke `EditorHostTests/testProjectAgentToolsAndSockets`, which pins the number of project
tools (42 to 43) in five places. I ran every Cockpit test class but not this one, merged without waiting for CI, and the
failure appeared on `main` (PR #533, fixed by PR #534). When a change adds, removes or renames an agent tool, grep the hosted
tests for the tool names and for the count, and run `testProjectAgentToolsAndSockets` and `CockpitPolicyHostTests` locally.
Merging without waiting for CI is allowed only with the tests of every list the change touches run first.

## An app restart during a run: read the crash report before blaming the run (2026-12-18)

I reported the 11:59 restart of MarkView as "cause not investigated" and treated the interrupted Cockpit run as a planning
defect only. `~/Library/Logs/DiagnosticReports/MarkView-*.ips` held a crash at that minute (BUG-147). For any "the app
restarted" or "the run was interrupted", list the diagnostic reports for that time first; the faulting thread names the
subsystem. A descriptor watched by a dispatch source is closed in the source's cancel handler (or after it), never right
after `cancel()`. libdispatch reports that error only once per process and only with `LIBDISPATCH_LOG=stderr`, so a
reproduction that greps standard error without it proves nothing.

## "The terminal was closed" is a symptom: look at what the agent did before it (2026-12-18)

I first reported the 07:50 pause of a Cockpit run as "a tab or window was closed, no defect". The agent's own session logs
(`~/.claude/projects/<project>/*.jsonl`, `~/.codex/sessions/**`; timestamps and counts are enough, never the contents)
showed no entry at all for the 2 h 24 min before it: the step had never started, and Cockpit had no rule for that
(BUG-148). When a run record shows a long gap before a human action, read the agent's log for the gap before calling the
action the cause. A behaviour that ends an agent by itself is proven in the real app, not only by a unit test: the
cockpit-e2e harness can hold a scripted agent silent for the real threshold (S19, 23 minutes).

## A scripted agent cannot show what the real CLI does at start-up (2026-12-18)

Every Cockpit end-to-end scenario passed with the scripted `claude`, and the first run with the real one stood silent: the
CLI opened with "Trust this folder?" and the pasted assignment was lost (BUG-149). Before a Cockpit release, run one small
plan with the real agent in a new folder: swap the harness's stand-in for a wrapper that keeps planning scripted and
`exec`s the real command for a step (real `HOME`, no `DYLD_*`, no `MV_PROBE*`, no `CFFIXED_USER_HOME`). The plan needs two
steps (the last one is read-only) and the "Fix bugs" control on when a step writes a file. To see what a CLI shows first,
start it in a PTY by hand with the app's flags and read the screen; do not guess.

## Terminal output is not a sign of life (2026-12-18)

BUG-148 took "the terminal printed something" for a working agent. An idle Codex repaints its screen all the time, so the
rule never fired for it (BUG-150); I only saw it by running the real CLI and counting its output while idle. Before a rule
rests on a signal, measure the signal on every real program it will meet, idle and at work. Thresholds come from the
recorded runs (`.dde/cockpit/runs`: time from `stepStarted` to the agent's first report), not from a guess.

## The end-to-end harness keeps its copy of the app (2026-12-19)

`cockpit-e2e/e2e.py` copies the Debug app into its `--work` folder only when no copy is there. I reran a live scenario in
the same folder after a rebuild and read 25 minutes of the old build's behaviour as a failure of the new code. Give every
build a new `--work` folder, or delete `MarkViewE2E.app` in it first; when a result contradicts the source, check which
binary ran before anything else. Also: `git add -A` in a worktree where the harness ran stages its `__pycache__`.
It happened again on 2026-12-21 (an old prompt and a lost waiting item); since 7.66.0 `prepare_app` always copies the app afresh.


## Code an assistant writes is checked before it is saved, and a conversation that cannot act is a dead end (2026-12-19)

A generated feature preview was saved with a `preview.js` that did not parse, and the page opened blank; the only check was
that the link opened (BUG-151). Whatever an assistant returns as code that MarkView saves and shows (a preview, a prototype
screen) is checked by MarkView before it replaces the old one: a syntax check is exact and cheap (JavaScriptCore,
`JSCheckScriptSyntax`), gets one repair round with file, line and message, and a still-broken answer is never saved. Run any new
check over the person's real files before release (here 18 previews: two true failures, no false positive).
The same feature's discussion answered "fixed in memory, blocked by read-only, permission received" four times (BUG-153):
a surface where the person gives instructions must route them to the app's own action (record the decision, apply it,
redraw the preview) and say what was done; the assistant is told it cannot write and must never claim a write or ask for
permission. Boris: the discussion is the main way to change the preview, and the preview must reflect everything said there.
Hosted tests refuse a real assistant (`AIAssistantRunner.MissingTestRunner`); a live run sets a test runner that calls
`CLICompletion.run` with `toolOverride` (as `ManualPrototypeLiveHostTests` does), e.g. `tools/tests/discussion-live-run.sh codex`.
A new suite in `tools/tests/manifest.json` also raises its `suiteCount`, which `RepositoryHygieneTests` checks; I skipped
`swift test --package-path Packages/MarkViewCore` because no package file changed, and CI's `build` job of PR #544 failed on
it (fixed in PR #545). Run the full verification list of CLAUDE.md on every pull request, the package tests included.


## An action that can refuse in silence needs its caller to watch the effect (2026-12-21)

The Cockpit autopilot carries out the supervisor's decision by calling the same actions as the pause card. One of them,
`retryInterruptedStep`, returns without a word for a managed run (`guard run.plan.feature == nil`), so a decision on a saved
managed run would have been recorded as carried out while the run sat at its stop for good. A temporary three-second settle in a
hosted test caught it: the watch that tells the owner "its decision was carried out, but the run did not go on" fired. When
automation drives an action built for a person, watch the result (the run left the stop), not the call; and route each kind of
run to the action that serves it. Also: a step that fails with approval_required and is no prerequisite does not pause the run
(it goes on past it); only a failed prerequisite or final verification stops for the owner, so a test of the autopilot needs one
of those. A revision accepted while a step runs must be withdrawn when that step stops for the owner in both the Swift record and
the Temporal workflow (`laterRevisionAfterFailureV1`), or the two disagree about which plan runs next.


## A setting passed in the environment loses to the one the project writes down (2026-12-21)

BUG-156's first fix gave a project's server a free port in PORT and was tested with a server that reads PORT. Boris's projects
declare the port themselves (`next dev --port 3000` in vivaa, `PORT=3000 node …` in apartment-tracker's preview.json), which
overrides the environment, so on 7.66.0 nothing changed for him ("похоже ничего не сделано"). Before shipping a fix that
depends on how a project starts, read how the person's real projects do it (here one `grep '"dev"'` over his package.json
files) and put each of those shapes into the test. Change the value where the project declares it, in the command MarkView
runs, never only beside it.


## A feature's own test class does not cover the shared file the feature touched (2026-12-22)

Stage 3 of the Project Audit added one line to `WindowComposition.connect()` (`toolTabs.audit.gitHubRepo = repo`). It built the
tool tabs of every window at start, which `EditorHostTests.testRealWindowCompositionConstructsPartsOnDemand` forbids. I ran only
`AuditHostTests` before merging PR #559, and `./tools/tests/run.sh --changed` answered 3 (no suite covers the files), which I
read as "nothing more to run". The CI lane hosted-tests (4) failed after the merge and main stayed red for two pull requests.
When a change touches a file outside the feature's folders (`Workspace/`, `Shared/`, the bridge), find the hosted tests that
name that type (`grep -l WindowComposition MarkViewHostedTests`) and run them before the merge. A lazy part is wired by
passing it what it needs at construction (here a closure that reads the repository), never by reaching into it from `connect()`.
After a merge that was not waited for, read the pull request's checks before the next merge, not at the end of the day.

## A screen of measurements is not a feature (Project Audit, 2026-12-22)

Boris's verdict on the Audit tab after five stages: "a pile of numbers, unclear why; where are the criteria; I want all the
hotspots, then what; no actions, no charts; modules are folders, not my logical ones; why a 3/6/12 month period". Every stage
passed its tests and matched the approved requirements, and the result was still unusable.

Rules:
- Before building a screen, write the question it answers and the action it ends in. A table with no next step is not shipped.
- No number without its limit, a verdict in words and the reason it matters, on the same screen.
- Use the grouping the app already has for the person's project (Code Organism organs), never raw folders.
- Do not add a control (period, scope) the owner did not ask for; each one must answer a question he has.
- Show a clickable preview of the whole flow, with the first screen and the last action, before the first stage is built, and
  ask "what do you do next on this screen?" for each state.

## The page runs the bundle, not the source file (2026-12-23)

- A change to `MarkView/Resources/Editor/js/markview-*.js` does nothing in the app until `editor.bundle.js` is built again
  (`cd tools/web-vendor && node build-editor.mjs > ../../MarkView/Resources/Editor/js/editor.bundle.js`; it needs
  `node_modules`, which a fresh worktree does not have). `node --check` on the source passes and the app still shows
  the old page. Rule: after any edit of a first-party editor script, rebuild the bundle and check that the diff of the
  bundle holds only that change, before looking for the cause anywhere else.
- The same edit has a second gate that no local Swift test runs: CI's `web-bundle` job (`npm run check:editor`, then
  `./build.sh` and a diff of `Resources/Editor`). PR #563 went in with it red because five new untyped uses in
  `markview-code.js` raised the editor type ratchet; a release had to be stopped and 7.72.1 made. Rule: after an edit of
  a first-party editor script run, in `tools/web-vendor`, `npm run check:editor && ./build.sh` and commit what it
  writes; new uses are typed where they are used (`/** @type {HTMLSelectElement} */ (x)`), never added to
  `editor-type-errors.json`.
- A project under the temporary folder is not watched: `ProjectChangeMonitor` resolves the root with
  `resolvingSymlinksInPath`, which drops `/private`, and the file events name `/private/var/...` or `/private/tmp/...`.
  A test or a probe of anything that watches files uses a folder under the home folder.
- The probe app's preferences (`com.markview.MarkViewProbe`) survive a run and reopen the last project: a later run
  then acts on the old fixture. `defaults delete com.markview.MarkViewProbe` before every probe run.

## A repository-wide refactoring needs more than a green build (2026-12-23)

- Splitting files by many agents lost lines and changed behavior that compiled: compare every refactored file with the
  original in a second pass.
- Build Release before merging: the optimizer crashed on code that Debug and every test accepted.
- Changing many files breaks per-file CI analyzers (45 minutes); CI must stay within 20 minutes (owner).
- `run.sh --tier gui` runs suites in parallel on one derived-data folder ("database is locked"): run them one by one.
- A shared Xcode project file has duplicated group definitions (AI, Models, Views): the last one wins.


## One folder, and a fix as wide as the complaint (2026-12-24)

- Never make a second checkout or worktree beside `~/github.com/MarkView` (owner, 2026-12-24): branch in place and
  build in `/tmp/MarkViewDerivedData`. A leftover worktree is deleted, not kept "for later".
- "It does not work" on a detection feature means the rule is too narrow, not that one case is missing: UI Studio's
  first fix added one more place to look; the owner wanted any UI found. Widen the rule and test the negative case.
- A list screen is measured with the owner's real data before it ships: 994 plan steps and a 9.7 MB saved check were
  on disk and were never opened in a probe.
- Work done per row in a SwiftUI body (a `Set` built from the whole list) multiplies by the row count: compute once
  at the top of `body`, or keep it in the model.
- A green local build does not prove the CI build: its compiler gave up on an eight-part string concatenation
  ("unable to type-check this expression in reasonable time") that built here. Before a merge, build once with
  `OTHER_SWIFT_FLAGS='$(inherited) -Xfrontend -warn-long-expression-type-checking=500' SWIFT_TREAT_WARNINGS_AS_ERRORS=NO`
  and break up what it names; build titles from interpolation or parts, not `+` chains with ternaries.
- A test that pins a state or a message of UI Studio lives in `UIStudioSessionHostTests`; `WebPreviewHostTests` alone
  does not cover a change to `StudioSessionState`.


## Several agents in one working tree (2026-12-24)

- Three agents built three features on one branch without a second checkout: each had its own `-derivedDataPath`,
  its own files, and `/usr/bin/lockf /tmp/markview-probe.lock` around every app-probe run. Shared files (project
  file, registries, the editor bundle) were edited with small exact edits; the bundle was rebuilt once at the end.
- A first report with "unverified" lines is a work list: each feature needed a second round, and that round found
  real bugs (a crash on the first video, a selection reset on every update, a footer pushed out of the window, a
  9 MB leak per file event).
- A lifecycle rule that asks for green checks on an old merged pull request cannot be met later: a rerun repeats the
  failure of that commit. Only a flaky job is worth a rerun; the rest is the owner's rule to change.

## A page wait must ask for the state the assertions read (2026-12-24)

- `DevelopmentTabsHostTests` failed on CI only (PR #573, fixed by #574): the wait accepted "any badge", and a slow
  runner was read between two passes of opening folders, where a closed folder carries a rolled-up badge.
- Rule: the `until` condition of a page wait names the exact fact the next assertion checks, never "something is
  there". A test that passes locally in one pass can meet an intermediate render on a slower machine.
- Read the CI result of a pull request before reporting it finished, even when the merge does not wait for it.

## A question that waits stops more than one clock (2026-12-24)

- A person's answer can take hours. Every limit around the call must stand still or be long: the CLI's own limit for a tool (one to
  three minutes by default in Claude, Codex, Antigravity, Copilot), the run's time limit, a limit a feature sets around several calls
  (UI Studio), a Cockpit step's time limit and its silence watch. List the clocks before building the wait.
- Claude's `--safe-mode` refuses an MCP server given on the command line. The same isolation is written out flag by flag.
- A test that reads a file the app writes in the background waits for the content it asserts, not for the app's idle state (two
  audit tests failed only on a loaded Mac).

## Two readers of the same fact disagree (2026-12-24)

- The Audit, the X-Ray and the Code Organism each read the links between files in their own way, and each was wrong in another place.
  A fact about the code has one reader; a screen that needs it asks that reader.
- "0 violations" and "100 %" were shown for code nobody had read. A check states how much it looked at, next to its verdict.
- A better input changes every rule that reads it: once package imports were seen, `packages/auth` became "Core Foundation". Compare the
  results on real projects before and after, not only the tests.
- A new test is run before it is reported as covering anything: the Logical view test had never passed, and it held a real bug.
- Bug statuses go backlog -> ready -> in-progress. Attach and move them when the work starts, not at the release.

## A log read once per list item freezes the app at scale (2026-12-25)

- `markview_issue_context` without an issue re-read and folded `sessions.jsonl` for every issue on the main thread; a
  bulk run that attached one session to 994 features made it hang for minutes. Read a log once per operation, index
  while folding, and after a bulk write through the tools, time the reads that walk every item.
- A modal sheet must not wait for minutes of background work (the Quick Feature preview): close it when the thing the
  person asked for exists.

## Releasing from a merge commit (2026-12-26)

- After a merge, read the push CI of the merge commit while the release builds: its `in_progress` run was left unread and the
  failure (`hosted-tests (1)`) reached Boris first. A failed job is read from its log before it is called a flake: here the
  `qa-web-fault-tests` suite hit its 900 s limit with no failed test case, and re-running only that job (`gh run rerun <id>
  --failed`) went green.
- `release.sh` runs `xcodebuild -quiet`, which hides the output of a failing run-script phase ("Command PhaseScriptExecution
  failed"). Run the phase script itself with `bash -x` (here `tools/cockpit-temporal/scripts/build-runtime.sh`) to see the cause.
- `build-runtime.sh` failed with `hdiutil: attach failed - Resource busy`: an earlier, killed build had left
  `Postgres-2.9.7-16.dmg` mounted at `$TMPDIR/markview-pg.*`. `hdiutil info` names it; with nothing open on it (`lsof +D`), a plain
  `hdiutil detach` (no `-force`) clears it and `release.sh` runs again.
- The installed MarkView refuses a lifecycle step that a newer build fixes (BUG-173 and `in-progress -> done`). Retry the normal
  transition once after the release; if the running app is not to be replaced, record the reason and write the status in the
  record, leaving the Validity check section as it was.

## Running the changed GUI suites locally (2026-12-26)

- `./tools/tests/run.sh --tier gui --changed` runs up to 8 suites in parallel. All hosted suites build into the same
  `$TMPDIR/MarkViewHostedTestsDerived`, so a parallel run fails while building ("failed to deserialize Info.plist task context",
  7 of 7 suites red) and no test runs at all. Add `--jobs 1`. The same selection then ran 6 of 7 suites green.
- A suite that fails only on this Mac is run again at the base commit in the same environment before anyone says it was broken
  before the branch. A green CI run on another macOS and Xcode is not that proof. Without moving HEAD: stash your own changes,
  `git checkout <base> -- MarkView MarkViewHostedTests Packages tools MarkView.xcodeproj`, run the suite, then
  `git checkout HEAD -- <same paths>` and `git stash pop`. Leave `docs/` alone: the open MarkView would record the status files
  going back as external edits.
- A scripted gesture runs faster than a person's. `research-map-web-tests` failed on macOS 27.3 (BUG-174) because the test
  clicked a node 52 ms after a resize drag and the page drops a click within 60 ms of a drag's end: the old node stayed
  selected and the new one's handles measured 0 px. After a drag, wait past the guard and assert the selection. A measured 0 px
  means "not rendered": print `hidden`, computed `display` and the selection before suspecting the OS or WebKit.
- A docs file committed straight to main while you are on a feature branch (through a temporary index, without moving HEAD)
  stays in the working tree as an untracked copy. Git then refuses to merge main, even when the copy is identical. Compare the
  copy with `origin/main`, remove it, then merge `origin/main` into the branch.

## Releasing while another session edits the tree (2026-12-26)

- `release.sh --publish` checks for a clean tree only before it builds. During the 8.4.0 build another session started editing
  `Packages/MarkViewCore/Sources/MarkViewCore/Source*.swift` (X-Ray, BUG-175). Prove the DMG is the merge commit before reporting: compare
  the mtimes of the changed files with the module build (`build/ReleaseDerivedData/Build/Products/Release/MarkViewCore.o`), and search
  the binary for a type that exists only in the uncommitted diff (`strings -a … | grep -c SourceTableUse` = 0) next to a control type that
  does exist (`IndexedSourceFile` > 0). `git diff <merge-sha> -- MarkView MarkView.xcodeproj` must be empty.
- After the release is published MarkView writes `status: done` into the feature overviews in the working tree (uncommitted); commit
  only those files straight to `main` and leave the other session's files alone.

- 2026-12-26 (BUG-175): "common code" is never decided by how many files use something (Boris). Decide it by what the code and the
  build show: a declared library, or users that have nothing to do with each other and are not used back. Print the largest
  groups and the flagged count after each rule change: every first version of the rule looked right and glued a whole app.
- 2026-12-26 (BUG-175): a file type without a reader must not fall through to another language's scanner (SQL went through the
  brace scanner and produced "functions" named `IN` and `key`, and a module named `chat`).
- 2026-12-26 (BUG-175, shipped broken): vivaa went from 79 to 434 groups, I reported the count and released without opening one view.
  373 parts became an unreadable column in Living. A change to grouping is not done until each X-Ray view is opened on a real
  project in the app; a count of parts that jumps several times over is a stop, not a note.
- 2026-12-26 (BUG-175 part 2): "do not change the 3D view" was about its look, not its grouping. Reverting the grouping
  with it undid the requested work. When an owner protects a screen, say which half stays (drawing) and which changes
  (what is in it) before touching it.
- 2026-12-26 (BUG-175 part 2): the structure of a system comes from its declarations and cited lines; the assistant
  reports ends and the app derives the links. Compare every run with a reference read of the code, box by box.
- 2026-12-27 (BUG-175): one reading by an assistant is never complete, and what it misses moves between runs. Where the
  code itself shows that something should be there (a listener, a subject another side uses, a tool name), detect the
  line and ask about it; do not rerun and hope.
- 2026-12-27 (BUG-175): a fix to a screen is checked by looking at that screen again. The Logical layout was changed
  and released without one more screenshot.
- 2026-12-27 (BUG-175): a rule tuned on three repositories is not proven by them. The first run on a fourth one (nodna)
  showed that shared data was never drawn for a whole-database copy or a bucket path. Run an untouched repository.
- 2026-12-27 (BUG-175): a live check that forces a run proves the reading, not the feature. The application map never
  started on the owner's two large projects. Check that the app's own trigger produces the result, on those projects.
- 2026-12-27 (BUG-175): a cause read from a size is a guess. "62 MB and 19 s" was reported as the cost of sending every
  view; a sample showed one quadratic loop. Time the parts before proposing a redesign.

- A stubbed assistant answer cannot show what the model actually asks for: Ask AI for "risk" returned only long
  type names, without the word itself (8.7.0). Run a new AI step once on a real project before release, and make
  what the person typed part of the input deterministically.

- 2026-12-27 (8.7.0 -> 8.7.1): the editor type check runs only in CI (`web-bundle` job). An edit to page JavaScript
  merged with a new diagnostic (`Boolean - Boolean` in a sort) and CI on main failed. After any change under
  `Resources/Editor/js`, run `npm run check:editor` and `./build.sh` in `tools/web-vendor` and check
  `git diff --exit-code -- MarkView/Resources/Editor` before the commit, as that job does.
- 2026-12-27 (BUG-176): a question a CLI asks at its start can be reproduced without the app: run the CLI in a PTY
  from a script, strip the escape codes and look for the words. That showed in minutes that `--add-dir` asks and
  `--settings` does not, and it is the check to repeat after a Claude Code update. Submit a typed prompt with a
  separate Enter: text and `\r` in one write are taken as a paste.

- 2026-12-27 (BUG-176 follow-up, PR #618): 8.7.2 changed the arguments of the Claude Code terminal and I ran two hosted
  tests I picked by hand; a third one (`testRealAITerminalReceivesLinkedProjectFolders`) still expected `--add-dir` and
  failed on main. When a change replaces a command-line argument or any other literal, search the tests for the old text
  (`grep -rn -- "--add-dir" MarkViewHostedTests tools/tests`) and run every match. `./tools/tests/run.sh --changed` in the
  pure tier only names the gui suite that covers the files; run that suite (`qa-web-fault-tests`, about 10 minutes).
- 2026-12-27 (PR #617): I chained "print the suite result" and "merge the pull request" in one command, so the merge ran
  although the suite had failed. Read a result in one command and act on it in the next; never pipe a suite through
  `tail -2`, write the whole output to a log.
- 2026-12-27 (BUG-177, UI Studio test database): lessons from the live runs on the NoDNA copy.
  - A page nobody sees gets no `requestAnimationFrame`: anything the app does by itself in a background tab must not
    wait for a frame without a time limit (a repair request hung nine minutes with no assistant process).
  - Two pieces of work that both drive the page (the database seed and the automatic repair) must not run side by side:
    one `runWork` at a time, and the second asks whether the first is still due.
  - When the assistant writes data for an application, name the exact column the application looks up
    (`accounts.auth_user_id`, not the primary key) and check it in the database, not in the answer; and show the
    assistant the rows the migrations already made (two attempts were lost on a duplicate key).
  - A step replayed on a server-rendered page must wait for hydration: "loaded and quiet" is 0.8 s after the HTML and
    React may not listen yet; the browser then posts the form itself. Check `__reactProps$` on the element.
  - A page must not outlive its development server: the dev client reloads it when the server is back and races the
    app's own load. Load `about:blank` before stopping the server. One green run of a restart proves nothing: press
    the button five times in a row in the probe.
  - `tools/tests/app-probe`: `cmdkey 7` does not open UI Studio (use `clicklabel UI Studio (⌘7)`), the web area of a
    `snap` may be white, so take the picture with `clicklabel Camera` and read `.dde/studio/captures/*.png`; scroll the
    side panel with `scroll x y <offset>` before `clicklabel` on a button below the fold.

## X-Ray overlays (BUG-178, 2026-12-27)

  - "Does not work" about a picture is checked by looking at the picture of a real project, not by reading the data
    of the nodes: the fill of 72 of 74 boxes had changed and the map still read as one colour.
  - `CodeArchitecturePage` applies no theme. A probe that reads colours must call `window.setTheme(...)` first, or the
    palette is undefined and colour mixing throws: an artifact of the probe, not the person's bug.
  - A layout that places boxes by hand (`layeredBands`) overwrites every size a style computes. A new fact that
    changes size has to be given to that layout too.
  - A scale with fixed ends (today to four years) is one colour on a project that is worked on. Size and age have no
    threshold: compare what is on screen. A rank scale is no better (it calls 40 and 45 lines opposites): use the
    ratio between the smallest and the largest value, and narrow the scale when they are close.
  - `tools/tests/xray-projections.test.js` stubs `A`: a new function `elements.js` reads from another script needs a
    stub there.

## 2026-12-27: an optional tool that "runs in the project folder" does not work in a repository of several applications
  - BUG-179. A linter is set up where its configuration lies and a build tool where its package is: find those folders
    from the project's file list and run there. "Nothing to run on" is a state of its own, not a failure.
  - A result that is only shown in its own table is "added nowhere" for the owner: put findings into the model the rest
    of the screen is built from (`run.problems`), so counts, plans and fixes come for free.
  - Run the real tools on a clone of the reported project before calling it fixed: only that showed SwiftLint reading
    `.build` after Periphery's build (10,839 findings instead of 910) and the log line shown as the failure reason.

## 2026-12-27: a record of work that is already done is a debt, not a trace
  - UI Studio filed a feature, requirements and bug reports for every applied change (DEC-008). Boris: nothing closes
    them, and closing them by hand takes very long. A change that is made belongs in git (a commit, a pull request).
  - Before a tool writes a workflow record by itself, name who closes it and when. If nobody does, do not write it:
    offer the export as an action the person starts.

## 2026-12-27: a page scene is checked on pictures of the real page, with frames running
  - The Deployment scene passed the type check and a hosted test, and still had three defects: its names reused a class
    of the form's labels (clicks went to the wrong handler), it read a field the payload never sends (`ends`), and
    names lay over each other on a real project. The hosted stand does not run animation frames and its fixture is tiny.
  - For a new scene: take pictures of the real page (window with alpha 0, ordered front) on a fixture and on a real
    project before judging it, drive the pointer on the canvas, and call a handler directly to read an error the page
    hides behind "Script error".
  - Before reading a field of the payload in page code, find it in the Swift type that encodes the payload.
  - A new class name for a new kind of element: grep the stylesheet and the page code for the name first.

## 2026-12-27: one version bump per release, not per pull request
  - Six pull requests of one batch each bumped the version, two of them by a major step (two removed features), and the
    single release of the batch came out as 10.1.0 after 8.8.0. Boris: "Version 10? It was 8 a moment ago."
  - CLAUDE.md already says it: changes shipped together get one bump at the highest applicable level. When pull requests
    are collected for one release, merge them without a bump and bump once in the last one.
  - A major bump changes the number a person sees first. Say it before making it.

## 2026-12-28: a scene of a project is checked on a project of another kind than the one it was built on (BUG-180)
  - The Deployment scene was checked on this repository (a desktop application) and on an invented web project. On a real
    web project it put a compose file and test containers under "Runs on", missed a deploy script and drew the
    application twice. Before release, run the real path on a real project of each kind the feature claims (desktop,
    web with a cloud, services), with the real assistant, and look at the picture.
  - Two maps made by two assistant calls do not share names. Give the second call the names the first one found, and
    make the join hold without that: join on declared evidence (the file an element is drawn from), not on the name.
  - A broad class of the code map ("touches data") is not a narrower fact ("keeps files"). A new fact on the screen needs
    its own rule and its own test with a case that must not match.
  - A file is found by what it does, read the way a shell reads it: a deploy command behind a one-line shell function
    is still a deploy command.
  - Names in a 3D scene: space the things by the width of their names. A label placer cannot repair a layout that is
    too tight; it only moves the collision.


## 2026-12-28: a tool does not move the person's working tree to another branch

- Boris, on the UI Studio pull request: of "the working tree switches to the session's branch" (my proposal) and "the
  tree stays where it is and the branch is built beside it", he chose the second. The branch a person works on is
  theirs: other tools, terminals and agents look at the same tree, and a switch made by a tool changes what all of
  them see.
- A feature that needs commits on another branch builds them beside the tree (a temporary index, `commit-tree`,
  `update-ref`), never by `git switch`. Propose that way first; a switch of the tree is offered only when it is the
  point of the feature (the Git panel's own "Switch branch").
- A filter that keeps secrets out fails closed. The first version of the ignored-file check read a failed
  `git check-ignore` as "nothing is ignored" and committed the ignored file; the test with a real ignored file caught
  it. A guard that asks another program treats every answer it does not know as "stop", and its test uses a real case
  that must be refused.
- 2026-12-28: "not done" in a report is a bug that comes back. BUG-180 listed "the engine and the provider stay two
  things" as not solved; Boris asked about exactly that the same day. When a picture shows one real thing twice, the
  model lacks a relation (here: a store and the product that provides it). Add the relation, or ask him before the
  release whether the picture may go out without it.
- 2026-12-28 (BUG-181): evidence from an assistant is checked for what it proves, not for the words in it. The first
  rule kept a provider when its cited line contained the provider's name; a real run then took the provider from a
  stale comment that only mentioned the vendor. A citation rule names the kind of line that counts (here: the line
  the connection is read from or created by, never a comment), and it is tried on a real project before the release.
- 2026-12-28 (BUG-181): two maps made by two assistant calls must agree on names. The application map was made again
  and came back with other application names, so the stored Deployment view no longer found them. A reading that
  replaces an earlier one is given the earlier names and told to keep them for what is still there.
- 2026-12-28 (BUG-182): two drawings of one thing share one computation from the first day. The scene worked out
  places in its own script and the flat tab drew the stored view; they diverged in four ways within two releases.
  When a second view of the same facts is added, the model is a module of its own that both read.
- A hosted page test that fails in under a second with `InvalidTransition { phase: idle ... }` did not run its
  script at all: the script did not parse. Print `WKJavaScriptExceptionMessage` from the error's `userInfo`. A `\n`
  inside a Swift multi-line string that holds JavaScript must be written `\\n`; a script inserted by a tool loses
  one level of escaping.
- 2026-12-28 (BUG-183): whether a file is generated is a fact about the file, read from what it says and what the
  project declares, not from its name or from git ignoring it: generated files are committed too. A wording rule
  is run on the real projects before it ships. `Generated from <a document>` looked like a generator's statement
  and headed nine translation catalogues that people had edited in 45 commits; it was dropped.
- 2026-12-28 (BUG-183): a proposed rule with no case in any real project is not written. "A script of the project
  writes the file" had none in four projects; it is named in the record as not done instead.
- 2026-12-28 (BUG-184): the output of a command is read for what it says, never only searched for the one thing
  the caller hopes to find. UI Studio looked for an address and showed everything else raw; a failed start is the
  moment to read. When a text from outside decides what is run, a fixed list of what is never run stands beside
  the reading, whatever the reader answers.
- 2026-12-28 (BUG-184): a flow that takes a failure over must find every place that already reports it. The exit
  handler of the server set "failed" at once, before the start could read the output; all seven cases of the first
  test run failed on it. A test of the session's own path found it; a test of the parser alone would not have.
- A release command chained after a check (`a && b && ./release.sh`) does not run when the check itself is wrong
  (`git rev-parse --short A B` takes one revision). Read the first lines of a job that ends in a second.

## 2026-12-28: BUG-185 and BUG-186, a conclusion is read from the fact, not from text that may hold it

- **What a process prints is not what it does.** UI Studio waited for "Local: http://…" in the output; a zx script
  prints only the error stream of its child, so the line never came while the server listened. Where the system can be
  asked (the sockets a process listens on, its start arguments), ask it; printed text only helps choose.
- **A patch on a word list is the sign that the list is the defect.** `\w*(?:LLM|Llm|_llm)\w*` was added to stop
  `fillMode` and then matched `INSTALLMENT`. Do not add the next exception: replace the list by what the code does
  (the library it imports, the address it calls, the program it starts).
- **Measure what a stricter reading loses, on a project that has the thing.** The new reader was right on the reported
  project (AI 78 -> 0) and dropped MarkView's own assistants from "AI" (they are reached through the project's own
  wrapper). Run both, report both; do not keep the project's own names in a generic rule to hide the loss.
- **The reproduction needs the reporter's start, not a simpler one.** `next dev -p 8080` by hand prints the address;
  only `npm start` through the zx script hides it. Start the copy exactly as the app does (own process group, no
  terminal, `TERM=dumb`).

## 2026-12-29: BUG-187, "Completely useless Living Display"

- **A view is judged by its picture on a real project, at every level, before a release that touches it.** 8.13.0
  changed what the Living view reads and was reported with counts of classified blocks; the picture one level down in
  broker-fabric was 203 dots with names over each other, and had been for several releases. Counts say whether a
  classification is right, not whether the screen can be read.
- **A picture has a capacity; the data must be cut to it, not the camera moved back.** The form fits any number of
  bodies by stepping back. Decide how many things a level can show, and make the grouping keep to it.
- **Measure the sizes of every level of a real project when a grouping is made or changed**: the largest, how many
  are over the picture's capacity, how many things share a name. The fixtures of the tests have 2 to 5 parts.
- **To look at a WebGL view without showing it**: a hosted test with the window at alpha 0, click-through and
  `orderFrontRegardless()`; without that no frame is drawn and the canvas stays 300x150. The map of a real project
  is built from a copy of its `.dde/code-index.sqlite` (`sqlite3 ... ".backup"`), `system-map.json` and sources.
- **The page runs `js/editor.bundle.js`, not the file that was edited.** A change to `markview-*.js` reaches the app
  and the hosted tests only after `node build-editor.mjs > ../../MarkView/Resources/Editor/js/editor.bundle.js` in
  `tools/web-vendor` (CI rebuilds it and fails on a difference). An hour of BUG-187 went into a test that kept
  showing the old page. When a page test shows the behaviour from before the edit, ask first what the page loads.
- **Two functions of one name in a page script: the later one wins, and nothing says so.** A new `enter(body)` beside
  an older `enter(projectRoot)` passed `node --check` and the type check. Search the file for a name before adding it.
- **A script error inside a hosted page test arrives as `InvalidTransition { phase: idle … }`.** That text says
  nothing about the cause: catch the error in the script once and return its message.
- **A picture laid out for the whole view lies under the panels drawn over it.** The form was fitted to the full
  width because narrow pictures never reached the side panels; the first wide layout did. The room of a picture is
  what its own chrome leaves open, measured after that chrome has taken its place.
- **A leftover that the code gives no reason to divide is stated, not hidden by a rule made up for it.** After the
  division 14 pictures still hold more than 40 bodies (classes that call nothing there, and levels the calls do not
  divide). The plan promised none; the delivery says 14, with their sizes.

## 2026-12-29: BUG-188, a feature made behind the window

- **A test that asserts the flags I set proves that I set them.** `intakeFinished` set `showTOC` and the Feature tab, the hosted
  test asserted both, and the right panel stayed closed in the real app: the panel is `terminalVisible`. The run in the real
  app (`app-probe` with the real assistant) showed it in one try. For a change that is "something appears", look at the window.
- **Before reusing a "show" function, read which switch the view reads.** `showFeature` and `showFeatureContext` differ in exactly
  the one line that opens the panel.
- **Making work concurrent makes every "take a number now, write it later" a race.** The bug intake took `BUG-nnn` minutes before
  writing the report. Hold what is taken until it is on disk, in the owner of the folder, for every caller.
- **Look at a mark at its real size.** A spinner scaled to the corner of a toolbar icon was in the accessibility tree and could
  not be seen in the picture; a dot of 7 points can.
- **A failing test outside the change is settled by running `main`, not by reasoning.** `testAClosedWorkspaceWindowLetsGoOfItsView`
  failed with the change, failed without its views, and failed on an export of `main` built beside the tree (macOS 27.3).

## 2026-12-29: BUG-189, a "flaky" test that was the app's own guess

- **Read the failing run's log before calling a test unstable.** `testServerOfAnotherProject` failed once and passed on the
  rerun; the log held the server's own traceback, and it pointed at the port the app had chosen, not at the test.
- **"Nobody answers" is not "free".** Whether a port can be taken is a question for the system: bind it and let it go. A
  connection test sees listeners only; a bound socket that does not listen yet refuses the connection and holds the port.
- **Reproduce the message, then fix.** A check that holds the port the way the suspected holder would gave the CI's exact
  failure text before the change. Without it the fix would have been a guess about a log.
- **Two hosted suites started together share one build folder** and one fails in seconds with "database is locked". Run them
  one after the other, or give each its own `MARKVIEW_HOSTED_TEST_DERIVED_DATA`.

## 2026-12-29: declared contact points (8.16.0), my own lessons

- **A change that widens a classification multiplies every guess behind it.** Marking a hundred blocks as AI instead of
  seven made an old name-only table visible: each block that named `system` showed the first prompt called `system` in the
  whole project. Rule: after widening what is marked, draw a real project and read what the newly marked items show, not
  only how many there are.
- **A kept result is keyed by everything it was read from.** Entry scenarios were kept per generation of the index; the
  declarations became a second input and the key did not know it. Rule: when a computation gets a new input, find every
  place that keeps its result and add the input to the key, with a test that changes only the new input.
- **The plan's list is a proposal until measured.** The plan named three declarations for MarkView; the third turned 110
  marked blocks into 251, most of them passing a data type on. Rule: measure each entry apart before writing the file, and
  say in the review which were left out and why.
- **`cmd | tail; echo $?` reports `tail`.** The unused-import check failed and the line said "exit 0". Rule: send the
  output to a file and read the command's own exit code.

## 2026-12-29: BUG-190, notifications of a site, my own lessons

- **A claim about the platform is one probe away.** Three small `WKWebView` programs outside the app settled, before any
  design, what a page sees (`requestPermission` gives "denied" with nobody asked), what the private delegate changes (the
  permission, and still nothing is shown) and what a synchronous read costs (0.06 ms). The design had no guess left in it.
- **A fix is checked on a page somebody else wrote.** The fixture pages are mine and use the interface the way I read the
  standard. MDN's demo page, driven in a tab outside the screen, asked and notified through its own code.
- **A listener in a test hears every script of the tab.** `message` on the page caught the frame registration of the
  agent tools first, and the assertion read an empty string. A message a test waits for carries the test's own mark.
- **A changed initializer breaks callers the app build does not compile.** `BrowserPopup.init` got a parameter; the app
  built, and the hosted tests did not (`BridgeContractHostTests` makes a popup). After a signature change, build the tests.
- **A view drawn off screen needs the window's colours.** Without the palette of a window the bars came out as pale text on
  white; on a dark ground they were the bars of the app. Look at a picture only when it is drawn as the app draws it.
- **Read the merged change once more before the release, not after it.** The presentation of a page's notification with the
  app in front (a banner, and nothing kept) was one line I had copied from the notices beside it. I saw it twenty minutes
  after 8.17.0 was published, and it cost a second pull request and a second release. Rule: between the merge and
  `release.sh`, read the diff as its reviewer, asking of each copied line whether its reason holds for the new case.

## 2026-12-30: BUG-191, a remark of Boris on BUG-188 ("I do not see what is going on")

- **Moving work off the screen takes away the only sign that it is alive; the same change must give one back.** BUG-188
  closed the sheet and left a dot of 7 points and a menu line. Rule: work that goes to the background is shown in the window
  by the change that moves it: what is being made, the step, what the assistant does now, a clock that runs, the usual time,
  Stop. "The person can open a menu to see it" is not showing it.
- **The data for the progress was already in the app.** The call's live activity, its start and the log of every past call
  with its seconds were there; the first version showed none of it. Before designing a status, list what the model knows.
- **A thing I verified only with a probe was never seen as its user sees it.** The probe run of BUG-188 confirmed that the
  feature was made; it did not ask what a person sees for the minute and a half in between. A check of background work
  includes a picture taken while it runs.
- **A picture of a narrow window finds what a wide one hides.** At 820 points the first layout squeezed the title to one
  letter and cut the Stop button. Draw a new bar at three widths before calling its layout done.
- **A record field can act.** `regression_of` reopened BUG-188 at once. Read what a field of a tool does before filling it.

## 2026-12-30: the project's own audit rules, the Cockpit switches, one folder (9.0.0)

- **What a person adds to a list of built-in things lives in that list and is run by the same check.** I had built the
  project's rules as a panel under the table, with a button of its own and one "checked" flag. Boris: they look lonely, and
  "a rule that is on runs during the usual checks, like any other". Rule: a thing the person adds gets the row, the switch
  and the run of the built-in ones; a separate panel with its own button is the sign that it was bolted on.
- **A phrase that fits two parts of the app is asked about once, with what each does today.** "Change the status of a
  switch" read to me as the status of a feature; he meant the switches of a Cockpit run. The question named both readings
  and cost one answer; building my reading would have cost a release.
- **Before files move into a folder, find every command that deletes or lists that folder whole.** `.markview` moved into
  `.dde`, and "Remove MarkView data" deletes `.dde`: the move alone would have made that command delete the scenarios and
  the operations. Rule: `grep` the destination's accessor for `removeItem` and `contentsOfDirectory` before the first edit.
- **Two folders were a rule nobody had written down.** `.markview` meant "made by people, never deleted", `.dde` meant "made
  by the app". When a split like that is merged, its rule must be written as code (`isKeptProjectFile`) with a test, or it
  is lost with the folder.
- **A test that reads `git status` changes its meaning when files move into a folder that ignores itself.** The UI Studio
  check "only the scenario's file is written" passed by seeing the file in the status; in `.dde/studio` it is not listed.
  It now checks the file on disk and an empty status.
- **The unused-import check reads committed changes.** Run before the commit it says "no changed files" and exits 0. Run it
  after the commit; above 20 changed files it does not check at all and says so.



## 2026-12-30: Cockpit learns the models (9.1.0)

- **A learned default must not assume one answer per kind.** The first table gave every kind of step one agent and model.
  Boris: one model is not always right for all the coding, sometimes they are better alternated. The saved runs had
  already shown it (the steps of one plan spread over three or four pairs) and I read that only as "no rule can be made".
  Rule: when the data shows a spread, the feature offers the spread as a choice (here: several taken in turn), it does
  not only refuse to learn from it.
- **A rule a person switches off must not come back under another row.** With the general rule off, the same replacement
  was still applied by the rule for the exact proposal. Rule: test "off" by what the next plan looks like, not by the
  state of the row.
- **A row of menus does not fit a narrow panel.** Four menus on one line pushed the card out of its frame at 560 points and
  nothing failed. Rule: draw a list at its narrowest width with its longest row before calling the screen done; what
  can grow goes on a wrapping line of its own.



## 2026-12-30: Cockpit runs that cannot end (9.2.0)

- **"It did everything and said fail" had six causes, and the saved record of the run named each.** The times of the
  supervisor's decisions showed 78 minutes of rewriting one step; no reading of the code would have shown that. Rule: for a
  run that ended wrong, lay its record out on a timeline (steps, results, decisions) before opening the code.
- **A verdict over everything ever recorded cannot be passed after the plan changed.** The verifier counted the failure of
  a step the plan no longer had. Rule: a check over history says which history is in force; here, the plan in force.
- **A bound keyed by an id is reset by whatever makes a new id.** "Two decisions on a step" was counted by the step's id,
  and a rewrite of the step makes a new one. Rule: bound a loop by what it failed to achieve (no step passed since), not
  by the name of the thing it works on.
- **"Take it out and go on" has no meaning for the last element.** Parking removed a step from the remaining plan; for the
  last step nothing remained and the change was refused. Rule: for every operation on a list, ask what it does at the end
  of the list, and give the end an outcome of its own.
- **A gate's rule copied elsewhere without the gate's context blocks for ever.** "Verified at this very revision" is right
  before a merge and can never hold after it. Rule: when a predicate is reused in another place, restate the question
  that place asks.
- **The cause of a failure was read from words in four places although the step names it.** It is "no type by name or
  substring" again, for causes. Rule: where a typed field exists, the readers of words are deleted in the same change, and
  their count (0) is the acceptance.
- **Running the first fix over the saved real runs found two more causes.** Rule: after a fix of an end-of-run verdict,
  compute the verdict for every saved run and read each one that still fails.
- **A test left behind by a schema change failed CI three pull requests later.** Merging without waiting for CI is the
  rule here; reading the previous pull request's result before opening the next one is the other half of it.
- **A test class name that does not exist runs nothing and exits 0.** The file of an extension is not a class. Rule: after
  a hosted run, find the "passed" line of the new test; the exit code is not enough.


## 2026-12-30: BUG-198, a remark of Boris ("do we cut the supervisor's answer?") (9.2.1)

- **A limit named for the log was applied to what is said.** `textLimit` was documented as "what the run's log keeps", and
  `parse` applied it to the answer before the agent received it. Rule: a limit belongs at its reader. When a `clip`, a
  `prefix(n)` or a `…Limit` sits on a text that goes from one party to another, ask who reads the result; the place a text
  is parsed is never the place to protect a log.
- **A silent cut is invisible from every side.** The supervisor wrote a whole answer, the log showed an ellipsis, and only
  the agent's own remark told Boris. Rule: a text that cannot be passed whole is refused with its size and the bound, or
  ends with how many characters are missing. An ellipsis is not a message.
- **A shortened text can fail the next check by the length of its own mark.** 2,000 characters plus "…" is 2,001, one over
  the limit of the person's question card, so the question was never shown and the agent was told it had been taken back.
  Rule: after shortening to a limit, the result must pass the check of that limit; better, do not shorten, refuse.
- **The saved records answered "how often" in one query.** 36 of 421 answers ended at exactly the limit. Rule: for "do we
  do X to the data?", count X in the saved data before reading the code; a length that piles up at one value is a limit.

## 2026-12-31: the AI usage ledger, my own lessons (PRs #661 to #670)

- **My local checks ran less than CI's build job, and main went red.** `swift test` in my script compiled only what had
  changed, so the warning of a test file compiled earlier was never printed, and I ran `build-warnings.sh` on the app's
  log alone. CI builds the package from nothing and holds the warnings of its tests at zero too: PR #669 merged with a
  "capture of 'self' with non-Sendable type" warning in `UsageLedgerTests` and the build job of main failed. Rule: a local
  copy of a CI check runs the same inputs as CI: clean the package first (`swift package clean`), and give
  `build-warnings.sh` both logs (`--log app --log package`), as the workflow does.
- **Read the result of the pull request I did not wait for before starting the next one.** The rule is not to wait for CI
  before merging, and to read its result later; I read it three pull requests later, so a red main stood for an hour.
  Rule: at the start of each next pull request, read the checks of the one before (`gh pr checks <n>`), and fix a failure
  of mine in the pull request at hand.
- **A made-up run dated in the future showed a figure as missing.** In the probe a step's entry did not appear on the run
  panel; the cause was my fixture (a run read from its file ends its open attempt at the last sign of life, which was the
  attempt's own start), not the code. Rule: before reading a probe's picture as a defect, write down the window of time the
  code asks for and check the fixture's dates against it.
- **A figure added to a tile was cut by the tile.** The run panel's tiles put everything on one line with `lineLimit(1)`;
  the tokens I added came last and were the part that was cut. Rule: after adding a figure to an existing row or tile, look
  at it at the narrowest width the layout allows; the last item of a one-line text is the first to go.

- **A release at night can stop at the notary check.** `./release.sh --publish` ended at once on 2026-12-31 01:43 with
  "No Keychain password item found for profile: markview-notary" while the Mac's screen was locked; the same profile had
  notarized a release eight hours earlier and nothing had touched the keychain (the lock as the cause is my reading, not
  proven). Rule: when a batch will end in a release, run `xcrun notarytool history --keychain-profile markview-notary`
  as the first step of the release, and when it fails with the screen locked, wait for the unlock instead of looking for
  another way to the credentials.
