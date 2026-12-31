# Git & GitHub, Terminal, Cycle Time, Agent Usage

Module group documentation for four subsystems that sit next to the editor: local Git and the
opt-in GitHub integration, the embedded PTY terminal, cycle time over the workflow journal with its delivery evidence, and the
AI agent usage/quota tracker. Checked against the code at `ac3001ba` (2026-11-15): every path and symbol named below was looked up mechanically in that tree
(line citations were removed, because they drift); the narrative was re-read where this edit touched it, and the places that changed
are the polling and hand-off wiring (`PollingScheduler`, publishers instead of closures), the weak message handler, and the usage
agent type. Everything else keeps the 2.17.0 wording. Paths are relative to the repository root; `MarkView/` prefix omitted for app sources, so
`Models/Git/GitClient.swift` means `MarkView/Models/Git/GitClient.swift`.

Sibling module docs: [app-shell-and-workspace](app-shell-and-workspace.md),
[editor-and-bridge](editor-and-bridge.md),
[ai-assistants-and-dictation](ai-assistants-and-dictation.md),
[feature-workflow](feature-workflow.md), [architecture-and-xray](architecture-and-xray.md),
[semantic-index-and-insight](semantic-index-and-insight.md),
[build-release-testing](build-release-testing.md).

| Section | Main entry point | Owner object | Network | Persistence |
|---|---|---|---|---|
| A. Git & GitHub | `FeatureFlowCoordinator.setUpGitHub` (`Models/Workspace/FeatureFlowCoordinator.swift`) | `GitClient`, `GitHubStore` per window | `gh` CLI → GitHub (opt-in) | UserDefaults only |
| B. Terminal | `AITerminalsController.openAITerminal` (`Models/Workspace/AITerminalsController.swift`) / `WorkspaceManager.openTerminal` | `TerminalSession` per terminal | none (child processes may) | pasted images in Caches |
| C. Cycle time | `CycleTimeModel` over the workflow journal; evidence in `FeatureStore` | `LifecycleLog.shared` (app-wide) for evidence | GitHub only via the GitHub poll | `.dde/lifecycle/cycle-time.json`, `lifecycle-events.jsonl` |
| D. Agent usage | `AgentUsageBar` (`Views/AI/AgentUsageViews.swift`) | `AgentUsageTracker.shared` (app-wide) | Anthropic / ChatGPT usage endpoints | UserDefaults only |

---

## A. Git & GitHub

### A.1 Purpose & responsibilities

- **Local Git** (`GitClient`): branch, porcelain status, last 20 commits, stage/unstage/stage-all,
  commit, push, pull, per-file diff, discard, `git init` (`Models/Git/GitClient.swift`). Always
  active when a folder is open; it is not gated by the GitHub setting
  (`Models/Workspace/WorkspaceManager.swift`).
- **GitHub** (`GitHubClient` + `GitHubStore`): pull requests, issues, Actions runs/jobs/logs,
  workflow dispatch, reviews, merges, notifications, and lifecycle captures, all through the
  GitHub CLI `gh` (`Models/Git/GitHubClient.swift`). Opt-in: with
  `settings.github.enabled` off, `GitHubStore.setup` returns early and MarkView never runs `gh`
  or polls (`Models/Git/GitHubStore.swift`; `Models/Workspace/WorkspaceManager.swift`).
- **Views**: the Git side-panel tab (`Views/Git/GitView.swift`), GitHub sections, sheets, run/issue
  editor tabs, and Settings → GitHub (`Views/Git/GitHubViews.swift`).

### A.2 Files

| File | Role |
|---|---|
| `Models/Git/GitClient.swift` | `@MainActor ObservableObject` wrapping `git` via `/usr/bin/env git` |
| `Models/Git/GitHubClient.swift` | `gh` models (`GH*` Codable structs), `GitHubClient` (Sendable struct running `gh`/`git`), YAML dispatch-input reader, job-log splitter |
| `Models/Git/GitHubStore.swift` | `GitHubSettings` keys, `GitHubStore` (per-window state + polling + notifications), `GitHubRunModel`, `GitHubIssueModel` |
| `Views/Git/GitView.swift` | Git tab: branch header, changes, diff, commit bar, history; hosts GitHub sections when available |
| `Views/Git/GitHubViews.swift` | PR/Issues/Actions lists, New PR/Issue/Dispatch sheets, run and issue editor tabs, sandboxed issue HTML view, Settings section, `gh auth login` launcher |
| `Models/Workspace/DocumentState.swift` | `OpenTab.Kind.github(GitHubItem)` and `GitHubItem` (tab marker names) |
| `Models/Workspace/WorkspaceManager.swift` | Wiring, checkout, "Start with AI", "Fix with AI" |

### A.3 Key types

| Type | Isolation | Notes |
|---|---|---|
| `GitClient` | `@MainActor` class (`Models/Git/GitClient.swift`) | `run`/`runWithError` are `nonisolated` and use `Task.detached` |
| `GitHubRepo` | Sendable struct (`Models/Git/GitHubClient.swift`) | `slug` "owner/name", `remote`, `isUpstream` |
| `GitHubClient` | Sendable struct (`Models/Git/GitHubClient.swift`) | `static execute` runs `gh` or `/usr/bin/git` on GCD; instance methods add `-R owner/name` |
| `GHPullRequest`, `GHIssue`, `GHRun`, `GHJob`, `GHStep`, `GHCheck`, `GHWorkflow` | Codable, Sendable | Field lists passed to `--json` |
| `GHOutcome` | enum | success/failure/running/neutral mapping of status+conclusion |
| `GHDate` | enum, lock-guarded formatters | Zero date `0001-` = "not yet" |
| `GHWorkflowFile.dispatchInputs` | pure | Indentation-based reader of `on: workflow_dispatch: inputs:`; no YAML library |
| `GHJobLog.split` | pure | Splits a job log into steps by `##[group]Run`, `Post job cleanup.`, `Cleaning up orphan processes` markers plus step start times |
| `GitHubSettings` | enum of keys (`Models/Git/GitHubStore.swift`) | see A.6 |
| `GitHubStore` | `@MainActor final class` (`Models/Git/GitHubStore.swift`) | `generation` counter drops stale async answers |
| `GitHubRunModel`, `GitHubIssueModel` | `@MainActor` | One per opened run/issue tab, cached by `"<repo>#<n>"` |

Important methods:

- `GitClient.refresh()` — `.git` detection in the folder or up to 5 parents, then
  `rev-parse --abbrev-ref HEAD`, `status --porcelain`, `log --format=%h|%s|%an|%ar -20`
  (`Models/Git/GitClient.swift`); calls `onBranch`.
- `GitHubClient.execute(_:in:git:timeout:)` — the single subprocess primitive for `gh` and
  `git` (`Models/Git/GitHubClient.swift`).
- `GitHubClient.detectRepos(root:)` — parses `git remote -v`; origin (or first slug), then
  `upstream` or GitHub's `parent` via `gh repo view --json parent`.
- `GitHubClient.account(root:)` — `gh api -i user`; reads `x-oauth-scopes` header and `login`.
- `GitHubStore.setup(root:)`, `reset()`, `refreshAll()`, `startPolling()`, `noteRuns(_:)`,
  `notifyFinished(_:)` (`Models/Git/GitHubStore.swift`).
- `GitHubRunModel.explainFailure(db:)` — streams an AI explanation of the failed logs via
  `CLICompletion.run` (`Models/Git/GitHubStore.swift`); see
  [ai-assistants-and-dictation](ai-assistants-and-dictation.md).

### A.4 Internal interfaces

- `GitClient.branchReports` (a publisher) → `GitHubStore.branchChanged`, subscribed by `FeatureFlowCoordinator` (`Models/Workspace/FeatureFlowCoordinator.swift`).
- `GitHubStore.$selectedRepo` → the PR review's `gitHubRepo` (PR X-Ray follows the selected repo), subscribed once in `WindowComposition.connect`; see [architecture-and-xray](architecture-and-xray.md).
- `GitHubStore.polls` (a publisher of the repository's client, sent on every poll) → `FeatureStore.syncLifecycle(with:)`, subscribed by `FeatureFlowCoordinator` — the only path from the
  lifecycle log to GitHub (section C).
- `features.assistant.gitHubClient` closure — the feature assistant can reach GitHub
  through the store's current client; see [feature-workflow](feature-workflow.md).
- `WorkspaceManager.openGitHubTab(_:)` creates an `OpenTab` with a placeholder URL
  `.markview-github-<owner-name>-run-<id>` / `-issue-<n>` that is never read or written
  (`Models/Workspace/WorkspaceManager.swift`; `Models/Workspace/DocumentState.swift`).
  `ContentView` draws `GitHubTabView` over the editor (`Views/Workspace/ContentView.swift`).
- `FeatureFlowCoordinator.checkoutPullRequest`, `fixInPullRequest`, `startIssueWithAI`,
  `fixRunWithAI` hand prompts to the AI terminal via `sendToAssistant`
  (`Models/Workspace/WorkspaceManager.swift`).
- `CodeAndXRayCoordinator.reviewPullRequest(_:)` opens the PR X-Ray with source `gh:<n>` and
  `reviewWhenLoaded = GitHubSettings.autoReview`.

### A.5 Runtime flows

**Enable / setup / poll**

```mermaid
sequenceDiagram
    participant WM as WorkspaceManager
    participant UD as UserDefaults
    participant GS as GitHubStore
    participant GC as GitHubClient
    participant gh as gh CLI
    WM->>WM: initDDE → setUpGitHub(root) (WorkspaceManager.swift:529)
    WM->>UD: observe didChangeNotification (:3341)
    WM->>GS: enabled ? setup(root) : reset() (:3353-3361)
    GS->>GC: detectRepos(root) — git remote -v, gh repo view --json parent
    GC-->>GS: [GitHubRepo] (dropped if generation changed)
    GS->>GS: selectedRepo = first → clearRepoState + refreshAll (:38-44)
    GS->>gh: pr list / issue list / run list / workflow list / run list --branch
    GS->>gh: api -i user (loadAccount)
    GS->>GS: startPolling → onPoll(client) immediately (:321)
    loop every idle (300 s) or active (30 s) interval
        GS->>gh: run list (runs), run list --branch (branch CI)
        GS->>gh: run view (+jobs) for each live run model
        GS->>WM: onPoll(client) → FeatureStore.syncLifecycle
    end
```

1. Settings toggle writes `settings.github.enabled` (`Views/Git/GitHubViews.swift`).
2. Every window's `WorkspaceManager` sees `UserDefaults.didChangeNotification` and calls
   `gitHubSettingChanged` only when the value actually flipped (`Models/Workspace/WorkspaceManager.swift`).
3. `setup` resets, stores `root`, detects repos, selects the first, loads the account, starts
   polling (`Models/Git/GitHubStore.swift`).
4. Poll loop sleeps `activeInterval` when any run is active (lists or open run tabs), else
   `idleInterval`.
5. `noteRuns` remembers active run ids; when one is no longer active it calls
   `notifyFinished`, which posts a user notification (`UNUserNotificationCenter`) only if enabled, notify
   is on, and the run's branch is "mine" (current branch or head of my open PRs).

**Pull request actions** — Approve/Request changes/Comment use a text sheet then
`gh pr review --approve|--request-changes|--comment` or `gh pr comment`
(`Views/Git/GitHubViews.swift`; `Models/Git/GitHubClient.swift`). Merge (squash/merge/
rebase) and Close require a confirmation dialog (`Views/Git/GitHubViews.swift`). Checkout
refuses when tracked changes exist (`git status --porcelain --untracked-files=no`) then runs
`gh pr checkout` (`Models/Workspace/WorkspaceManager.swift`).

**New PR** — `git push -u origin HEAD` (always origin), then `gh pr create`; for an upstream
target the head becomes `<fork-owner>:<branch>`; the new URL opens in the browser
(`Views/Git/GitHubViews.swift`).

**Run tab** — `GitHubRunModel.refresh` loads `gh run view --json …` and `--json jobs` in
parallel, selects the first failed job, and loads its log once finished via
`gh api repos/<slug>/actions/jobs/<id>/logs` (180 s timeout) and splits it off-main
(`Models/Git/GitHubStore.swift`; `Models/Git/GitHubClient.swift`). Re-run/cancel go
through `store.perform`, then refresh after 2 s (`Models/Git/GitHubStore.swift`).
"Why it failed" streams an AI explanation; "Fix with AI" pastes the failure text into the AI
terminal (`Views/Git/GitHubViews.swift`; `Models/Workspace/WorkspaceManager.swift`).

**Issue tab** — `gh issue view --json …` plus rendered HTML from
`gh api repos/<slug>/issues/<n>` with `Accept: application/vnd.github.full+json` and paginated
comments (`Models/Git/GitHubClient.swift`). Rendered by `GitHubHTMLView`: JavaScript off,
non-persistent data store, base URL `https://github.com/`, clicked links go to the default
browser, other navigations cancelled (`Views/Git/GitHubViews.swift`). "Start with AI"
creates/switches to branch `issue-<n>-<slug>` and pastes the issue into the AI terminal
(`Models/Workspace/WorkspaceManager.swift`).

**Dispatch** — reads the workflow file locally, else via
`gh api repos/<slug>/contents/<path>` (raw), parses inputs, then
`gh workflow run <id> --ref <ref> -f k=v…`, refreshes runs after 3 s
(`Views/Git/GitHubViews.swift`; `Models/Git/GitHubClient.swift`).

**Sign-in** — Settings writes `~/Library/Application Support/MarkView/login-github.command`
(0755) running `gh auth login --web --git-protocol https --scopes repo,workflow,read:org` and
opens it in Terminal.app (`Views/Git/GitHubViews.swift`). Missing `repo`/`workflow`
scopes are shown with a `gh auth refresh` hint.

### A.6 Data model & persistence

MarkView stores no GitHub token; authentication is entirely `gh`'s own sign-in.

| Key / path | Type | Default | Source |
|---|---|---|---|
| `settings.github.enabled` | Bool | false | `Models/Git/GitHubStore.swift`, `Views/Git/GitHubViews.swift` |
| `settings.github.idleInterval` | Double seconds | 300 (UI: 60/300/900) | `Models/Git/GitHubStore.swift`; `Views/Git/GitHubViews.swift` |
| `settings.github.activeInterval` | Double seconds | 30 (UI: 15/30/60) | `Models/Git/GitHubStore.swift` |
| `settings.github.notifyRuns` | Bool | true | |
| `settings.github.autoReview` | Bool | true | |
| `layout.gitSection` | `GitSection` raw value | `Changes` | Per window in `Models/Workspace/PanelLayout.swift` (key seeds new windows); `Views/Git/GitView.swift`, `Views/Git/GitHubViews.swift` |
| `~/Library/Application Support/MarkView/login-github.command` | zsh script | written on "Sign In…" | `Views/Git/GitHubViews.swift` |

Subprocess environment for `gh`/`git` via `GitHubClient.execute`: `PATH` from
`CLIToolLocator.subprocessPath`, `GH_PROMPT_DISABLED=1`, `GH_NO_UPDATE_NOTIFIER=1`,
`NO_COLOR=1`, `GIT_TERMINAL_PROMPT=0`, stdin `/dev/null` (`Models/Git/GitHubClient.swift`).

`gh` endpoints used (all with `-R owner/name` or explicit `repos/<slug>` paths):
`pr list|view|checkout|review|merge|close|comment|create`, `issue list|view|comment|close|reopen|edit|create`,
`label list`, `run list|view|rerun|cancel`, `workflow list|run`, `repo view --json parent`,
`api -i user`, `api graphql` (lifecycle), `api repos/<slug>/pulls/<n>/comments` (POST line
comment), `api repos/<slug>/issues/<n>[/comments]`, `api repos/<slug>/assignees --paginate`,
`api repos/<slug>/actions/jobs/<id>/logs`, `api repos/<slug>/contents/<path>`
(`Models/Git/GitHubClient.swift`).

### A.7 Concurrency & threading

- `GitClient.run` drains stdout to EOF before `waitUntilExit`, stderr to `/dev/null`;
  `runWithError` drains stderr in a concurrent detached task (`Models/Git/GitClient.swift`).
  Both run in `Task.detached(priority: .utility)`; no timeout.
- `GitHubClient.execute` hops to `DispatchQueue.global(qos: .utility)` (not the cooperative
  pool) and uses a `DispatchGroup` to drain stderr while stdout is read; a watchdog terminates
  the process after `timeout` (default 60 s) (`Models/Git/GitHubClient.swift`).
- `GitHubStore` is `@MainActor`; its `Task {}` closures inherit the main actor, and results
  are applied only if `generation` still matches (`Models/Git/GitHubStore.swift`).
- Log splitting runs in `Task.detached` (`Models/Git/GitHubStore.swift`).
- AI streaming deltas are hopped to `@MainActor` (`Models/Git/GitHubStore.swift`).

### A.8 Error handling & edge cases

- `gh` missing → `status -1` with "Install it with `brew install gh`" (`Models/Git/GitHubClient.swift`).
- Non-zero exit → `GitHubError` with up to 400 chars of stderr; JSON decode
  failure → "Unexpected answer from gh".
- Timeout → "GitHub did not answer within N s (offline?)".
- Store errors go to `lastError` (shown by `errorBanner`) and `perform` returns them for
  modal `NSAlert`s (`Models/Git/GitHubStore.swift`; `Views/Git/GitHubViews.swift`).
- Stale answers after a repo switch or disable are dropped via `generation`
  (`Models/Git/GitHubStore.swift`).
- Browser opens are restricted to `https` (`Views/Git/GitHubViews.swift`); workflow file
  paths containing `..` are refused.

### A.9 Extension points / recipes

- **New `gh` call**: add a method on `GitHubClient` using `gh(_:)` or `decode(_:_:)` with an
  explicit `--json` field list (`Models/Git/GitHubClient.swift`); call it from the store via
  `perform` so errors surface consistently (`Models/Git/GitHubStore.swift`). Keep the
  `generation` check for anything that writes `@Published` state after an `await`.
- **New GitHub editor tab kind**: add a case to `GitHubItem` with a unique `marker`
  (`Models/Workspace/DocumentState.swift`), a model cache in `GitHubStore`, and a branch in
  `GitHubTabView` (`Views/Git/GitHubViews.swift`).
- **New setting**: add the key to `GitHubSettings` and an `@AppStorage` in
  `GitHubSettingsSection` (`Views/Git/GitHubViews.swift`). Anything that reaches the
  network must remain behind `GitHubSettings.enabled`.

### A.10 Risks, tech debt, oddities

1. **Push/pull success is decided by substring matching.** `push` fails only if stderr contains
   "rejected" or "error"; `pull` only on "error" (`Models/Git/GitClient.swift`).
   `fatal: …` (no upstream, auth failure) is reported as success. Exit status is ignored.
2. **Commit errors are silent.** `commit` returns true unless stdout contains
   "nothing to commit"; hook failures or missing identity clear the message field as if it
   worked (`Models/Git/GitClient.swift`; `Views/Git/GitView.swift`).
3. **No timeout / no prompt suppression in `GitClient`.** Unlike `GitHubClient.execute`, it sets
   neither `GIT_TERMINAL_PROMPT=0` nor a timeout (`Models/Git/GitClient.swift`); a hung
   `git push` leaves `isOperating = true`.
4. **Porcelain parsing is naive.** `line.dropFirst(3)` keeps quoted paths (`"a b.md"`) and
   rename lines (`old -> new`) as the file name (`Models/Git/GitClient.swift`); staging,
   diff and discard then target a non-existent path.
5. **Missing `--` separator.** `git add <file>`, `git reset HEAD <file>`, `git diff <file>`
   (`Models/Git/GitClient.swift`) break on names beginning with `-`;
   `discardChanges` uses `--`.
6. **Repo-root vs folder paths.** `.git` may be found up to 5 parents above the folder
   (`Models/Git/GitClient.swift`), but porcelain paths are repo-root-relative while
   `openFile` resolves them against `workingDirectory` (`Views/Git/GitView.swift`).
7. **Discard has no confirmation** (`Views/Git/GitView.swift`); it runs `git checkout -- <file>`.
8. **Two git executables.** `GitClient` uses `/usr/bin/env git` (`Models/Git/GitClient.swift`);
   `GitHubClient.execute(git: true)` uses `/usr/bin/git` (`Models/Git/GitHubClient.swift`).
9. **Run models are never evicted.** `runModels` grows per opened run and every live model is
   refreshed on each poll even after its tab closed (`Models/Git/GitHubStore.swift`);
   `isLive` is true while `run == nil`, so a run that keeps failing to load is polled forever.
10. **No rate-limit awareness.** The poll is a `PollingScheduler` job of the app scheduler, so it pauses while the app is in the
    background (`AR-19`); there is still
    no backoff on HTTP 403/429 from `gh` — errors only land in `lastError`
    (`Models/Git/GitHubStore.swift`). Per active interval: 2 `run list` calls + 2 calls per
    live run tab, plus the lifecycle GraphQL query (section C).
11. **Opt-in bypass in the terminal's PR picker (2.17.0 audit).** The picker called `ArchitectureStore.openPullRequests`
    (`gh pr list`) without checking `GitHubSettings.enabled`. Neither symbol exists now (`PullRequestPicker`, `openPullRequests`);
    `gh pr list` is called from `GitHubClient.pullRequests`, `ChangeSource` and `XRaySearch`, and whether each of those checks the
    setting was not re-read. Treat the finding as not re-checked.
12. `GitHubSettingsSection.checkAccount` runs `gh api -i user` in the home directory each time
    the Settings pane appears while enabled (`Views/Git/GitHubViews.swift`).
13. `GHWorkflowFile.dispatchInputs` is a hand-rolled YAML subset (comments stripped on `" #"`,
    flow lists only for `options`) (`Models/Git/GitHubClient.swift`); unusual workflow
    formatting yields wrong inputs.
14. `notifyFinished` calls `requestAuthorization` on every notification
    (`Models/Git/GitHubStore.swift`).

---

## B. Terminal

### B.1 Purpose & responsibilities

An embedded terminal: a login shell on a pseudo-terminal owned by Swift, drawn by xterm.js in a
dedicated `WKWebView` (`Models/Terminal/TerminalSession.swift`). Used in two places:

- **AI panel terminals** (right panel "Terminal" tab) running Claude Code, Codex, Cline,
  Copilot or a plain shell, with ready-made prompt buttons and dictation
  (`Views/Terminal/TerminalView.swift`; `Views/Architecture/ModuleExplorerView.swift`).
- **Folder terminal tabs** in the editor area (`Models/Workspace/WorkspaceManager.swift`;
  `Views/Terminal/TerminalView.swift`).

It also resolves and activates links (URLs, OSC 8 hyperlinks, local paths with `:line`) and
turns non-text pastes (Finder files, screenshots) into escaped paths.

Programs in the terminal open pages and files in MarkView (`Models/Terminal/TerminalBrowserBridge.swift`):
the shell gets `BROWSER=markview-browser` and an `open` wrapper first on `PATH`; both drop a request
(`<terminal id>\n<address>`) into the app process's spool folder. Web addresses go to the window's
browser tab. Files (`open notes.md`, `file://…`, absolute paths; relative paths resolved against the
shell's directory) open by `TerminalBrowserBridge.destination`: HTML in the browser tab
(`BrowserSession.load` uses `loadFileURL` with read access to its folder), documents the editor or image
viewer reads as tabs, everything else — folders, apps, PDFs, missing paths, any `open -…` with options —
in macOS as before. A Markdown file from outside an open project folder opens as a plain tab; it no longer
turns the window into a single-file workspace (`WorkspaceManager.openFile`). Off in the globe menu.

Agents also *drive* that browser tab (Task 80). Claude Code (`--mcp-config`) and Codex
(`-c mcp_servers.markview_browser…`) started in the AI panel get an MCP server: the app binary re-run as
`MarkView --mcp-browser --socket <path> --window <id>` (`Models/AgentTools/BrowserAgentTools.swift`, MCP over stdio, one
JSON message per line; its `instructions` tell the agent to use it instead of Chrome or Playwright). Each tool
call goes over a Unix socket in the user's temporary folder (`mv-browser-<pid>.sock`, mode 0600) to
`AgentToolServer`, which finds the window by `WorkspaceManager.browserControlID` and runs the tool in its
browser tab in the background (`BrowserAgentTabs`: explicit `tab`, else the active browser tab, first browser
tab, or a new background tab, without switching the user's active tab, workspace area, panel visibility, or
keyboard focus).
Tools: navigate, snapshot (text and up to 300 interactive elements tagged `data-mv-ref`), click and type (by ref,
CSS selector, or visible text / placeholder / label), press_key, evaluate (async body, JSON result), screenshot
(`takeSnapshot`, PNG when visible on screen, or actionable instructions when the tab is in the background),
console (captured from document start by `BrowserSession.consoleCaptureScript`), wait_for, back, reload. While
an agent drives a tab, `alert`/`confirm` are answered at once and logged (`agentDialogs`), automated new-tab
requests (including delayed ones, tracked by causal provenance) open in the background, and automated sign-in
popups stay hidden with `window.opener` preserved until the user invokes **Open Sign-In Window** in the
originating tab (`background-browser-automation`, `DEC-001`, `DEC-002`). Agents' own browser plugins (Codex's
chrome/browser plugins, Claude in Chrome) still exist; the server instructions steer the agent away from them.
Off together with terminal links.

Named tabs and every agent (Task 82). Each browser tab has a name for agents (`BrowserSession.agentName`: T1, T2…,
renamable from the tab's toolbar, shown in the tab bar); `browser_tabs` lists them (reporting the user's actual
active tab and any pending sign-in window), `browser_open_tab` opens a named tab in the background, and every
other tool takes `tab` (name, number, or a unique part of the title or address — `BrowserAgentTools.tabIndex`);
without it the active browser tab, first browser tab, or a new background tab. A bar on the tab shows when an
agent used it in the last two minutes, with **Stop**; a stopped tab (`agentStopped`) refuses agents until
**Allow**. In interactive background automation (`background: true`), clicks, typing, and keys run via page script
so keyboard focus never leaves Copilot or the editor; in dedicated off-screen QA windows (`QAWebWindow`,
`background: false`), clicks are native mouse events at the element's centre and typing goes through the web
view's `NSTextInputClient`, keys as native key events (all `isTrusted`), with the previous first responder
restored. Copilot gets
`--additional-mcp-config`. `--mcp-browser` without arguments finds the app by its socket name among its
ancestor processes (`BrowserAgentTools.ancestorPIDs`) and the window by the terminal's shell
(`TerminalSession.shellPID`, `browserWindowID`; `TerminalBrowserBridge.windowID(forAncestors:)`); outside
MarkView it lists no tools. Globe menu → "Connect Agents to MarkView's Browser…" (`AgentBrowserRegistration`)
registers that form once for Claude Code (`claude mcp add --scope user`), Codex (`codex mcp add`), Copilot
(`~/.copilot/mcp-config.json`) and Cline (`~/.cline/data/settings/cline_mcp_settings.json`), keeping the rest of
those files.
Globe menu → "Browser Tools for Agents" turns the server off per agent and Mac (`browser.agentTools.<tool>`). A
Cline started from the AI panel gets the entry in its settings automatically when missing
(`AgentBrowserRegistration.ensureRegistered`, BUG-026); "Connect Agents…" reports agents it cannot find; and
`MarkView --mcp-browser --diagnose` prints the parent processes, the MarkView found and the window's tabs. Sockets of
MarkView processes that are gone are removed at launch. An agent whose tools run outside the terminal (Cline's
background hub, a child of launchd) has no MarkView among its ancestors: the server then tries the running
MarkView processes' sockets. The app derives the caller’s ancestry and working folder from the authenticated socket peer and selects the deepest matching project; it does not use a folder or PID list from the request to select a window. A legacy `project_folder` may only reject a project call if it does not match the selected window. A shared daemon outside the project may therefore need the agent launched from the app or project. Filesystem alias resolution runs off the main actor and the selected window is rechecked before dispatch. Windows register when a folder opens. A
Copilot terminal printing `MCP server was blocked by policy: "markview-browser"` (an organisation that lists its
allowed MCP servers) turns it off for Copilot and offers to restart Copilot without it (BUG-025).

#### Driving the app from outside (`markview-control`)

A third MCP server, `MarkView --mcp-control` (`Models/AgentTools/ControlAgentTools.swift`, same stdio server and socket as
`--mcp-browser`), is for the agent that orchestrates MarkView rather than works in one of its windows. It is
registered by the person (`claude mcp add markview-control -- …/MarkView --mcp-control`), never by
`AgentBrowserRegistration`, and always lists its tools (`MCPProfile.alwaysListsTools`): with no MarkView running they
answer that it is not running. The app side is `Models/AgentTools/ControlToolRunner.swift` (windows, projects),
`ControlToolRunner+Agents.swift` (terminals) and `ControlToolRunner+Flow.swift` (the feature flow); the socket
server dispatches the control tools before it resolves a window.

- **Windows.** A tool names its window with `window` (an id, the project folder or its name, a part of the title);
  without it, the only window, else the one whose project holds the agent's working folder, else the call is
  ambiguous and lists the windows. `markview_windows` is answered by every running MarkView and merged
  (`BrowserAgentTools.fanOutTools`); other calls go to the first MarkView that has the window. A window registers when
  it is shown (`ContentView.updateWindowIdentity` → `WorkspaceManager.registerBrowserControl`) and is listed while its
  workspace lives (`AgentToolServer.liveWindows`). `markview_open_project` opens a folder in a window that has
  nothing open, else in a new one (`WindowSessionController.openWorkspaceWindow`: the folder becomes the new window's
  saved state, which it restores when it attaches); it never replaces a project that is open.
- **Agents.** `markview_agent_start` opens a terminal with `openAITerminal` after `showAIConsole` (the PTY starts when
  the terminal page has loaded); `markview_agent_send` uses `pasteWhenReady` (waits for the assistant's prompt), with
  `goal: true` as `/goal …` for Claude and Codex, `/autopilot …` for Copilot (`HandoffPrompt.goal`). A busy terminal is
  refused without `force`, a shell never takes text, and an agent cannot prompt its own terminal (its process
  ancestors are matched with `TerminalSession.shellPID`). The screen comes from xterm.js (`window.mvTail`,
  `TerminalSession.screenTail`); `markview_agent_wait` returns when the output has been quiet and the agent's log
  does not say it is working.
- **Flow.** The tools call what the Feature panel calls (`FeatureAssistant.newFeature`, `answerBatch`, `exploreNext`,
  `review`, `decompose`, `createIssues`, `FeatureFlowCoordinator.startImplementation`). An AI step takes minutes, so it runs as
  a `Job` that outlives the request; the request waits `wait_s` (up to 90 s, under the socket's 120 s) and
  `markview_flow_status` picks the result up. The person's decisions need `by_user: true`.

### B.2 Files

| File | Role |
|---|---|
| `Models/Terminal/TerminalSession.swift` | `TerminalProfile`, `TerminalSession` (PTY, web view, bridge, paste queue); the weak message handler is `WeakScriptMessageHandler` in `MarkViewCore` (`WebHost.swift`) |
| `Models/Terminal/TerminalLink.swift` | Pure link resolution and PTY cwd lookup (`proc_pidinfo`) |
| `Models/Terminal/TerminalBrowserBridge.swift` | `BROWSER` / `open` wrappers, spool watcher, routing of web addresses and files |
| `Models/AgentTools/BrowserAgentTools.swift`, `Models/AgentTools/AgentToolServer.swift` | MCP server for agents (`--mcp-browser`) and the app-side socket that runs the tool of the window it names (a browser tool in its tab through `Models/Browser/BrowserAgentTabs.swift`) |
| `Models/Browser/AgentBrowserRegistration.swift` | One-time registration of the MCP server in the agents' own settings |
| `Models/AgentTools/ControlAgentTools.swift`, `Models/ControlToolRunner*.swift` | The `markview-control` MCP server (`--mcp-control`) and the app-side runner for windows, agents and the feature flow |
| `Views/Terminal/TerminalView.swift` | `TerminalHostView`, dictation/restart buttons, `AITerminalPanel`, prompt bar, PR picker, `TerminalTabView` |
| `Resources/Editor/terminal.html` | xterm.js page and JS side of the bridge |
| `Resources/Editor/vendor/js/xterm.bundle.js`, `vendor/css/xterm.css` | Bundled `@xterm/xterm` 6.0.0 + fit 0.11.0 + web-links 0.12.0 (`tools/web-vendor/package.json`, `tools/web-vendor/build.sh`) |
| `Models/Workspace/WorkspaceManager.swift` | Terminal lifecycle, startup commands, titles, open-file watcher |
| `MarkViewHostedTests/TerminalLinkHostTests.swift` | App-hosted GUI test: real WKWebView + shipping bundle + live PTY cwd |

### B.3 Key types

| Type | Isolation | Notes |
|---|---|---|
| `TerminalProfile` | enum (`Models/Terminal/TerminalSession.swift`) | claude, codex, cline, copilot, shell; maps to `CLITool` |
| `TerminalSession` | `@MainActor final class`, `WKScriptMessageHandler` | Owns `webView` (lazy, lives as long as the session), `dictation: WhisperClient`, `masterFD`, `childPID`, read/exit dispatch sources |
| `TerminalLink` | enum, pure (`Models/Terminal/TerminalLink.swift`) | `.web(URL)` / `.file(URL, line:)` |
| `WeakScriptMessageHandler` | `Packages/MarkViewCore/Sources/MarkViewCore/WebHost.swift` | Breaks the `WKUserContentController` retain cycle |

Important methods: `start()`, `terminate()`, `restart(...)`, `write(_:)`, `paste(_:submit:)`,
`pasteClipboardFiles(from:)`, `pasteWhenReady(_:submit:)`,
`deliver(_:)`/`flush()`, `activateLink(_:)`,
`resolveLinks(_:request:)`.

### B.4 Internal interfaces

JS ↔ Swift bridge (message handler name `"terminal"`, documented at `Resources/Editor/terminal.html`):

| Direction | Message / function | Handler |
|---|---|---|
| JS → Swift | `{type:"ready", cols, rows}` | resize, theme, `start()` or `flush()` (`Models/Terminal/TerminalSession.swift`) |
| JS → Swift | `{type:"input", data}` | `write` |
| JS → Swift | `{type:"resize", cols, rows}` | `ioctl TIOCSWINSZ` |
| JS → Swift | `{type:"pasteFiles"}` | `pasteClipboardFiles` |
| JS → Swift | `{type:"link", url}` | `activateLink` |
| JS → Swift | `{type:"resolveLinks", request, paths}` (≤ 512 paths) | `resolveLinks` |
| Swift → JS | `mvWrite(base64)`, `mvSetTheme(dark)`, `mvFocus()`, `mvReset()`, `mvExited(code)`, `mvResolvedLinks(request, valid)` | `Resources/Editor/terminal.html` |
| Swift → JS (diagnostics/tests) | `mvMouseMode()`, `mvText()`, `mvSize()` | |

Workspace side: `session.openFile` → `WorkspaceManager.openFile(url, line:)`
(`Models/Workspace/WorkspaceManager.swift`); `openExternalURL` defaults to
`NSWorkspace.shared.open` (`Models/Terminal/TerminalSession.swift`). `sendToAssistant` (used by
sections A and prompt buttons) pastes into the AI terminal (`Views/Terminal/TerminalView.swift`).
Startup commands: `startupCommand(for:)` (`Models/Workspace/WorkspaceManager.swift`).

### B.5 Runtime flows

```mermaid
sequenceDiagram
    participant UI as TerminalHostView
    participant S as TerminalSession (@MainActor)
    participant JS as terminal.html (xterm.js)
    participant PTY as forkpty child (login shell)
    UI->>S: session.webView (lazy) → loadFileURL(terminal.html)
    JS->>S: ready {cols, rows}
    S->>PTY: forkpty → chdir, execve($SHELL -l)
    PTY-->>S: bytes (DispatchSourceRead, global queue, 64 KB reads)
    S->>S: deliver → pendingOutput, schedule flush in 16 ms
    S->>JS: mvWrite(base64 chunk)
    S->>PTY: startupCommand + "\r" 0.4 s after first output
    JS->>S: input data (keystrokes, Shift+Enter sends LF)
    S->>PTY: write(masterFD)
    PTY-->>S: exit (DispatchSourceProcess, main) → waitpid
    S->>JS: mvExited(code)
```

**Start** (`Models/Terminal/TerminalSession.swift`):
1. Shell = `$SHELL` or `/bin/zsh`, argv `[shell, "-l"]`.
2. Environment: inherited, minus `CLAUDECODE` and every `CLAUDE_CODE_*`; plus
   `CLAUDE_CODE_FORCE_SESSION_PERSISTENCE=1`, `TERM=xterm-256color`, `COLORTERM=truecolor`,
   `TERM_PROGRAM=MarkView`, `LANG=en_US.UTF-8` if unset.
3. All C strings are prepared before `forkpty`; the child only calls `chdir`, `execve`,
   `_exit(127)`.
4. Master set `O_NONBLOCK`; read source on `.global(qos: .userInitiated)`; exit source on main.

**Startup command** — AI profiles: Claude runs `'<claude>' update && '<claude>' <model args>
--dangerously-skip-permissions`; Codex/Cline/Copilot run `<tool> <model args>`; the shell has
none (`Models/Workspace/WorkspaceManager.swift`). It is typed once, 0.4 s after the first output
(`Models/Terminal/TerminalSession.swift`).

**Paste when ready** — queued pastes wait until the shell runs, the startup command was sent
> 2 s ago (or > 1 s since start without one), and output has been quiet 2 s; forced after 45 s;
multiple pastes are spaced 0.6 s; `submit` sends `\r` 0.25 s after the bracketed paste.

**Links** (`Resources/Editor/terminal.html`; `Models/Terminal/TerminalLink.swift`):
1. xterm's WebLinksAddon (URLs), OSC 8 `linkHandler` (`allowNonHttpProtocols: true`) and a
   custom provider that tokenizes the (soft-wrap-joined, ≤ 64 rows, ≤ 8192 chars) line and
   strips grep's `:matched text`.
2. The provider posts candidate paths; Swift resolves them off-main against the live cwd —
   foreground process group's cwd (`tcgetpgrp`), then the shell's, then the launch folder
   (`Models/Terminal/TerminalLink.swift`) — and returns only existing regular files
   (`Models/Terminal/TerminalSession.swift`).
3. Activation: `http(s)` with a host → browser; `file://` (localhost only, `#L<n>`), absolute,
   `~`-relative or cwd-relative paths with optional `:line[:col]` or `#L<n>` → `openFile` if
   `FileType.isOpenable`, else `NSWorkspace.open` (`Models/Terminal/TerminalLink.swift`;
   `Models/Terminal/TerminalSession.swift`). A literal file name containing a colon wins over the
   line-suffix interpretation (`Models/Terminal/TerminalLink.swift`).
4. Mouse: ⌘-click is reserved for links even when a TUI enables mouse tracking; plain click
   activates when mouse tracking is off (`Resources/Editor/terminal.html`).

**Paste of non-text** — ⌘V with no `text/plain` posts `pasteFiles`; Swift types Finder file
paths or saves an image as PNG under `~/Library/Caches/MarkView/pasted-images/image-<ms>.png`
and types its path, backslash-escaped like Terminal (`Resources/Editor/terminal.html`;
`Models/Terminal/TerminalSession.swift`).

**Restart / close** — `restartProcess` = `terminate()` + clear buffer + `mvReset()` (full xterm
reset, clears mouse/alt-screen modes) + `start()`. `terminate` sends `SIGHUP` to
the process group and the child, cancels sources, closes the master. Closing the
workspace calls `stopAllTerminals` (`Models/Workspace/WorkspaceManager.swift`).

**Open-file watcher** — the first terminal starts a 2 s main-thread timer that reloads
unmodified open tabs whose file changed on disk (e.g. edited by the AI CLI)
(`Models/Workspace/WorkspaceManager.swift`).

### B.6 Data model & persistence

| Item | Format | Source |
|---|---|---|
| `~/Library/Caches/MarkView/pasted-images/image-<epoch ms>.png` | PNG, never deleted | `Models/Terminal/TerminalSession.swift` |
| `layout.terminalPromptsExpanded` | Bool (AppStorage) | `Views/Terminal/TerminalView.swift` |
| `AIAssistantPreferences.backend(project:)`, `model(for:project:)` | read to decide whether a terminal restarts when the assistant or model changes | `Views/Terminal/TerminalView.swift` |
| Terminal tab placeholder URL `<folder>/.markview-terminal-<uuid>` | never read/written | `Models/Workspace/WorkspaceManager.swift` |

Terminal sessions are not restored across launches; scrollback is 10 000 lines in memory
(`Resources/Editor/terminal.html`).

### B.7 Concurrency & threading

- PTY reads happen on a global queue and hop to `@MainActor` with `Task { @MainActor … }`
  (`Models/Terminal/TerminalSession.swift`); output is batched per ~16 ms frame and base64-encoded
  for `evaluateJavaScript`.
- The exit handler runs on the main queue and calls `waitpid`.
- `write` runs on the main thread against a non-blocking fd.
- Link resolution (file stats, `proc_pidinfo`) runs in `Task.detached(priority: .userInitiated)`.
- `userContentController` is `nonisolated` and uses `MainActor.assumeIsolated` (WebKit calls it
  on main).

### B.8 Error handling & edge cases

- `forkpty` failure prints "Could not start a terminal: <strerror>" into the terminal.
- Exit codes: normal exit status, or `128 + signal`; the page shows
  "[process exited … — Restart to start again]" (`Resources/Editor/terminal.html`).
- Link text is rejected if empty, > 8192 bytes or contains control characters; URL schemes other
  than http/https/file with `://` are ignored (`Models/Terminal/TerminalLink.swift`).
- `resolveLinks` requires `request >= 0` and ≤ 512 paths (`Models/Terminal/TerminalSession.swift`).

### B.9 Extension points / recipes

- **New AI profile**: add a `TerminalProfile` case with `tool`, `title`, `icon`
  (`Models/Terminal/TerminalSession.swift`) and its startup command in
  `WorkspaceManager.startupCommand(for:)` (`Models/Workspace/WorkspaceManager.swift`).
- **New bridge message**: add a `case` in `userContentController` and the JS `post({type:…})`
  in `terminal.html`, and update the header comment (`Resources/Editor/terminal.html`).
  Validate payload types/limits at the Swift boundary like `resolveLinks`.
- **xterm upgrade**: change `tools/web-vendor/package.json` and rebuild with
  `tools/web-vendor/build.sh`; never load from a CDN (see
  [build-release-testing](build-release-testing.md)).

### B.10 Risks, tech debt, oddities

1. **Zombie children.** `terminate()` cancels the exit source before the child has exited, so
   `waitpid` never runs for that pid (`Models/Terminal/TerminalSession.swift`); every
   restart/close can leave a zombie until the app quits.
2. **Large writes are truncated.** On a non-blocking master, `write` stops at the first
   `EAGAIN` (`written <= 0 → break`); a long paste (e.g. a big prompt from
   `sendToAssistant`) can be cut silently.
3. **Claude always runs with `--dangerously-skip-permissions`** and self-updates first
   (`Models/Workspace/WorkspaceManager.swift`). Any prompt pasted into it (issue bodies, CI logs,
   PR text from section A) executes with no permission prompts.
4. **Link activation opens any existing file** on disk, not only workspace files; non-openable
   types go to `NSWorkspace.open` (`Models/Terminal/TerminalSession.swift`), so a click on a
   printed path/OSC 8 link to e.g. a `.command` file runs it in Terminal.app.
5. Hover hint says "⌘click to open", but a plain click activates when mouse tracking is off
   (`Resources/Editor/terminal.html`).
6. Pasted images accumulate in Caches with no cleanup (`Models/Terminal/TerminalSession.swift`).
7. The read handler ignores `count <= 0` (EOF/EIO) without cancelling
   (`Models/Terminal/TerminalSession.swift`); until the exit source fires, a level-triggered
   read source can spin. It also captures the raw `master` fd, which is closed in
   `terminate`/`processExited` while a handler may still be in flight.
8. `pendingLinks` in JS is only cleared on reply or `mvReset`; a failed Swift reply
   (JSON serialization) leaves entries behind (`Resources/Editor/terminal.html`;
   `Models/Terminal/TerminalSession.swift`).
9. The open-file watcher reads file attributes and contents on the main thread every 2 s for
   every open tab (`Models/Workspace/WorkspaceManager.swift`) — a main-thread I/O hazard with
   many or large tabs.

---

## C. Cycle time and delivery evidence

### C.1 Purpose & responsibilities

Cycle time is a **read-only projection of the workflow journal** (`.dde/lifecycle/transitions.jsonl`, written only by
`IssueTransitionService`), so there is one record of state changes and a flow change cannot create events (spec:
`docs/features/cycle-time-as-a-view-over-the-workflow/`). Three layers:

- **Status layer** (`Models/Lifecycle/CycleTime.swift`): one item's journal records become *stays* in the statuses of the project's own
  workflow, cut into *rounds* (a reopening starts a new round). The measures - waiting, cycle time, lead time, acceptance lag - read
  only the **roles** of the statuses. A `baseline` (first look) or `replacement` (the workflow lost a status and a person chose
  another) record is not an event, so such an item has no completion time from it; an `external` edit counts with a data-quality
  mark. An item counts once per measure, in its latest round that has a value, and every missing value has a reason.
- **Report** (`Models/Lifecycle/CycleTimeReport.swift`): per kind, medians and the 85th percentile, pace (green/amber/red against the
  project's own history, grey under 8 samples), a 30-day trend, a *Needs attention* list, time per status, rework, per-model
  comparison (canonical model names, minimum 5 items) and the owner's corrections (`Measure since`, exclusions) stored in
  `.dde/lifecycle/cycle-time.json`, never in the journal.
- **Delivery evidence** (`Models/Lifecycle/EvidenceTimings.swift`, `Models/Lifecycle/LifecycleCapture.swift`, `Models/Lifecycle/LifecycleLog.swift`): optional
  per-Mac lines about a feature's delivery - handed to an AI (with the model), pull request opened and approved, CI queue and run,
  merged to the default branch - stamped with GitHub's and git's own times, grouped per pull request or commit and filtered by the
  item's process (a direct-to-the-default-branch process has no review row). Nothing here is derived from a change of status.

### C.2 Files

| File | Role |
|---|---|
| `Models/Lifecycle/CycleTime.swift` | Stays, rounds, measures, missing reasons, role resolution (`CycleRoles`), quality marks, `CycleFolder.fold` (Foundation only) |
| `Models/Lifecycle/CycleTimeReport.swift` | Distribution, pace, trend, attention, settings and their file, `CycleReport.make`, model-name canonicalisation (Foundation only) |
| `Models/Lifecycle/CycleTimeModel.swift` | `CycleTimeModel` (main actor: settings, reload off the main thread), `CycleTimeBuilder` (snapshot of the stores, agent-tool text) |
| `Views/Lifecycle/CycleTimeViews.swift` | `CycleTimeSheet` (summary, measure detail, item detail), `CycleTimeLink` in the feature and bug panels |
| `Models/Lifecycle/EvidenceTimings.swift` | `EvidenceStage`, `LifecycleEvent`, per-unit timelines (Foundation only) |
| `Models/Lifecycle/LifecycleCapture.swift` | `AgentModelProbe` (CLI session logs), `LifecycleGitHub` (GraphQL query + parser), `LifecycleGit` (commit log parsing, CI) |
| `Models/Lifecycle/LifecycleLog.swift` | `LifecycleLog.shared` JSONL evidence store (`deleteProject`), `LifecycleModels` |
| `Models/Lifecycle/FeatureStore.swift` | Evidence recording (`recordImplementationStarted`), git/GitHub sync, default-branch lookup |
| `tools/tests/cycle-time-tests.sh`, `CycleTimeChecks.swift` | Standalone `swiftc` checks of all of the above except the views and the model |

### C.3 Key types

| Type | Isolation | Notes |
|---|---|---|
| `CycleStay`, `CycleRound`, `CycleItem` | value types | One item: stays (entered, left, cause, actor), rounds, marks, the refused request; `value(_:)` per measure |
| `CycleCause` | enum | `firstSight`, `transition`, `replacement`, `outsideEdit`; only the last two kinds of real moves are events |
| `CycleMetric`, `CycleMissing` | enums | waiting, cycle, lead, acceptance; why an item has no value |
| `CycleQuality` | enum | Data-quality marks; never a pace colour |
| `CycleRoles` | Sendable closures | Project workflow first, then the flows MarkView ships, then the words of the status |
| `CycleSettings`, `CycleSettingsFile` | Codable | `since`, `excluded`; a damaged file is reported and left alone |
| `CycleReport`, `CycleKindReport` | Sendable | Built off the main thread from a `CycleInput` |
| `CycleTimeModel` | `@MainActor` | Reads journal and settings in a detached task; never writes the journal |
| `EvidenceStage`, `LifecycleEvent` | Codable | Old raw values kept so older lines read; lines of the retired observer and manual marks are skipped |
| `LifecycleLog` | `@MainActor` singleton | serial `queue` for file I/O; per-project `claim`; `deleteProject` after a confirmation |

### C.4 Internal interfaces

- `CycleTimeBuilder.snapshot(of:)` copies items, workflow, journal service and this project's evidence on the main actor; the
  report is built from the copy anywhere.
- `ProjectToolRunner` `get_feature` section `lifecycle` returns `CycleItem.describe(now:)`: the item's stays, rounds, measures and
  marks from the journal.
- `LifecycleLog.claim(project, by:)` / `release` - the first live `FeatureStore` for a project path records evidence; others skip.
- `GitHubStore.polls` → `FeatureStore.syncLifecycle(with:)` (`FeatureFlowCoordinator`) - the only path from the evidence log to GitHub.
- `GitHubClient.lifecycleCaptures(numbers:)` and `ciPassed(commit:)`.
- `FeatureStore.lifecycleActor` = git `user.name`, else macOS full name/user name.

### C.5 Runtime flows

```mermaid
flowchart TD
    J[(.dde/lifecycle/transitions.jsonl)] --> F[CycleFolder.fold: stays, rounds, marks]
    W[project workflow: roles] --> F
    F --> R[CycleReport.make: measures, pace, trend, attention]
    S[(.dde/lifecycle/cycle-time.json)] --> R
    R --> V[Cycle Time window]
    subgraph FeatureStore poll every 3 s
      T[tick % 20 ≈ 60 s] --> G[syncLifecycleWithGit: git log default branch -n 200]
      G -->|message names docs/features/slug or #issue| M[merged_to_main 'commit abc1234']
    end
    subgraph GitHub poll - only when integration on
      P[onPoll] --> Sy[syncLifecycle, at most once per idle interval]
      Sy --> Q[gh api graphql: PRs that are / close the feature's issues]
      Q --> C1[pull request opened = PR createdAt]
      Q --> C2[approved = first APPROVED review]
      Q --> C3[ci_passed = rollup SUCCESS, last check time]
      Q --> C4[merged_to_main = mergedAt into default branch]
      Sy --> CI[gh run list --commit sha → ci_passed for pending commits ≤ 7 days]
    end
    I[Implement with AI click] --> IS[implementation_started at click, model from CLI session log ≤ 15 min]
    M & C1 & C2 & C3 & C4 & CI & IS --> L[(lifecycle-events.jsonl, per Mac)]
    L --> E[EvidenceTimings.timeline per feature] --> V
```

Details:

1. **No observer.** Nothing diffs statuses any more: a status change reaches the journal only through
   `IssueTransitionService` (or is found later by `reconcileLocal` as an external edit), and the window reads it from there. A flow
   change writes `replacement` records, which the projection never counts as a move.
2. **Targets**: only features with an `implementation_started` evidence line are followed for GitHub and git, from that moment on
   (no backfill); issues = feature issues + plan issues + epic, max 40.
3. **Dedup**: a capture with the same stage and note (`PR #12`, `commit abc1234`) is recorded once.
4. **GitHub query**: one GraphQL request per target with aliases `n<number>: issueOrPullRequest(number:)`,
   `closedByPullRequestsReferences(first: 20, includeClosedPrs: true)`, `reviews(states: APPROVED, first: 1)`, last commit
   `statusCheckRollup` with `contexts(first: 100)`; `owner`/`name` passed as GraphQL variables. Closed-unmerged PRs are ignored.
5. **Model probe** for "implementation started" polls every 5 s for up to 15 min (Claude: `~/.claude/projects/<cwd>/*.jsonl`, first
   assistant line since the click; Codex: `~/.codex/sessions/YYYY/MM/DD/*.jsonl` `turn_context` lines whose `cwd` matches); fallback:
   the model chosen for the tool, then its configured default, then the tool name. Model names are brought to one spelling by
   `CycleModelNames` before they are compared.
6. **Durations** are defined by roles (`CycleMetric.definition`): waiting = creation or reopening → first active status; cycle =
   first active → first completed in the same round; lead = creation → first completed; acceptance = first completed → accepting
   move. An item that existed before MarkView first saw it (`created` date earlier than the first journal record's UTC day) has no
   waiting or lead time; an item already active or completed at its first look has no cycle time. Evidence from before the item's
   own journal began (a deleted feature that left lines under the same slug) is left out.

### C.6 Data model & persistence

| Item | Format | Source |
|---|---|---|
| `.dde/lifecycle/transitions.jsonl` | The workflow journal; read only here | `Models/Lifecycle/IssueTransitionLog.swift` |
| `.dde/lifecycle/cycle-time.json` | `{ "since": ISO date?, "excluded": [{ kind, issue, reason, at }] }`, written atomically; a damaged file is reported and ignored | `Models/Lifecycle/CycleTimeReport.swift` (`CycleSettingsFile`) |
| `~/Library/Application Support/MarkView/lifecycle-events.jsonl` | One JSON object per line, `.iso8601` dates, `.sortedKeys`; keys `actor, feature, id, model?, note?, project, source, stage, timestamp` | `Models/Lifecycle/LifecycleLog.swift` |
| `lifecycle.models` | UserDefaults `[String]`, most recent first | `Models/Lifecycle/LifecycleLog.swift` (`LifecycleModels`) |

`project` is the project root's absolute standardized path. The evidence file is shared by all windows and projects on the Mac and
only grows, except for `deleteProject`, which rewrites it without one project's lines after a confirmation in the window. Lines
that do not decode, lines of stages that no longer exist (`idea_created`, `questions_resolved`, `spec_ready`, `verified`), lines
written by the retired manual marks and "implementation finished" lines written by the retired observer (note `Status …`) are
skipped on load and never read.

### C.7 Concurrency & threading

- `CycleTimeModel` is `@MainActor`; the journal, the settings file and the fold run in `Task.detached` from a `CycleSnapshot` copied
  on the main actor, and the finished report is published back. A reload that was overtaken by a newer one is dropped.
- `LifecycleLog` is `@MainActor`; the initial read and every append or rewrite run on the serial `markview.lifecycle-log` queue.
- Model probing runs in `Task.detached(priority: .utility)` and records back on `MainActor`. Git/GitHub captures run in `Task {}`;
  subprocesses go through `GitHubClient.execute` on GCD.

### C.8 Error handling & edge cases

- Write failures of the evidence log surface as `LifecycleLog.lastError`; a settings save failure is shown in the window.
- A settings file that cannot be read is shown as a notice, the statistics ignore it, and the corrections are disabled until it is
  fixed or removed, so it is never overwritten.
- Items the journal knows nothing about show "no history yet"; a project that does not record its lifecycle (a plain folder opened as
  a viewer, a new-project draft) has no cycle-time window content.
- A status the workflow does not know takes its role from the flows MarkView ships, then from its words; with none it counts as
  waiting and is marked.
- Default branch: `origin/HEAD` (local copy if present), else `main`/`master`, else no git sync.
- GitHub/CI failures are swallowed with `try?`.

### C.9 Extension points / recipes

- **New measure**: add a `CycleMetric` case, its `definition`, a branch in `CycleItem.value(_:in:)` and the check that proves it.
- **New data-quality mark**: add a `CycleQuality` case with `title` and `explanation`, set it in `CycleFolder.fold` or
  `CycleReport.make`.
- **New evidence stage**: add a case to `EvidenceStage` (keep the raw values of old lines), produce `(stage, date, note)` and call
  `recordCapture` from the claiming store so dedup and ownership apply. Anything that needs GitHub must hang off
  `syncLifecycle(with:)` so it stays behind the opt-in.
- **Tests**: extend `tools/tests/CycleTimeChecks.swift`; run `tools/tests/cycle-time-tests.sh`. The capture parsers are covered by
  the GitHub scripts (`github-command-tests.sh` and others) - see [build-release-testing](build-release-testing.md).

### C.10 Risks, tech debt, oddities

1. **No cross-process coordination.** Each MarkView process keeps its own in-memory copy and `claim` table; two running instances on
   the same folder both append and both record captures, so dedup cannot see the other's lines.
2. **Load race for dedup.** Captures checked before the initial async load finishes can be recorded again.
3. **Unbounded evidence file**, read fully into memory at launch. The journal is read whole on every report build (cached by file
   signature) and folded once per item; both are off the main thread.
4. **Model probe cost.** `AgentModelProbe.lines(of:)` reads whole session logs into memory every 5 s for up to 15 min; Claude/Codex
   logs can be very large. `LifecycleGitHub.date` allocates two `ISO8601DateFormatter`s per call.
5. **GraphQL cost.** Up to 40 aliases × 20 PRs × 100 check contexts per query, one query per target feature each idle interval; no
   handling of GraphQL rate-limit errors (`try?`).
6. **Creation time is a heuristic.** The journal starts at MarkView's first look, so waiting and lead time exist only for items
   whose `created` date is the UTC day of that look; older items are measured from their first real move.
7. **Task size is not normalised** in the per-model comparison; it is shown with that caveat and a minimum of 5 items per model.
8. **Bugs have no model.** Only features record the model of the AI that took them (the hand-off is recorded per feature).
9. **Sensitive data.** The evidence file stores absolute project paths, git user names and free-text notes in plain text.
10. Git sync runs every ~60 s regardless of the GitHub setting (local `git log -n 200` only).

---

## D. Agent usage & quota tracker

### D.1 Purpose & responsibilities

Compact per-agent chips (Claude Code, Codex) in the Terminal tab header showing quota used,
reset countdown and colour level, with a details popover and a fallback-limit form
(`Views/AI/AgentUsageViews.swift`; `Views/Architecture/ModuleExplorerView.swift`). Spec:
`docs/features/ai-agent-usage-quota-tracker-codex-claude-code/` (DEC-001…DEC-019).

- **Official path**: vendor usage endpoints called with the agents' own stored OAuth tokens
  (DEC-005, DEC-011) (`Models/AI/AgentUsageTracker.swift`).
- **Fallback path**: tokens the usage ledger holds of the agent (its sessions, read from the local CLI logs, and
  MarkView's own one-shot calls) against a user-configured limit and window, or absolute "today" usage without a
  limit; no network (DEC-007, DEC-013, DEC-014). The logs are read into the ledger by one reader for the whole app
  (`Models/AI/SessionUsageIntake.swift`, `Models/AI/SessionLogReader.swift`); the tracker only sums the ledger.
- Exactly one display state per agent in precedence order: official → user limit → no limit →
  unavailable (DEC-012) (`Models/AI/Providers/AgentUsage.swift`).
- **The AI Usage tool** (`ToolID.aiUsage`, feature `ai-usage-ledger`, REQ-007) shows the ledger itself: tokens, requests and
  assistant time of this project or of all projects over a period, against the stretch before it, broken down by type of
  work, project, task, model, assistant, operation or where the call was started from, down to the single calls. It sums the
  ledger and writes one thing into it: the task a person files a chat under (`UsageLedger.assign(assistant:session:in:to:)`).
- **Figures where the work is** (REQ-008). A feature and a bug show one line with the tokens, requests and working time of
  the calls and sessions made for them (`TaskUsageLine`); it opens the AI Usage tool at the whole of that task
  (`WindowRequests.usageTask`, `ToolTabsRouter.showUsage(of:)`). A Cockpit run made for a feature is that feature's work:
  when the run starts, `CockpitExecution` files the run under the feature (`UsageLedger.file(_:of:under:)`), so a breakdown
  by task and a filter on the feature count the run's steps and the calls made for it, while the entries keep the run they
  were filed under. The run panel adds to its totals what MarkView's own calls made for the run used
  (`CockpitRunCalls`: the supervisor's answers and decisions, and the planner's calls that made the run's plan, which the
  session files under the run when it takes the plan, `CockpitSession.filePlanning`).
- A view that shows a sum of the ledger reads it again when `UsageLedgerChanges.shared.version` rises (the ledger's
  `didChange`, at most every two seconds): the chips, the Cockpit run screen and the line on a feature or a bug.

### D.2 Files

| File | Role |
|---|---|
| `Models/AI/Providers/AgentUsage.swift` | `UsageSource`, levels, pace, `QuotaWindow`, `LimitPeriod`, `FallbackLimit`, `AgentUsageState`, `OfficialUsageParser`, `UsageFormat` (Foundation only) |
| `Models/AI/SessionLogReader.swift` | `SessionLogReader`: reads one assistant's session logs into the usage ledger, each file from where the last reading stopped |
| `Models/AI/SessionUsageIntake.swift` | `SessionUsageIntake.shared`: the one reader of the logs in the app (FSEvents, progress, pause, `readNow(since:)`) |
| `Models/Terminal/TerminalSessionUsage.swift` | `TerminalSessionUsage.shared`: tells the ledger which session the assistant of each terminal holds and what MarkView knows about it (project, tab or Cockpit step, the task handed to it) |
| `Models/AI/Providers/ClaudeUsage.swift`, `CodexUsage.swift` | each assistant's `SessionLogFormat`: what a line of its log says (`SessionLogEvent`), and which session a process holds (`session(of:in:)`) |
| `Packages/MarkViewCore/.../UsageSessionLog.swift`, `UsageLedger.swift` | `SessionLogFold` (events to ledger entries) and the ledger itself |
| `Models/AI/AgentUsageTracker.swift` | `AgentUsageSnapshot`, `AgentUsageTracker.shared` (scheduling, FSEvents, backoff), `OfficialUsageClient` (credentials + HTTP) |
| `Views/AI/AgentUsageViews.swift` | `AgentUsageBar`, chip, meter, popover, `FallbackLimitForm` |
| `Models/AI/UsageScreenQuery.swift` | `UsageQuery`: what the AI Usage screen shows (scope, period, measure, calendar step, breakdown, the rows opened, the single calls) and how a choice changes it; `UsageSpan`, the period and the stretch it is compared with |
| `Models/AI/UsageReport.swift` | `UsageReport.make`: everything the screen shows for one query, as sums of the ledger (totals, rows, coloured series, chart bars, chats with no task, single calls); blocking, called off the main thread |
| `Models/AI/UsageScreenModel.swift`, `UsageScreenNames.swift`, `UsageScreenWords.swift` | `UsageScreenModel` of a window: reads the report again when the ledger announces a write (`UsageLedger.didChange`, paced) and only while the tab is shown; `UsageTaskDirectory`, the window's knowledge of features, bugs, scenarios and Cockpit runs given by `ToolTabsRouter` as closures; the names of the rows; the sentence and the findings |
| `Views/AI/AIUsageView.swift`, `AIUsageChart.swift`, `AIUsageBreakdown.swift`, `AIUsageParts.swift` | the tab: head, reading progress (`AIUsageReadingBar`), sentence and findings, tiles, the stacked bars, the breakdown table, the single calls, the chats with no task and the sheet that assigns one |
| `Views/AI/TaskUsageLine.swift` | the line on a feature and a bug: what the ledger holds for the task, and the way to its breakdown |
| `Models/AI/AssistantUsage.swift` | `AssistantUsage.ledger`, the app's ledger; `UsageLedgerChanges`, the signal a view follows to read a sum of the ledger again |
| `Models/Cockpit/CockpitStepMeasurement.swift` | `CockpitUsage`; `CockpitRunCalls`, what MarkView's own calls made for a run used; `CockpitLedgerQuestion` and `CockpitLedgerFigures`, what a run's screen reads from the ledger |
| `Views/Workspace/DDESettingsView.swift` | Settings → DDE per-agent "Show … usage" toggles |
| `MarkViewHostedTests/AgentUsageParsingHostTests.swift`, `SessionUsageHostTests.swift`, `TerminalSessionUsageHostTests.swift`, `UsageScreenHostTests.swift`; `MarkViewCoreTests/UsageSessionLogTests.swift`, `UsageLedgerTests.swift` | The chips' states and official parsers; the log formats, the reader, the intake; the sessions of the terminals; the AI Usage screen's query, report and model over a real ledger file; the fold and the ledger |

### D.3 Key types

| Type | Isolation | Notes |
|---|---|---|
| the tracked agents | `CLITool.usageTracked` (data folder from `CLITool.dataDirectoryName`), used by `AgentUsageTracker` (`Models/AI/AgentUsageTracker.swift`) | `claude` (`~/.claude`), `codex` (`~/.codex`); the hide and limit keys are `Setting.usageHidden(_:)` and `Setting.usageLimit(_:)` (`SettingsKeys.swift`) |
| `QuotaWindow` | struct | percent, reset, duration, source, optional fallback limit/consumed/unit, `modelScope`; `headline` = highest percent, tie → later reset |
| `UsageLevel` | | warning ≥ 80 %, critical ≥ 95 % |
| `UsagePace` | | ±5 points vs. elapsed share |
| `FallbackLimit` / `LimitPeriod` | Codable | window k = [anchor + k·period, anchor + (k+1)·period), calendar-aware for days/months |
| `AgentUsageState` | | `resolve(...)` implements DEC-012 precedence |
| `OfficialUsageParser` | pure | Claude `limits[]` (session/weekly_all/weekly_scoped/other) or legacy `five_hour`/`seven_day[_opus|_sonnet]`; Codex `rate_limit.primary_window|secondary_window` |
| `SessionLogReader` | `final class @unchecked Sendable`, confined to the intake's serial queue (`Models/AI/SessionLogReader.swift`) | per-file offset and fold state kept in the ledger (`logs` table), so a restart continues where the reading stopped |
| `SessionUsageIntake` | `@MainActor` singleton (`Models/AI/SessionUsageIntake.swift`) | `version` rises when the ledger changed; `problems` by agent; `reading` progress |
| `TerminalSessionUsage` | `@MainActor` singleton (`Models/Terminal/TerminalSessionUsage.swift`) | per terminal: what MarkView said it is for, the tasks handed to it that are not written yet, and what the ledger was last told; looks every 15 s through `PollingScheduler.app`, whether or not a window is on screen |
| `AgentUsageTracker` | `@MainActor` singleton (`Models/AI/AgentUsageTracker.swift`) | constants DEC-010 |
| `UsageScreenModel` | `@MainActor`, one per window (`ToolTabsRouter.usage`) | `query` (its stored part is per window, `Setting.aiUsage*`), `report`; a reading is one detached task in the model's `TaskBag`, the next automatic one no sooner than 2 s or three times the last reading's duration |
| `OfficialUsageClient` | enum, nonisolated async | ephemeral `URLSession`, `NoRedirects` delegate |

### D.4 Internal interfaces

- `AgentUsageBar.onAppear/onDisappear` → `indicatorAppeared/Disappeared` (visibility count)
  (`Views/AI/AgentUsageViews.swift`; `Models/AI/AgentUsageTracker.swift`).
- `NSApplication.didBecomeActive/didResignActive` → `setAppActive` (`Models/AI/AgentUsageTracker.swift`).
- `CLIToolLocator.resolve` for detection and `CLIToolLocator.run("/usr/bin/security", …)` for the
  Keychain read (`Models/AI/AgentUsageTracker.swift`; `Models/AI/AIAssistants.swift`).
- `WorkspaceManager.debugLog` for status lines (`Models/AI/AgentUsageTracker.swift`).
- No other subsystem consumes the snapshots; Settings reads `isDetected` (`Views/Workspace/DDESettingsView.swift`).

### D.5 Runtime flows

```mermaid
sequenceDiagram
    participant V as AgentUsageBar
    participant T as AgentUsageTracker (@MainActor)
    participant C as OfficialUsageClient
    participant K as creds file / security CLI
    participant API as vendor endpoint
    participant Q as SessionUsageIntake (ledger)
    V->>T: indicatorAppeared (visible && app active)
    T->>T: detect(), FSEventStream on log roots, Timer 15 s, tick()
    loop tick (15 s)
        T->>C: fetchOfficial if now ≥ nextFetch && !blocked && !inFlight
        C->>K: read token (file, else Keychain via /usr/bin/security)
        C->>API: GET usage (Bearer, 20 s, no redirects)
        API-->>C: 200 / 401-403 / 429 / other
        C-->>T: success / signedOut / keychainDenied / failed(retryAfter)
        T->>Q: sum the ledger over the spans when they or the intake's version changed
        Q-->>T: figures per span (or the intake's problem)
        T->>T: rebuild snapshot → AgentUsageState.resolve
    end
    Note over Q: FSEvents on the log roots → a reading at most every 10 s → version rises
    V->>T: indicatorDisappeared or app inactive → stop timer + FSEvents
```

1. **Run gating**: runs only while at least one chip is on screen and the app is active
   (`Models/AI/AgentUsageTracker.swift`).
2. **Official schedule**: success → next in 5 min; signed out → next in 5 min with hint;
   Keychain denied → `blocked` until a manual refresh; failure → backoff 5 → 10 → 20 → 30 min cap,
   honouring `Retry-After` (seconds or HTTP date). Manual refresh has a
   60 s per-agent cooldown and clears `blocked`.
3. **Windows past their reset** are dropped from the cache; a successful value older
   than 15 min is "stale" (dimmed + clock) (`Views/AI/AgentUsageViews.swift`).
4. **Local spans** (`AgentUsageSnapshot.LocalSpans`): since local midnight, the user limit's current window, and
   each official window that counts every model; each is a sum over the ledger (`Models/AI/AgentUsageTracker.swift`),
   read again when a span moves or the intake's `version` rises.
5. **Snapshot**: state via `resolve`; local usage per unscoped official window is
   informational only (DEC-015); on first scan with no data the snapshot stays nil (spinner)
   rather than "unavailable".
6. **Fallback limit form**: a number of tokens with k/m/b suffix, anchor date (defaults to now), preset period
   5 h / 1 d / 7 d / 1 month or custom hours/days (`Views/AI/FallbackLimitForm.swift`). MarkView keeps no money figures:
   a limit an earlier version saved in USD does not decode and is no limit.

### D.6 Data model & persistence

Official endpoints and credentials (read-only, re-read on every fetch, never stored, logged or
refreshed; redirects refused — `Models/AI/AgentUsageTracker.swift`):

| Agent | Credential source | Request |
|---|---|---|
| Claude Code | `~/.claude/.credentials.json`, else Keychain generic password service `Claude Code-credentials` via `/usr/bin/security find-generic-password -s … -w` (15 s timeout; exit 44 = missing, other non-zero = denied). JSON `claudeAiOauth.accessToken`; skipped when `expiresAt` (ms) has passed; refresh token never used | `GET https://api.anthropic.com/api/oauth/usage`, headers `Authorization: Bearer`, `anthropic-beta: oauth-2025-04-20`, `Accept: application/json`, `User-Agent: MarkView` |
| Codex | `~/.codex/auth.json` → `tokens.access_token`, `tokens.account_id` | `GET https://chatgpt.com/backend-api/wham/usage`, `Authorization: Bearer`, `ChatGPT-Account-Id` |

Session: `URLSessionConfiguration.ephemeral`, no URL cache, no cookies.

Local logs (fallback, no network):

| Agent | Roots | Lines counted |
|---|---|---|
| Claude Code | `~/.claude/projects/**/*.jsonl` (`Models/AI/Providers/ClaudeUsage.swift`) | `type == "assistant"` with `message.usage`: one call per `message.id` (or `uuid`) + `requestId`, with the largest figures its lines state; input = `input_tokens + cache_creation_input_tokens + cache_read_input_tokens`; the CLI's own error messages are no calls; `user` lines begin turns |
| Codex | `~/.codex/sessions/**/*.jsonl`, `~/.codex/archived_sessions/**/*.jsonl` (`Models/AI/Providers/CodexUsage.swift`) | `token_usage_record`: one call per `response_id`; `session_meta`, `turn_context`, `task_started` and `item_completed` give the session, model, turn and what the turn did; a rollout with running totals (`token_count`) and no record is not recognised |

Every file is read from the offset the ledger holds for it, in 8 MiB parts with only complete lines taken; each part
is written to the ledger together with the place it ends at; a file shorter than its offset is read from its start
(the same call is the same entry); the offsets of files that are gone are forgotten (`Models/AI/SessionLogReader.swift`).

**Whose session it is.** A log names a session and a folder, never the tab, the Cockpit step or the issue. MarkView says
those itself (`UsageLedger.attribute`), and the ledger files the session's calls from that moment on, those already
written included; a call read later is filed the same way by the reader, which also applies what MarkView said while a
part was being written. The facts come from three places (`Models/Terminal/TerminalSessionUsage.swift`):

| Who says it | What | From when |
|---|---|---|
| `AITerminalsController.openAITerminal` | the tab's project, source "terminal" | the start of the terminal's process |
| `CockpitSession` (`onTerminalStarted`) | the run, the step and the type of work stated for the step, source "cockpit" | the start of the terminal's process |
| A hand-off (`FeatureFlowCoordinator`: Implement with AI, Fix with AI) | the feature (work: coding) or the bug (work: fixing) | the hand-off |
| `markview_attach_issue` | the feature or the bug (work: fixing) the caller attached itself to | the call |

Which session a terminal holds is read from the assistant's own store for the processes under the terminal's shell:
Claude Code writes `~/.claude/sessions/<pid>.json` (accepted only when its process is alive and began when the file says),
Codex keeps the rollout of its session open (`SessionLogFormat.session(of:in:)`). A hand-off counts for the session the
terminal holds then: a conversation started anew in the same terminal is a new chat with the tab's project and no task,
and a conversation a terminal continues after a restart keeps its task. What a terminal was opened for stands: the
agent of a Cockpit step that attaches itself to an issue stays the step's. A caller of `markview_attach_issue` that runs
in none of MarkView's terminals is identified by the nearest of its own ancestor processes that holds a session; it
stays a session started outside MarkView, now with a task. A batch of bugs handed over together names no single task.

UserDefaults:

| Key | Format | Source |
|---|---|---|
| `settings.usage.claude.hidden`, `settings.usage.codex.hidden` | Bool (default false = shown) | `Models/AI/Providers/AgentUsage.swift`; `Views/AI/AgentUsageViews.swift`; `Views/Workspace/DDESettingsView.swift` |
| `settings.usage.claude.limit`, `settings.usage.codex.limit` | `Data`: `JSONEncoder` of `FallbackLimit` (`value`, `unit` "tokens"/"usd", `anchor` with the default date strategy, synthesized Codable for the `period` enum with associated values) | `Models/AI/Providers/AgentUsage.swift`; `Models/AI/AgentUsageTracker.swift` |

Nothing else is persisted; official responses live in memory only (`Models/AI/AgentUsageTracker.swift`).

### D.7 Concurrency & threading

- Tracker state is `@MainActor`; the 15 s `Timer` and the FSEvents stream (dispatch queue = main,
  latency 5 s) hop into it (`Models/AI/AgentUsageTracker.swift`).
- Log reading happens on the serial `markview.session-usage` queue of `SessionUsageIntake`; each reader is only
  touched there; `autoreleasepool` per part bounds memory (`Models/AI/SessionLogReader.swift`). The tracker sums the
  ledger in a detached task.
- `OfficialUsageClient.fetch` is a nonisolated `async` function (off the main actor); the Keychain
  read uses `CLIToolLocator.run`, which drains both pipes on GCD and enforces the timeout
  (`Models/AI/AIAssistants.swift`).
- `inFlight` / `scanning` flags prevent overlapping fetches and scans (`Models/AI/AgentUsageTracker.swift`).

### D.8 Error handling & edge cases

- No log root → "No local logs in ~/.claude"; a file that cannot be read → "Could not read the logs in …"; lines
  that state usage but none in a shape the reader knows → "log format not recognised"
  (`SessionLogReader.problem`). Unavailable is never shown as zero (DEC-012,
  `Models/AI/Providers/AgentUsage.swift`).
- HTTP 401/403 → signed out; 429 → "rate limited" with backoff; non-200 → `HTTP <code>`;
  unrecognised body → "response not recognised" (`Models/AI/AgentUsageTracker.swift`).
- Numeric parsing rejects JSON booleans disguised as `NSNumber` (`Models/AI/Providers/AgentUsage.swift`).
- `FallbackLimit.window(containing:)` handles anchors in the future and DST/month-end without drift
  (`Models/AI/Providers/AgentUsage.swift`).
- Windows scoped to one model (e.g. "Weekly (Opus)") get no local figures (`Models/AI/Providers/AgentUsage.swift`;
  `Models/AI/AgentUsageTracker.swift`).

### D.9 Extension points / recipes

- **New agent**: add the agent to `CLITool.usageTracked` (directory name in `dataDirectoryName`; keys come from `Setting.usageHidden` / `usageLimit`), a `SessionLogFormat`
  with its roots and what its lines say (`localLogs` of its provider), a credential reader and
  request in `OfficialUsageClient` (`Models/AI/AgentUsageTracker.swift`), a response parser in
  `OfficialUsageParser`, a hide toggle binding in `AgentUsageBar` (`Views/AI/AgentUsageViews.swift`),
  and the `CLITool` mapping in `isDetected` (`Models/AI/AgentUsageTracker.swift`).
- **New official window kind**: extend `ClaudeProvider (the official Claude limit parser)` (`Models/AI/Providers/AgentUsage.swift`);
  unknown kinds already render with their `group` label.
- **Tests**: `SessionUsageHostTests` for a log format and the reader, `AgentUsageParsingHostTests` for the chips
  (the hosted XCTest lanes of CI); `swift test --package-path Packages/MarkViewCore` for the fold and the ledger.

### D.10 Risks, tech debt, oddities

1. **Default-on credential use and network egress.** Chips are shown for every detected agent
   unless hidden (`Models/AI/Providers/AgentUsage.swift`; `Models/AI/AgentUsageTracker.swift`), and the
   official path reads OAuth tokens and calls vendor endpoints without a separate opt-in — an
   accepted decision (DEC-005, DEC-012) but different from the GitHub integration's opt-in model
   (`Models/Git/GitHubStore.swift`).
2. **Undocumented endpoints** (`api.anthropic.com/api/oauth/usage` with a beta header,
   `chatgpt.com/backend-api/wham/usage`) can change or break at any time (DEC-005 consequences);
   the parsers already carry two Claude response shapes (`Models/AI/Providers/AgentUsage.swift`).
3. **Keychain secret passes through a child process's stdout** into a Swift `String`
   (`Models/AI/AgentUsageTracker.swift`); `CLIToolLocator.run` does not log it, but any future
   logging of `RunResult` would leak it. A timeout/other exit is treated as "denied" and blocks
   automatic retries for the session.
4. **Codex token expiry is not checked locally**; an expired token is sent and a 401 then shows
   the signed-out hint (`Models/AI/AgentUsageTracker.swift`).
5. **Token totals include cache reads/creation** (`UsageTokens.input`), which
   dominate Claude Code usage; a user token limit must be set with that in mind.
6. **Main-thread debug log I/O.** `WorkspaceManager.debugLog` appends synchronously to
   `~/markview_debug.log` from `@MainActor` code on every official fetch result
   (`Models/AI/AgentUsageTracker.swift`; `Models/Workspace/WorkspaceManager.swift`).
7. A change under any log root starts a reading of every agent's logs (`Models/AI/SessionUsageIntake.swift`), at
   most one every 10 s; the first reading on a Mac with months of logs takes minutes and can be stopped.
8. `FallbackLimit.anchor` uses `JSONEncoder`'s default date strategy (seconds since 2001) while
   other stores use ISO 8601 (`Models/AI/AgentUsageTracker.swift`; compare `Models/Lifecycle/LifecycleLog.swift`) —
   harmless but inconsistent if the key is ever read elsewhere.

---

## Cross-cutting notes

- **Subprocess primitives in this group**: `GitClient.run/runWithError` (no timeout),
  `GitHubClient.execute` (timeout, prompt suppression), `CLIToolLocator.run` (timeout, both pipes
  drained). All avoid `waitUntilExit` on the main thread (`Models/Git/GitClient.swift`;
  `Models/Git/GitHubClient.swift`; `Models/AI/AIAssistants.swift`).
- **Opt-in boundary**: GitHub network access is gated by `settings.github.enabled` in
  `GitHubStore.setup` and by lifecycle sync hanging off `onPoll`; the terminal PR picker is the
  exception (A.10 #11). Agent usage has only per-agent hide toggles (D.10 #1).
- **AI hand-offs**: GitHub content (issue bodies, comments, CI logs, PR text) flows into the AI
  terminal via `sendToAssistant`, where Claude runs with `--dangerously-skip-permissions`
  (`Models/Workspace/WorkspaceManager.swift`).
