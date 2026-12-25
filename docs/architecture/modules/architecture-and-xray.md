# Architecture map and X-Ray

Status (2026-11-15): every path and symbol in this doc was looked up mechanically in the code at `ac3001ba`; line citations were removed (they drift). Re-read against the code for this edit: the owners of the moved actions (`CodeAndXRayCoordinator`, `ChangeReviewStore`), the removed `IncrementalCompiler`/`DependencyGraphScheduler`, the split of the page script. The rest keeps its 2.17.0 narrative and was not re-read.

The X-Ray tab (called "Architecture" in older code and "explanations" when people mean its
details panel) draws a project as a map you can zoom into. There are seven views, including Code, Process and the PR X-Ray. Logical
shows AI-named components and subsystems. Structure (view id `modules`) shows folders, files
and their imports. Deployment is AI-mapped from build and deploy config files. Docs shows
markdown files, their sections and the links between them. The PR X-Ray shows one change
inside that structure. On top of the views sit overlays: metrics, documentation coverage,
the AI Importance rating, user AI filters, the ⚡ search and a pull-request review.

The **Code** view is a source-only architecture explorer (`CodeArchitecture.swift`). It is
selected initially when the scan finds code. Before analysis it projects the source tree
into explicitly labelled draft layers. The automatic pipeline (below) and the Code view's
**Refresh** (`refreshCode`: the pipeline forced — with the switch off, above the size cap,
inside the 15 min interval, and re-reading an unchanged model; a folder X-Ray re-runs
`analyzeCode` instead) ask the project's read-only CLI
assistant to infer a nested responsibility tree from actual source. Before the call, a worker
collects up to 90,000 characters of line-numbered implementation excerpts, balancing source
centrality with folder/language coverage and leaving complete-file inspection to the assistant.
The model records layers, exact owned paths, component citations and cited dependencies; it
uses more component levels for larger projects and distinguishes persistence from its consumers. This model is separate from
the document-oriented Logical grouping. Duplicate ids, cycles, missing paths, outside
paths/symlinks and invalid citation lines are rejected. Unassigned source files stay visible.
Layers contain components, files and available local/AI symbol outlines; source dependencies
are lifted to visible ancestors as the reader drills down.

The **Process** view maps a question into a nested control-flow graph
(`ProcessGraphStore.swift`, `ProcessGraphSource.swift`, `MarkViewCore/ProcessGraph.swift`). It uses the existing
read-only assistant boundary, checks every cited path and line range against the scanned project, rejects
invalid hierarchy and unmarked cycles, and saves up to 20 scenarios in optional snapshot and `arch_meta` fields.
Entering Process from Code or Logical carries the selected node or current level into both **Find flows**
and **Trace process**. At the root, discovery lists the main processes across the project. Inside a component,
file or symbol, it uses the owned source and checks the suggested entry citations. A discovered title opens
its trace. Within a process group, **Find flows in this group** uses the group's source evidence and keeps
a route back to the parent flow. Catalogs and traces are reused by scope, scanned source signature and
output language. The default uses English unless the scoped code predominantly uses another language.
**Translate map** creates a saved version with translated labels, conditions, explanations and citation
notes. Both versions share the same code identifiers, topology and line references.

The map interprets the source; **Process context** exposes its summary and
omitted scope. A failed or cancelled trace leaves the previous successful map available.

A single click selects a block. A double-click enters a block with children; **Open group** provides the same
action with the keyboard. Breadcrumbs return to an ancestor group and restore its selection. Each level shows
only direct children, with deeper dependencies lifted to visible groups. Connections crossing the current
scope remain in the selected block's incoming/outgoing lists. ELK routes forward edges orthogonally; explicit
returns use separate outer corridors and retain their complete conditions below the map. Neighbor-only focus
hides unrelated edges without moving blocks. The map supports left-to-right or top-to-bottom layout, pan,
pinch or Ctrl+wheel zoom, Fit, 1:1, and expansion. Scope-specific positions and zoom survive navigation.

**Hide Code + Explain** collapses the inspector and lets the map fill the available height. Restoring it
opens the selected block. Group labels show their number of internal steps and terminal blocks say **Leaf**.
Level and excerpt updates travel to the editor independently of the architecture snapshot.
The read-only **Code excerpt** and **Explain** panels appear together below the map. Excerpts are read off the
main thread from the saved node's citations, with real source line numbers, a maximum of 80 lines and 600
characters per line. Switching a citation changes both its code and its excerpt explanation. **Open full file**
uses the existing source viewer; returning to X-Ray preserves the selected group and excerpt. File hashes
mark changed excerpts, and cited-file signatures mark a saved map stale after a rescan. Unknown source paths,
escaping symlinks and missing line ranges produce an error rather than substitute code.

**Trace a scenario** takes a question and selected Code scope, follows the source with
`DiagramAI`, and renders a real Mermaid `sequenceDiagram` in the graph area. Messages must
be ordered and have valid `path:line` evidence; each evidence link opens the source line.
This is an inferred static path, not a recorded runtime execution. The code model and up to
30 manual scenarios persist in optional snapshot fields and `arch_meta` JSON values, keeping older
snapshots readable. The root source signature marks a saved architecture stale after a rescan;
a sequence records the paths its participants and messages cite (`citedPaths`) with their
file signatures and is stale only when one of those files changed or vanished (a sequence saved
without them falls back to the root signature).
The analysis answer also proposes `scenarios` (3, at most 5: title, question and a source
file or directory scope chosen from the entry points). `CodeArchitecture.withAcceptedScenarios`
drops the invalid ones (empty title or question, duplicate title, unknown or outside scope,
beyond the cap) and records each reason in the model's `scenarioNotes`, which the coverage
report repeats. The automatic pipeline traces the accepted scenarios one after another
through the same path as a manual trace and replaces only the automatic sequences
(`auto: true`); manual traces are never discarded by it (DEC-002). The model then records
the root signature it traced (`tracedSignature`) and the failures (`traceNotes`, repeated by
the coverage report), so a run whose traces all failed is not retried at every open but after
a source change or Refresh.
`ArchitectureStore.startAutomaticCodeAnalysis` (project scope only, called by
`WorkspaceManager.openFolder` for every code project) runs the pipeline in one task without
the X-Ray tab: the saved snapshot read on a read-only SQLite connection off the main actor
(`SemanticDatabase.loadArchitecture`) → local scan → size cap (DEC-003) → unchanged
root signature and traces mean done → `CLIToolLocator.probe` of the project's assistant
(absent or signed out: `automaticState = .unavailable`, DEC-004) → code analysis → automatic
traces. With `xray.autoAnalyze` off the state is `.off` and nothing runs (DEC-001); a start
while the X-Ray tab's own scan runs is taken up when that scan ends
(`AutoAnalysisScheduler.requestRun`). `automaticState` (idle, scanning, analyzing, done,
unavailable, off, tooLarge, skipped) is the published state for the Code view; a change bumps
`revision`, and the payload carries it as `automaticState {kind, step?, reason?, date?, files?}`
next to `automaticAnalysis` (false for a folder X-Ray, whose Refresh promises no automatic
scenarios) and `codeSequenceInfo` (per sequence: title, scope, `auto`, `stale` from
`CodeSequence.isStale`, createdAt). Changes reach `noteProjectChanged` from
`ProjectChangeWatcher` — an FSEvents stream on the project root (3 s latency, changes inside
`ArchitectureScanner.skippedDirectories` such as `.dde`, `.git` and build output dropped, the
callback hopping to the main actor) started with the pipeline and stopped by `reset` — and at
once from the editor's save of a file inside the project. The pure `AutoAnalysisScheduler`
(`tools/tests/auto-analysis-scheduler-tests.sh`) decides from timestamps: 60 s of quiet, one
local rescan per change inside the 15 min AI interval, the AI run once it is allowed, nothing
while a run is active or with the switch off. Every scan and analysis holds a run token;
`reset` cancels them and invalidates their cleanup and every later `automaticState` write of
the pipeline, and a cancelled run commits nothing. The size cap is repeated as a coverage
reason ("Project has N source files; automatic analysis stops at 5000, use Refresh").
The code analysis and every trace are cached like the other X-Ray answers (`.dde/cache/xray`,
keyed by the request plus the Modules signature): a re-run over unchanged source makes no CLI call.
`CodeArchitecture.coverage` (pure, run off the main thread after every scan and after a code
analysis) records per language how far the understanding went — `full` (dependency
extraction, declaration outline and model ownership), `partial` (recognized, something
missing; the most any language reaches without a model) or `notAnalyzed` (configuration
formats, bundles, oversized files, files no component owns) — with file counts per level,
the number of unassigned files and plain-text reasons; it is stored as the optional
`codeCoverage` snapshot field (`CodeCoverage`, versioned).
The Code panel of the X-Ray (overview, nothing selected) shows, in order: one status line
from `automaticState` ("Analyzing code in the background…", "Analyzed 5 minutes ago",
"Automatic analysis is off", "AI analysis unavailable: …", "Project too large for automatic
analysis (N files); use Refresh"), the scenario list (every sequence, an Automatic or Manual
badge and a `stale` badge), the manual "Trace a scenario" field, the collapsible "What was
understood" table (per language: level and file counts, the unassigned files and the
reasons; collapsed when every language is `full`) and a fact/inference/draft legend. On the
graph a dependency with a citation (the AI's inference) is drawn dashed, a scanner fact
solid, and layers without a code model dotted (REQ-004). Payloads without the new fields
still render: the status falls back to the model's date and staleness to the root signature.
A dependency citation must be owned by an endpoint or one of its child components, using the
same most-specific-path/deepest-owner rule as the diagram. A repair call receives the prior JSON
and up to 40 validation problems, preserving valid component identities. A citation may be written
as `path:line`, `path:line-end` or `path:line:column`, and each problem names its own reason — no
citation, a path outside the project, a line past the real end of the file, or a file the component
does not own — together with a usable citation from the component's own code. Since 7.21.1
(BUG-135) every answer is first fixed in the app (`CodeArchitecture.repairLocally`) and only then
judged: a path that is not an inventory file or directory is replaced by the one it means (no "./",
no trailing "/", a wildcard cut to the directory before it) or dropped, and `groundEvidence`
replaces every unusable citation with a real definition line from the code the component, or the
dependency's endpoint, owns. The assistant is asked again only for what that cannot fix (a parent
that does not exist, a cycle, a component without any real path), and the repair turn is shown the
fixed answer. Before, two analyses in three needed a second full call (12-16k output tokens again).
The prompt asks each component to own directories, listing single files only where a directory is
shared, and both the analysis and the traces run without subagents (`CLICompletion.Request.subagents`),
which re-read the same code. CRLF line numbers match the editor. Shared `CodePathTags` makes Code filtering available without a Logical pass.
The Code overview is a layered diagram: the layers of the flow are full-width bands stacked
presentation → application → domain → data, the cross-cutting ones (integration, infrastructure,
shared platform, tooling, tests) run as columns beside them, Users sit above the stack and the
external dependencies below it. Each band shows its components; a layer with more than 18 parts
stays a plain band until it is opened. Selecting a box reveals its arrows.
Tests start hidden on mixed projects and remain available through Show all. Tests-only folders
start visible, and revealing a hidden file clears the Code filter.
Analysis failure or cancellation preserves previous results. The sequence and architecture
calls use the project's assistant and X-Ray model. Tests: `XRayContentHostTests` in
`MarkViewHostedTests/CodeArchitectureHostTests.swift`; one real analysis of this repository with a real assistant:
`tools/tests/xray-code-live.sh [codex|claude] [model]` (manual, live tier).

Screenshots: `docs/images/xray-overview.png` (Logical view with the details panel),
`docs/images/xray-component.png` and `docs/images/xray-contents.png`.

Related docs: [app-shell-and-workspace](app-shell-and-workspace.md),
[editor-and-bridge](editor-and-bridge.md),
[ai-assistants-and-dictation](ai-assistants-and-dictation.md),
[feature-workflow](feature-workflow.md),
[semantic-index-and-insight](semantic-index-and-insight.md),
[git-github-terminal-lifecycle-usage](git-github-terminal-lifecycle-usage.md),
[build-release-testing](build-release-testing.md).

---

## 1. Purpose and responsibilities

The subsystem owns:

- **Scanning without AI** (`ArchitectureScanner`). It lists the project's files, resolves
  imports and type references into file-level edges, reads declared external packages from
  manifests, builds the Book view through `BookBuilder` (parts, chapters, nested sections,
  links resolved to the section), computes per-file metrics
  (LOC, McCabe complexity per function, commits and bug-fix commits from git, tests, lcov or
  Cobertura line coverage) and documentation coverage, and lists deployment config files.
  See `MarkView/Models/Architecture/ArchitectureScanner.swift`.
- **Local groundwork for the AI** (`XRayDigest`). It picks "unit" folders, collects facts
  about each (manifest, README line, declarations, file names, dependencies, language of its
  prose) and writes a project overview. See `MarkView/Models/Architecture/XRayDigest.swift`.
- **Clustering without AI** (`XRayCluster`). It runs a deterministic Louvain pass over
  imports, note links, git co-change and a weak folder-tree tie
  (`MarkView/Models/Architecture/XRayCluster.swift`).
- **AI enrichment and state** (`ArchitectureStore`, `@MainActor`). This covers naming the
  clusters and grouping them into subsystems, the Deployment view, file contents outlines,
  on-demand descriptions, importance ratings, topic filters, the ⚡ search, explanations of
  edges, the pull-request overlay (diff, AI review, architectural analysis, chat, GitHub
  actions), persistence and the JSON payload for the web view.
- **File contents** (`XRayContent`). It records what a file is made of (collections, then
  types, then items with line numbers). Every scan uses cached outlines or a fast local
  pass (code declarations, Markdown headings, HTML regions and headings). A deeper assistant outline
  is requested from a file's details panel.
- **The ⚡ search prompt and parser** (`XRaySearch`).
- **The web renderer** (`markview-architecture-*.js`). It uses Cytoscape.js and ELK, draws
  the views, expands and collapses nodes, lifts edges, colours overlays and renders the
  details panel.
- **Two smaller web viewers that share the pan/zoom scheme**. `markview-canvas.js` is a
  read-only JSON Canvas viewer. `markview-diagram-viewer.js` opens a Mermaid diagram full
  screen. Neither uses Cytoscape.
- **Legacy or peripheral pieces in the same file set**:
  - (`IncrementalCompiler` and `DependencyGraphScheduler`, which the 2.17.0 audit listed here, no longer exist; see §10.)
  - `GraphCreatorSheet`: a prompt builder for Mermaid diagrams, sent to the AI terminal.
  - `ModuleExplorerView`: now only the right panel's Terminal tab header
    (`MarkView/Views/Architecture/ModuleExplorerView.swift`).

It does **not** own:

- **Running AI CLIs.** `CLICompletion`, `AIAssistantPreferences` and `ActionOutputLanguage`
  do that; see [ai-assistants-and-dictation](ai-assistants-and-dictation.md).
- **The SQLite database and its connection.** That is `SemanticDatabase`; see
  [semantic-index-and-insight](semantic-index-and-insight.md). This module only uses its
  `arch_*` tables.
- **Filter definitions and the keyword pass.** `ImportanceRater` and `FilterSearch` own
  these, and they are shared with the code viewer's Explain notes.
- **GitHub REST and `gh` wrappers** (`GitHubClient`), the Git tab and the choice of
  `GitHubRepo`. See [git-github-terminal-lifecycle-usage](git-github-terminal-lifecycle-usage.md).
- **Tabs, the bridge transport and the file viewer that opens the targets.** These are
  `WorkspaceManager`, `WebViewBridge` and `EditorView`; see
  [app-shell-and-workspace](app-shell-and-workspace.md) and
  [editor-and-bridge](editor-and-bridge.md).
- **The code viewer's "Pull request" and "⚡" lenses.** They are rendered by `CodeExplainer`
  and the code viewer. This module only supplies `PRFileNotes` and `SearchNotes`.

---

## 2. Files

| Path | Role |
|---|---|
| `MarkView/Models/Architecture/ArchitectureModel.swift` | Codable data model: `ArchNode`, `ArchEdge`, `ArchView`, `CoverageEntry`, `FileMetrics`, `LogicalAssignment`, `LogicalComponent`, `ArchitectureSnapshot` |
| `MarkView/Models/Architecture/ArchitectureScanner.swift` | Deterministic scan: file listing, git history, links between files (`SourceLinks` of the Core package), Modules and Book views, coverage, metrics, diff dependency changes |
| `MarkView/Models/Architecture/BookBuilder.swift` | The Book's skeleton without AI: text-document formats and their headings, GitHub slugs, chapters with nested sections and line ranges, link extraction (Markdown, reference, wiki, AsciiDoc, RST) and resolution to the section, reading order, nodes and `links` edges |
| `MarkView/Models/Architecture/BookAnnotator.swift` | The Book's AI step as pure functions: the chapter prompt and schema, windows for long chapters, answer validation, applying summaries, importance, `related` edges, AI sections for headless documents and items; the parts/book call |
| `MarkView/Models/Shared/WikiLinkResolver.swift` | Obsidian's choice among same-named notes (own folder, shortest path, alphabetical); used by the editor's wiki-link click and the Book |
| `MarkView/Models/Architecture/ArchitectureStore.swift` | `@MainActor` state and orchestration: scan, the 4-step AI analysis, Logical view derivation, contents, ratings, filters, ⚡ search, edge notes, PR overlay, persistence, web payload |
| `MarkView/Models/Architecture/XRayDigest.swift` | Unit folder plan and project overview for prompts; `completedObjects` and related parsers for streamed JSON |
| `MarkView/Models/Architecture/XRayCluster.swift` | Louvain clustering of unit folders into clusters (components) and groups (provisional subsystems) |
| `MarkView/Models/Architecture/XRayContent.swift` | Per-file contents outline (local declarations or AI), its cache, diagram nodes |
| `MarkView/Models/Architecture/XRaySearch.swift` | ⚡ search request (prompt and schema), symbol hints, validation of the places |
| `MarkView/Views/Architecture/ModuleExplorerView.swift` | Right-panel Terminal tab (historical name) with usage and cost header |
| `MarkView/Views/Architecture/GraphCreatorSheet.swift` | "New Graph Diagram" sheet: builds a Mermaid-generation prompt for the AI terminal |
| `MarkView/Resources/Editor/js/markview-architecture-*.js` (five files) | X-Ray web UI: Cytoscape + ELK rendering, overlays, details panel, PR panel |
| `MarkView/Resources/Editor/js/markview-canvas.js` | JSON Canvas (`.canvas`) viewer with pan/zoom, properties panel and TOC headings |
| `MarkView/Resources/Editor/js/markview-diagram-viewer.js` | Full-screen pan/zoom overlay for rendered Mermaid SVGs |
| `MarkView/Resources/Editor/vendor/js/cytoscape.min.js`, `elk.bundled.js`, `cytoscape-elk.js` | Bundled libraries, loaded lazily (`markview-architecture-*.js`); built by `tools/web-vendor/` |

Integration points outside these files are listed in §4.

---

## 3. Key types

### 3.1 Data model (`ArchitectureModel.swift`)

- **`ArchNode`** has `id`, `parent`, `kind`, `name`, `path`, `language`, `loc`,
  `files`, AI `summary`/`role`/`tech`, `signature` and `summarySignature` (a stale
  description is detected by comparing them), `component`, `tags`, plus `line` and
  `anchor` for content items (these two are never stored in the DB).
  - Kinds used: `root dir package file externalGroup external doc section component
    service app job datastore queue client infra moduleRef collection group entity`. The
    doc comment at lists a subset.
- **`ArchEdge`** has `source`, `target`, `kind`, `weight` and `label`.
  - Kinds in the scanner: `imports`, `references`, `uses` (to an external package) and
    `links` (between documents).
  - The Deployment view uses `calls`. The web side adds `added` and `removed` for PR
    dependencies (`markview-architecture-*.js`).
- **`ArchView`** holds `id` plus nodes and edges. The ids are `logical`, `modules`,
  `deployment` and `docs`. `pr` is built only in JS.
- **`ArchitectureSnapshot`** is everything that gets persisted: views,
  `coverage`, `metrics`, AI `components`, `assignments`, user `overrides`, `ratings`
  (by filter id, then by key), deployment hints and signature, `language`, `logicalDraft`,
  timestamps and `gitHead`.

Node id prefixes, which the JS relies on:

| Prefix | Meaning | Source |
|---|---|---|
| `m:` / `m:<path>` | Structure root / folder or file | `ArchitectureScanner.swift` |
| `x:` / `x:<pkg>` | External group / package | `ArchitectureScanner.swift` |
| `d:` / `d:<dir>/` / `d:<doc>` / `d:<doc>#<slug>` / `d:<doc>#<slug>/<c>.<g>.<i>` | Book / part / chapter / section (GitHub heading slug, `-1`, `-2` for duplicates; nested through `parent`) / item under a section | `BookBuilder.swift` (`build`, `chapter`), `XRayContent.nodes(idBase:)` |
| `l:` / `l:c:<comp>` / `l:f:<path>` / `l:d:<comp>\|<folder>` / `l:c:_other` | Logical root / component / file / folder group / Unassigned | `ArchitectureStore.swift` |
| `l:e:<path>#<c>.<g>.<i>` | Content collection / group / item | `XRayContent.swift` |
| `p:` / `p:<id>` / `p:<id>\|<moduleId>` | Deployment root / node / module running in it | `ArchitectureStore.swift` |
| Component ids `s-<id>` / `c-<clusterId>` | Subsystem / named cluster | `ArchitectureStore.swift` |

Rating keys: `p:<path>`, `c:<componentId>`, `dep:<deploymentId>` or a Docs section id
(`ImportanceRater.swift`, `ArchitectureStore.swift`).

### 3.2 `ArchitectureScanner` (struct, not isolated, runs off main)

- `run()` produces `Result` (modules, docs, coverage, metrics, deployment hints
  and signature, git HEAD).
- `listFiles(root:)` runs `git ls-files -co --exclude-standard -z`, falling
  back to a filtered directory walk. It drops `skippedDirectories`.
- `gitHistory()` makes one `git log -n 20000 --name-only` pass. A commit is a
  bug fix when its subject matches the regex at.
- `buildModulesView`:
  - Folds chains of single-child folders into one node. A folder with a manifest becomes
    `package`.
  - Reads the links through `SourceLinks` (Core), the one reader the X-Ray, the Audit and the Code Organism share:
    - imports: relative paths, `paths` aliases and `baseUrl` of the nearest `tsconfig.json`/`jsconfig.json`, packages of the
      workspace (`package.json`, `dist` followed to `src`), Go packages of the longest matching module, Rust crates, Python,
      Ruby and C includes (`SourceImports`, `SourceImportIndex`);
    - types, for Swift, Java, Kotlin, Scala, C#, Dart and ObjC: a file that names a type exactly one file declares
      (`SourceTypeNames`). A nested type counts only with its outer type (`Codec.Decoder`, or inside `Codec`), and a file sees the
      types of its own Swift module and of the modules it imports, so a package never uses the app.
  - Draws an external package only if a manifest declares it.
- `buildDocsView` reads every text document (`BookBuilder.isTextDocument`: Markdown,
  `.txt`, `.rst`, `.adoc`, `.org`) in parallel with `DispatchQueue.concurrentPerform`,
  turning each into a `BookBuilder.Chapter` (title, nested sections with line ranges, links)
  and the set into the Book view with `BookBuilder.build`. It keeps the path-like tokens and
  links that mention source files for documentation coverage. Only Markdown also joins the
  Structure and Logical views.
- `computeCoverage` gives each file `none`, `fresh` or `stale`. A folder
  mention counts only when the folder holds 25 or fewer source files.
- `functionComplexity` matches functions with per-language regexes, finds
  bodies by brace matching (or indentation for Python and Ruby), and credits each decision
  point to the innermost body.
- `dependencyChanges(lines:projectFiles:configurations:)` finds the import edges a diff adds
  or removes. The PR overlay uses it.
- `runTool` runs a process, reads stdout to EOF and then waits, so a full pipe
  cannot deadlock it. It blocks the calling thread.

### 3.3 `ArchitectureStore` (`@MainActor final class`, `ObservableObject`)

Published state: `snapshot`, `status`, `error`, `prSources`, `prOverlay`,
`revision` (every bump re-sends the payload) and `progress` (sent separately, throttled).

Main methods:

| Method | What it does |
|---|---|
| `open(root:db:)` | Shows the stored snapshot (DB, or JSON for a folder X-Ray), then `scan` and `refreshPRSources` |
| `scan(root:db:)` | Detached scanner run. Keeps summaries, roles, AI-renamed folders, the Deployment view, components, assignments, overrides and still-valid ratings. Then either chains `analyze` or runs `outlineContents` |
| `analyze(root:db:)` | The 4-step AI analysis (§5.2). Cancellable through `cancelAnalysis()` |
| `xrayCall` | Every X-Ray AI call: the X-Ray model, `effort = "low"`, answer cache by SHA-256 of tool, model, system prompt, prompt and schema |
| `nameClusters` | Chunks of 35 clusters, named in parallel with `withThrowingTaskGroup`, then one subsystem-grouping call |
| `applyClusters` (nonisolated static) | Clusters plus names, merges and grouping become components, assignments and importance ratings |
| `applyLogical` (nonisolated static) | Derives the Logical view and each Modules node's `component` and `tags`. Deterministic |
| `setComponent` | User override of the component for a path |
| `outlineContents` / `buildOutlines` / `outlineFile` | File contents outlines |
| `rateImportance` | AI rating of one container's children |
| `searchFilter` / `aiSearch` | Topic filter (keywords, then AI confirmation) / ⚡ search |
| `saveSearchAnswer` | Writes `docs/research/RES-nnn-<slug>.md` |
| `explainEdge` | Streams why an arrow exists, with the code lines behind it as evidence |
| `describe` | Two or three sentences for a folder or file, stored on the Modules node |
| PR overlay | Sources, diff, `loadPR`, `reviewPR`, `analyzePR`, `explainPRFile`, `askPR`, `prFileNotes`, GitHub actions, findings |
| `payloadJSON(mode:)` / `progressJSON()` | Web payload |

### 3.4 `XRayDigest`, `XRayCluster`, `XRayContent`, `XRaySearch` (namespaces, pure, thread-agnostic)

- **`XRayDigest.plan`** (`XRayDigest.swift`) caps units at `maxUnits = 360` by
  dropping the deepest levels first. Every sort breaks ties by path so the prompts come out
  byte-identical and the answer cache hits.
- **`XRayDigest.completedObjects(in:key:)`** extracts the complete objects
  from a JSON array that is still streaming. The ⚡ search and live ratings use it.
- **`XRayCluster.clusters`** (`XRayCluster.swift`) builds a graph from these edge
  weights:
  - Imports and links: `1 + log2(weight)` per unit pair.
  - Co-change: `2 × 1/(n-1)` per commit, over the last 3000 commits, skipping commits that
    touch more than 25 files.
  - Parent tie: 0.5.

  It then runs Louvain. The fine level is the first level with 70 or fewer communities
  (`maxClusters`). The coarse level is the last level with at least 3 communities.
- **`XRayContent`** (`XRayContent.swift`) draws at most 20,000 content nodes and sends
  at most 2500 lines for an explicitly requested AI outline. Local code, Markdown and
  HTML outlines need at least two items.
- **`XRaySearch.places`** (`XRaySearch.swift`) accepts only paths inside `root`,
  clamps line ranges to the file and removes duplicates.

### 3.5 Removed types

`IncrementalCompiler` and `DependencyGraphScheduler` described in the 2.17.0 audit were deleted. The editor's block deltas, which
a later release wrote into the `blocks` table, are gone too: the page no longer extracts blocks and `SemanticSchema` step 3 drops the
table. Nothing in this section's subject (the X-Ray) used them.

### 3.6 Web (`markview-architecture-*.js`)

The page code is split over five files in `Resources/Editor/js/` (`-model`, `-graph`, `-details`, `-panels`, `-toolbar`); in 2.17.0 it was one IIFE, and the paragraphs below describe that code. Where a name below is not found in those five files, the code was not re-read. The 2.17.0 text: the code is one IIFE. Its state lives in `ui` and `cy` (the Cytoscape
instance). Entry points exposed to Swift:

- `window.showArchitecture(payload)`
- `window.setArchitectureProgress(progress)`
- `window.architectureFocus(id, viewId)`
- `window.leaveArchitectureView()`

It wraps `setContent`, `setStructuredContent`, `setCodeContent` and `setTheme` so that
other content leaves the X-Ray.

---

## 4. Internal interfaces

### 4.1 Who calls in

| Caller | Call | Location |
|---|---|---|
| `WorkspaceManager` | Owns the project store `architecture` and folder stores `folderXRays` (`xrayStore(for:)`) | `WorkspaceManager.swift` |
| `CodeAndXRayCoordinator.openXRayTab` | Opens a tab with a marker URL (`.markview-architecture`, `.markview-pr-xray`, `.markview-architecture-<hash>`), then `store.open` | `Models/Architecture/CodeAndXRayCoordinator.swift` |
| `CodeAndXRayCoordinator.openXRay(for:)` | File-tree X-Ray. A folder opens its own X-Ray; a file opens Explain | |
| `CodeAndXRayCoordinator.openPRXRay` | PR X-Ray tab (`TabKind.pullRequestScope`) | |
| `CodeAndXRayCoordinator.explainSymbol` | "Explain with AI — everything related": sets `searchSymbols`, a temporary filter, `activate(filterId:)` | |
| `CodeAndXRayCoordinator.handleArchitectureAction` | Every `arch` bridge message (table below) | |
| `CodeAndXRayCoordinator.codeNotesJSON` | `prFileNotes`, `searchNotes`, `prRelativePath` for the code viewer's lenses | |
| `CodeAndXRayCoordinator.createFilter` / `setTemporaryFilter` / `deleteFilter` | `filtersChanged`, `forgetRatings` | |
| Workspace switch | `architecture.reset()`, `folderXRays = [:]` | `WorkspaceManager.swift` |
| `EditorView.routeArchitecture` | Subscribes to `$revision` (full payload) and `$progress` (250 ms throttle) | `EditorView.swift` |
| (the PR list of the 2.17.0 terminal picker) | `ArchitectureStore.openPullRequests` no longer exists; PR sources are listed by `ChangeSource` through `gh pr list` | `Models/Architecture/ChangeSource.swift` |
| `ContentView` | Presents `GraphCreatorSheet` | `ContentView.swift` |
| `TOCView` | Terminal tab shows `ModuleExplorerView` | `TOCView.swift` |

### 4.2 Bridge messages

JS sends everything as `webkit.messageHandlers.bridge.postMessage({type: 'arch', payload:
{action, …}})` (`markview-architecture-*.js`). `WebViewBridge` routes it
(`WebViewBridge.swift`), then `EditorView.bridge(_:didReceiveArchitectureAction:)`
(`EditorView.swift`), then `CodeAndXRayCoordinator.handleArchitectureAction`. The action
always applies to the X-Ray of the **active tab** (`WorkspaceManager.swift`).

| Action | Fields | Swift target |
|---|---|---|
| `openFile` | `path`, `line?`, `endLine?`, `find?`, `fromPR?`, `fromSearch?` | Path must stay under root. With `fromPR`, the file opens from `prFileURL` |
| `rescan` / `analyze` / `cancelAnalysis` | none | `scan` / `analyze` / `cancelAnalysis` |
| `describe` | `view`, `id` | `describe` |
| `setComponent` | `path`, `component` | `setComponent` |
| `rateImportance` | `view`, `parent`, `filter` | `rateImportance` |
| `filterSearch` | `filter` | `searchFilter` |
| `tempFilter` | `criterion` | `CodeAndXRayCoordinator.setTemporaryFilter` |
| `createFilter` / `deleteFilter` | `name`, `criterion` / `id` | `ImportanceRater.addFilter` / `removeFilter` |
| `outlineFile` | `path` | `outlineFile` |
| `explainEdge` | `view`, `source`, `target`, `kind`, `label?`, `again?` | `explainEdge` |
| `saveSearchAnswer` | `filter` | `saveSearchAnswer`, then opens the file |
| `showPR` / `openPRXRay` / `openPRNumber` / `refreshPRSources` | `source` / `text` | PR loading |
| `reviewPR` / `analyzePR` | `again?` | `reviewPR`/`reviewAgain` / `analyzePR(fresh:)` |
| `prFileDiff` / `explainPRFile` / `askPR` | `path`, `question` | Per-file PR work |
| `prAction` | `op` (approve, requestChanges, comment, merge, close), `method`, `body` | Allowlisted at `WorkspaceManager.swift`, then `GitHubClient` |
| `prFindingFix` / `prFixAll` / `prFindingExplain` / `prFindingComment` / `prFindingIssue` / `prFindingDismiss` | `path`, `index` | Findings |
| `prTasksToTerminal` / `copyPRTasks` | none | `prTasksText()` to the AI terminal (not submitted) or the clipboard |
| `openURL` | `url` | Only `https://github.com/…` |

Swift sends two calls back:

- `bridge.showArchitecture(json)` evaluates
  `window.showArchitecture && window.showArchitecture(<payload>)`.
- `bridge.setArchitectureProgress(json)` works the same way (`WebViewBridge.swift`).

The canvas viewer sends `canvasOpenFile {path}`, `linkClicked {href}` (`http(s)` only) and
`headingsUpdated` (`markview-canvas.js`).

### 4.3 What it calls

- **AI:** `CLICompletion.run(request, onActivity:/onDelta:)`, then `result.record(in: db)`
  for usage and cost.
  - Most X-Ray calls use no tools and send all their input in the prompt.
  - `explainEdge`, `describe` and the ⚡ search set `readableFolder: root`, which gives the
    CLI `Read`, `Grep` and `Glob` in that folder (`CLICompletion.swift`).
  - Model: `AIAssistantPreferences.xrayModel(for:)` (`AIAssistants.swift`).
  - Output language: `ActionOutputLanguage`.
- **Semantic DB:** `loadArchitecture`, `saveArchitecture`, `loadArchitectureReview` and
  `saveArchitectureReview` (`SemanticDatabase.swift`).
- **Filters:** `ImportanceRater` (`request`, `parse`, `sectionText`, filters in
  UserDefaults) and `FilterSearch` (`terms` is an AI call cached as `terms-<hash>.json`;
  `scoreFiles`, `levels`, `excerpt`).
- **Code navigation:** `CodeNavigator.find/rank/sortUsages` for symbol hints
  (`XRaySearch.swift`).
- **Git:** `/usr/bin/env git …` through `ArchitectureScanner.runTool`.
- **GitHub:** the `gh` binary through `runGH`, found on `CLIToolLocator.subprocessPath`
  (`ArchitectureStore.swift`), plus `GitHubClient` for PR info, review, merge,
  comments and issues.
- **Features:** `FeatureAssistant.nextNumbered`, `FrontMatter`, `FeatureStore.today` and
  `featureSlug` for saved search answers (`ArchitectureStore.swift`).

---

## 5. Runtime flows

### 5.1 Open the tab, show the stored map, rescan

```mermaid
sequenceDiagram
    participant U as User
    participant WM as WorkspaceManager
    participant S as ArchitectureStore (@MainActor)
    participant Sc as ArchitectureScanner (detached)
    participant DB as SemanticDatabase
    participant EV as EditorView
    participant JS as markview-architecture-*.js
    U->>WM: openArchitecture / openXRay(folder)
    WM->>WM: openXRayTab(scope) (marker tab)
    WM->>S: open(root, db)
    S->>DB: loadArchitecture() (or loadPersisted JSON)
    S-->>EV: revision += 1
    EV->>JS: showArchitecture(payloadJSON)
    S->>Sc: Task.detached { run() }
    Sc-->>S: onProgress(phase, done, total) via Task @MainActor
    Sc-->>S: Result
    S->>S: merge previous AI data, applyLogical
    S->>DB: saveArchitecture (commit)
    S-->>EV: revision += 1
    alt never enriched / needs regrouping / language changed
        S->>S: analyze()
    else
        S->>S: outlineContents()
    end
```

The scan keeps previous AI data for nodes that still exist (`ArchitectureStore.swift`).
It does not carry the Deployment view's freshness forward: the view is kept as it was, and
`pendingDeploymentSignature` decides later whether to remap it.

`analyze` is chained only once per `open`, and only when one of these holds
(`ArchitectureStore.swift`):

- `enrichedAt == nil`
- `needsRegrouping`: more than 50 files, or more than 10 % of files, land in
  `l:c:_other`
- the stored `language` differs from `graphLanguage`

### 5.2 AI analysis: build and name the graph (5 steps)

```mermaid
flowchart TD
    A[analyze] --> B["Step 1: Finding the structure<br/>detached: XRayDigest.plan + XRayCluster.clusters"]
    B --> C{no components yet<br/>or draft?}
    C -- yes --> D["applyClusters(names: [:]) provisional<br/>commit"]
    C -- no --> E
    D --> E["Step 2: Naming components<br/>chunks of 35 clusters in parallel (xrayCall)"]
    E -. async let .-> F["mapDeployment<br/>(skipped if config signature unchanged)"]
    E -. async let .-> BK["annotateBook beside the naming<br/>one call per chapter, 4 in flight"]
    E --> G{more than 35 clusters?}
    G -- yes --> H[one grouping call: system + subsystems]
    G -- no --> I[grouping came with the single call]
    H --> J["applyClusters into the live snapshot (update) + save"]
    I --> J
    J --> K["Step 3: Mapping deployment<br/>await deployment, insert view"]
    K --> L["enrichedAt, language, deployment view: one update + save"]
    L --> M["Step 4: Annotating the book<br/>await the Book started in step 2; its progress shows now"]
    BK -.-> M
    M --> N["Step 5: Indexing file contents<br/>buildOutlines (local)"]
```

1. **Structure** (`ArchitectureStore.swift`). The plan and the clusters are
   computed off main. On first run, or while the grouping is still a draft, the clusters
   appear at once under provisional names. A component takes its folder name; a subsystem
   takes the main top folder of its group.
2. **Naming**.
   - Each chunk prompt has `plan.overview` plus one line per cluster (`clusterLine`): folders, packages, declared names, the README line and the "name in"
     language. That language is a local Cyrillic/Latin majority vote (`XRayDigest.swift`).
   - Each answer is applied as it lands to the snapshot on screen through `update(save: false)` (shown live, saved when the
     naming ends, or after a Stop or failure), never to a copy taken when the step began: the Book is annotated meanwhile
     (since 7.19.0, PR #466). Every assistant call of one Analyze waits for one of its `SideBySide.Slots(limit: 4)`.
   - `mergeInto` chains are followed without cycles.
   - Importance for components and subsystems comes with the names, so no separate calls
     are needed.
3. **Deployment**.
   - Input: the config files from `deploymentHints`, inlined at up to 4000 characters each
     and 40,000 in total (`XRayDigest.swift`), plus the 60 largest units.
   - Output: `p:` nodes, `moduleRef` children for the modules each node `runs`, and
     `calls` edges.
   - It is skipped when the deployment config signature has not changed and a Deployment
     view exists.
4. **Book** (§5.11). One call per chapter whose content signature, output language or
   prompt version changed since it was annotated (`annotateBook`), windows of at most 2500
   lines for long chapters, four calls in flight, at most 150 calls per Analyze; then one
   call per 35 parts for the parts' blurbs and the book summary. Answers land one by one. In Analyze it starts beside the naming
   (step 2) and step 4 awaits it; it replaces only the docs view and adds its levels to the live ratings, and its counts reach the
   progress line in step 4 (`bookProgress`).
5. **Contents** (§5.4).

Cancelling (`cancelAnalysis`, where the JS Stop button posts `cancelAnalysis`) cancels
`analysisTask`. The structure found so far is committed if it differs.

**Answer cache.** `xrayCall` hashes the complete request. Unchanged input (for example the
same clusters) is answered from `.dde/cache/xray/<hash>.json` without calling the AI.

### 5.11 The Book: documents as parts, chapters and sections

The Book view (`docs`, button "Book") is the X-Ray of a project's or folder's text documents.

- **Skeleton, no AI** (`BookBuilder`, in the scan). Folders are parts (`dir`), documents are
  chapters (`doc`; the title H1 names it when it is the only H1), headings H1–H6 are sections
  (`section`) nested by level through `parent`, each with `line`, `endLine` (to the next
  heading of the same or a higher level) and `anchor`. Ids use GitHub heading slugs so a
  heading keeps its id when it moves, and `file.md#anchor` links resolve by string equality.
  At most 300 sections per chapter (deepest levels dropped first; links to a dropped heading
  land on its nearest kept ancestor). Reading order: README/index first, then natural sort.
  Links in the text — inline, reference-style, wiki (`[[Doc#Heading|alias]]`), AsciiDoc
  `xref:`, RST `<path>`_ — become `links` edges from the innermost section containing the
  link to the section (or chapter) they name; self, ancestor and descendant links are dropped,
  repeats add weight. Wiki names resolve with `WikiLinkResolver` (own folder, shortest path).
- **Annotations** (`BookAnnotator`, Analyze step 4 or "Describe this chapter" /
  "Describe remaining chapters" → bridge action `describeBook`). Per chapter the AI returns
  the chapter summary and importance, a summary, importance and `refs` per section, and for
  large chapters (> 300 lines or > 12 sections) or documents without headings the items each
  section is made of (`items` → `XRayContent.nodes(idBase:)` under the section) and, for
  headless documents, the sections themselves. `refs` become `related` edges (dashed in the
  web view, the reason in `label`). Importance goes into `ratings["importance"]` under
  `p:<path>` and section ids, so the Importance overlay colours the book. The chapter's
  `summarySignature` is `<content SHA>|<language>|<prompt version>`; `xrayCall` caches the
  answers, and `scan` carries annotations, items and `related` edges of unchanged chapters
  into the rescanned view (`carryBookAnnotations`), section summaries by id for changed ones.
- **Web view.** Parts open by default (top-level parts only above 60 chapters), chapters
  closed. Labels show the title and the first sentence of the annotation; a chapter is the
  aggregation boundary like a file. Double-click opens a chapter's sections, then a section's
  sub-sections and items; a leaf section or item opens the document at its line (`openFile`
  with `line` and `find`). The panel shows the lineage ("In: part › chapter"), the summary,
  the line range, and the cross-references both ways from the view's own edges (closed
  targets included), each a button that focuses the target.
- **Search.** `bookSections(in:)` gives every section with its range; ⚡ filters, "I Need to
  Understand" and the keyword scoring rate nested sections by their ranges (`searchTable`),
  and the ⚡ search prompt gets up to 15 annotated sections whose title or summary mention the
  question (`bookHints`).

### 5.3 Logical view derivation (deterministic)

`applyLogical` (`ArchitectureStore.swift`):

1. For each Modules folder or file, it finds the nearest assignment walking up the path.
   User `overrides` win.
2. It sets `component` and `tags`. Tags come from `pathTags` (folder names, test and
   generated patterns) plus the AI's tags.
3. It builds `l:` → `l:c:<component>` (nested by `parent`) → `l:f:<path>`.
   - A component with many files gets `l:d:` folder groups, each inside the nearest one above it; a folder that only leads to one
     other folder has no group.
   - Files without a component go to "Unassigned" (`l:c:_other`).
4. It copies the Modules edges with `m:` rewritten to `l:f:` and inserts the
   view first.

### 5.4 File contents (collections, types, items)

`buildOutlines` (`ArchitectureStore.swift`):

1. It loads stored outlines whose `signature` (size plus mtime in ms) still matches
   (`XRayContent.swift`). AI outlines written for another output language are
   dropped.
2. It outlines up to 5000 missing files locally on a detached task: declarations for
   supported code files of any length, headings for Markdown, and identified HTML
   regions or headings. This does not start a per-file AI call, including on repeat analysis.
3. The file details panel can request a deeper AI outline. The selected X-Ray model
   runs at low effort with a 60-second limit; separate file requests can run concurrently.
   A timeout leaves the local outline intact and is reported as an outline failure.
   The assistant prompt numbers the file's lines (`XRayContent.numbered`) and asks for
   collections, groups and items, each with a 1-based line. Lines are clamped, and markdown
   anchors are computed so a click can find the item in the rendered document
   (`XRayContent.swift`).
4. `withContents` appends up to 20,000 `collection`, `group` and `entity` nodes under the
   Logical file boxes **in the payload only**. A part needs at least four items and another
   part to earn a collection level; a type group needs at least four items and another group
   in that part. Smaller or redundant levels are skipped even for cached outlines, and
   their items attach to the next useful parent. The nodes are never persisted in the DB
   (`ArchitectureStore.swift`, `XRayContent.swift`).

### 5.5 Render in the web view

```mermaid
sequenceDiagram
    participant S as ArchitectureStore
    participant EV as EditorView (Combine)
    participant JS as showArchitecture
    participant CY as Cytoscape + ELK
    S->>EV: $revision changed
    EV->>JS: evaluateJavaScript(showArchitecture(payload))
    JS->>JS: enter(), resetForRoot if root changed, renderToolbar
    JS->>JS: loadLibraries() (once: cytoscape, elk, cytoscape-elk)
    JS->>JS: key = view|scannedAt|enrichedAt|components shape|PR shape
    alt key changed
        JS->>CY: render(): remove all, add buildElements(), layout()
    else
        JS->>CY: restyle() (labels, fills; relayout only if a box resized)
    end
    S->>EV: $progress (throttled 250 ms)
    EV->>JS: setArchitectureProgress(progress)
```

- **Drawing** (`markview-architecture-*.js`).
  - Roots of kind `root` are transparent.
  - A node's children are drawn only while it is in `ui.expanded[view]` (double-click, or
    `activate`).
  - Every edge is lifted to the nearest drawn ancestor of each end (`representative`), and
    parallel edges are summed into one weight.
  - Box size comes from the label length; the Size overlay scales it up to 3.2×.
- **Layout**. The Code overview is placed by hand (`layeredBands`): bands, columns,
  Users and External, with the band width chosen in a second pass from the canvas aspect so the
  diagram fills the window. Everything else goes through ELK with `hierarchyHandling: SEPARATE_CHILDREN`:
  - `rectpacking` for sparse groups (fewer links than a quarter of the nodes) and for any box with more than 20
    children (`flowLimit`, BUG-012: a layered flow of dozens of files that reference one another spread
    MarkView/Models over 6338×3310 px, 2% filled),
  - otherwise `layered`, direction RIGHT, `LAYER_SWEEP`, model order kept.

  Positions carry over between renders. New nodes start at their parent and fade in.
- **Interaction**.
  - Tap a node: select it and highlight its neighbourhood.
  - Tap an edge: post `explainEdge`.
  - Double-tap: expand or collapse, or open a file, document, section or item.
  - The wheel zooms, using Cytoscape's default at `wheelSensitivity: 0.25`.
  - Breadcrumbs zoom out.
- **Automatic view choice.**
  - While the analysis runs, `autoExpand` opens top subsystems so the structure can be seen
    growing, until the user navigates.
  - With no Logical view yet, the Structure view is shown unless the user chose a view.
- **Details panel ("explanations")** (`renderDetails`). It shows:
  - the AI summary; a node without one posts `describe` once,
  - the rating and its reason,
  - a component picker (`setComponent`) and tags,
  - an open/reveal link, and "Deepen with AI" (`outlineFile`),
  - connection counts,
  - Health metrics, documentation coverage and PR changes.

  Other panels: `renderEdgeDetails`, `renderSearchAnswer` and
  the PR panel, file panel and chat. Everything is built with
  `textContent` and DOM nodes. `innerHTML` appears only with static strings.

### 5.6 Overlays, ratings and search

- **Metric overlays** (Complexity, Bugs, Tests, Documentation, Freshness, Size) are
  computed in JS from `snapshot.metrics` and `snapshot.coverage`. A folder
  shows its worst or newest file.
- **Importance** (`ImportanceRater.importance`).
  - Components and subsystems are rated during naming.
  - Folders, files, documents and sections are rated lazily. `requestRatings` posts
    `rateImportance` for each drawn parent with unrated children.
  - `rateImportance` sends one call per container (`ArchitectureStore.swift`).
    Folder and file ratings carry the node `signature` and are dropped on rescan when the
    content changes.
- **User topic filters** (`searchFilter`). Steps:
  1. `FilterSearch.terms`: an AI call, cached.
  2. A local keyword score over all Modules files and Docs sections.
  3. Provisional levels are committed and drawn dashed.
  4. The top 40 files go to the AI with excerpts. Ratings stream in through
     `receiveRatings` (debounced 700 ms), then the final ratings are
     committed.
- **⚡ search** (`aiSearch`), for temporary filters with ids `tmp-…`. Steps:
  1. Candidates: keyword hits, or definitions and usages from `CodeNavigator` when started
     from a symbol (`WorkspaceManager.swift`).
  2. `XRaySearch.request`: a read-only agent with Read, Grep and Glob, 900 s timeout
     (`XRaySearch.swift`).
  3. Places stream in through `receiveSearch`, debounced 700 ms.
  4. The final `searchTable` marks files and sections `strong` (red). It also marks
     components (`c:`) and deployment nodes (`dep:`) the AI named. The `answer` and `steps`
     become `searchAnswers`, which appear in the details panel and can be saved to
     `docs/research`.

### 5.7 Explain an edge

`explainEdge` (`ArchitectureStore.swift`) works like this:

1. `memberFiles` resolves both ends to files.
2. `linkEvidence` greps up to 200 source files, off main, for lines naming the target
   files' stems. It keeps at most 20 lines, each under 240 characters.
3. The AI (read-only, with `readableFolder`) streams Markdown into `edgeNotes`. The
   revision bump is coalesced to about 300 ms.

Notes last for the session only. They are keyed `view|source|target`.

### 5.8 Pull-request overlay and PR X-Ray

Sources come from `listPRSources`:

- `local`: all changes against the base branch, uncommitted work included.
- `gh:<n>`: up to 50 open and 30 closed pull requests through `gh pr list`.
- `cmp:<ref>` and `rev:<ref>`: a branch comparison chosen from the Git tab's branch menu
  (`CodeAndXRayCoordinator.compareBranch`). They start at the merge base of `<ref>` and `HEAD`.
- `at:<sha>`: the working copy against one earlier commit chosen by date (see below). Chosen
  sources are kept by `refreshPRSources`; the others are rebuilt from git on every refresh.

**Comparison by date** (`HistoricalBaseline.swift`, feature `x-ray-comparison-by-date`). The PR
tab's *Compare with a date…* button opens a date picker in the page. The page posts
`historyCommits {day: "YYYY-MM-DD"}`; `ChangeReviewStore.listHistory` reads
`git log --branches` off the main thread and keeps the commits whose **committer** timestamp falls
on that calendar day in the user's own time zone (`Calendar.autoupdatingCurrent`; the filter runs
in Swift because git's `--since` stops walking at an old commit and would miss a commit with a
wrong clock). The answer travels in the payload as `history {day, state, commits[]}`; only the
latest request is kept. Choosing a commit posts `compareWithCommit {sha}`, which names the source
`at:<full sha>` and shows it through `showComparison`, with no AI run until Analyze or Review is
pressed. The baseline is the chosen commit itself (not a merge base), so a commit of any local
branch works. `diff(for:)` runs `HistoricalBaseline.diffArguments`: `git diff <sha>` with
`--no-renames` (a pure rename has no content lines to parse, so it reads as a removed and an added
file), `core.quotepath=off` and `--no-ext-diff`, plus the untracked files as additions as for
`local`. `prBase` is the commit, so a removed file opens as it was in it. The local-changes reload
when the working copy moves on applies to `at:` sources too.

`loadPR` then:

1. For `gh:<n>`, fetches the PR head with `git fetch <remote> pull/<n>/head` and the base
   branch, with `GIT_TERMINAL_PROMPT=0`. It then diffs merge-base..head. If
   the fetch fails it falls back to `gh pr diff`.
2. For `local`, diffs `git diff <merge-base>`, plus untracked text files (at most 200 files
   of up to 512 KB each) turned into synthetic additions.
3. Parses the per-file ranges (`parseDiff`) and the dependency changes from added and
   removed import lines.

The AI passes, all using the X-Ray model at low effort:

- `reviewPR`: per-file verdicts and findings. The diff is clipped at 200 KB and the result
  is cached in `arch_reviews` by the diff's SHA-256.
- `analyzePR`: summary, verdict, per-component impact, risks and checks. It goes through
  `xrayCall`, so it is cached.
- `explainPRFile`: the logical changes in one file.
- `askPR`: streamed chat.
- `explainFinding`: streamed.

`prFileNotes` maps diff lines onto the file as it is now through an LCS
(`lineMap`). For local changes it reloads the diff at most every 10 s when
they drift. `prFileURL` writes the change's version of a file into
`~/Library/Caches/MarkView/pull-requests/<hash>/…` so the viewer shows the code under review.

In JS, `buildPRView` keeps only the changed files and their ancestors (the **focused map**).
Files the X-Ray has no node for, new ones and removed ones, are added by `changeExtras` to the
component of their folder (the nearest folder that still exists for a removed file; a node with
no container at all stands alone at the top) and are marked `removed` when the change deletes
them. It draws `added` and `removed` dependency edges (green, and red dashed). The PR tab's
**Focused / Full map** switch (`ui.prMap`) chooses between that view and `buildFullPRView`, the
whole Logical (else Structure) view plus the same extras; `openChangedParts` opens the parts
the change touches once per change. In the PR tab the overlay menu works (the AI filters are not
offered): the Pull request overlay dims untouched parts, every other overlay colours the parts
and leaves them undimmed. Changed parts keep their marks whatever the overlay: `changeFacts`
adds a halo (`underlay`) to changed leaves, `+added −removed` to the label, and a removed file
gets a ✕ in its name, a dashed red outline and `removed −N`. The web checks are
`tools/tests/xray-comparison-web-tests.sh`.

### 5.9 Incremental update

There is no file watcher in this subsystem. Updates happen like this:

- On every `open`, and on **Rescan**, a full scan runs. Previous AI data survives by node
  id. Ratings with an old signature are dropped.
- The Logical view is re-derived. `analyze` re-runs automatically only on the conditions in
  §5.1. **Analyze** is the manual trigger. The answer cache means only changed input costs
  an AI call.
- Outlines are refreshed per file by signature (§5.4).
- The Deployment view is remapped only when its config files change.

### 5.10 Canvas, Mermaid full screen and Graph Creator

- **`.canvas` files** (`markview-canvas.js`).
  - `renderCanvasView` parses `state.markdown` as JSON Canvas 1.0 and builds a DOM world
    with SVG bezier edges.
  - Wheel zooms, shift+wheel pans, and dragging the background pans.
  - Node titles go to the TOC as `headingsUpdated` with ids `cv-<id>`. `scrollToHeading`
    focuses the node.
- **Mermaid full screen** (`markview-diagram-viewer.js`). `decorateMermaidDiagrams` adds an
  expand button after `mermaid.run()` (`markview-render.js`). A double-click also
  opens it. The SVG is cloned at viewBox size, with the same pan and zoom scheme.
- **Graph Creator** (`GraphCreatorSheet.swift`).
  - It concatenates up to 3000 characters of each chosen `.md` file, capped at 15,000
    characters in total.
  - It builds a prompt asking for `graph-<type>.md` with a `%%INTERACTIVE` Mermaid block.
  - It sends the prompt to the AI terminal with `workspaceManager.sendToAssistant`. The
    assistant writes the file; the sheet does not.

---

## 6. Data model and persistence

### 6.1 Project X-Ray: SQLite `.dde/state.db`

The DB is created by `SemanticDatabase(workspacePath:)` at `.dde/state.db`. If that folder
cannot be written, it falls back to `~/Library/Application Support/MarkView/<folder>/`
(`SemanticDatabase.swift`). Schema at:

| Table | Columns | Content |
|---|---|---|
| `arch_nodes` | `view, id` (PK), `parent_id, kind, name, path, language, loc, files, summary, role, tech, signature, summary_signature, component, tags_json, line, end_line, anchor` | Nodes of every stored view (`logical`, `modules`, `deployment`, `docs`); read back `ORDER BY rowid`, so the Book keeps its reading order |
| `arch_edges` | `view, source, target, kind` (PK), `weight, label` | Edges |
| `arch_coverage` | `node_id` PK, `status`, `docs_json` | `CoverageEntry` by `m:<path>` |
| `arch_metrics` | `node_id` PK, `json` | `FileMetrics` JSON |
| `arch_meta` | `key` PK, `value` | `systemName, systemPurpose, components, assignments, overrides, logicalSignature, language, logicalDraft ("1"), ratings (without tmp-*), coverageReport, deploymentSignature, scannedAt, enrichedAt (unix seconds as text), gitHead, deploymentHints, codeSequences, codeModel, codeCoverage` (the last three are optional JSON) |
| `arch_reviews` | `diff_hash` PK, `json`, `created_at` | Encoded `PROverlay` after `reviewPR`, including the user's marks (dismissed, commented, issueURL). GitHub `info`, work in progress and `fileDiff` are stripped (`ArchitectureStore.swift`) |

`saveArchitecture` deletes the five snapshot tables and reinserts everything in one
`BEGIN IMMEDIATE` transaction (`SemanticDatabase.swift`). `loadArchitecture`
returns nil until `scannedAt` exists. Views are loaded in the order modules,
deployment, docs, then any others, so `logical` comes last.

`FileMetrics` JSON shape:

```json
{"loc": 120, "complexity": 14, "commits": 9, "bugfixes": 2, "isTest": false,
 "tested": true, "testFiles": ["Tests/FooTests.swift"], "lineCoverage": 0.62,
 "lastChanged": 1726000000, "functions": 8, "maxFunctionComplexity": 7,
 "maxFunctionName": "parse", "complexFunctions": 0}
```

`ratings` JSON shape (in `arch_meta.ratings`):

```json
{"importance": {"c:c-c3": {"level": "critical", "reason": "…"},
                "p:src/pay.ts": {"level": "high", "reason": "…", "signature": "ab12…"}},
 "f-payment-flow": {"p:src/pay.ts": {"level": "strong", "reason": "Mentions stripe", "provisional": true}}}
```

### 6.2 Folder X-Ray: JSON

A folder X-Ray has no DB (`WorkspaceManager.swift`). Its snapshot is written to
`<project>/.dde/xray-folders/<first 24 of ContentHash(scope)>.json`
(`WorkspaceManager.swift`). The file is the `ArchitectureSnapshot` encoded with
ISO-8601 dates, without temporary ratings. It is written detached and atomically
(`ArchitectureStore.swift`).

### 6.3 Caches

| Path | Format | Key | Writer |
|---|---|---|---|
| `<project>/.dde/cache/xray/<32 hex>.json` | The AI's structured answer (`[String: Any]` JSON) | SHA-256 of tool, model, system prompt, prompt and schema | `xrayCall` (`ArchitectureStore.swift`) |
| `<project>/.dde/cache/xray/terms-<24 hex>.json` | `[String]` | SHA-256 of `"terms\u{1}" + criterion` | `FilterSearch.terms` (`FilterSearch.swift`) |
| `<X-Ray root>/.dde/cache/xray-content/<24 hex>.json` | `XRayContent.Outline` `{signature, collections:[{name, summary?, groups:[{name, items:[{name, line, summary?, anchor?}]}]}], source: "ai" or "structure", language?}` | SHA-256 of the file's absolute path | `XRayContent.save` (`XRayContent.swift`) |
| `~/Library/Caches/MarkView/pull-requests/<12 of hash(root)>/PR-<n>-<head10>/<path>` and `…/base-<sha10>/<path>` | Raw file text from `git show` | Commit and path | `prFileURL` (`ArchitectureStore.swift`) |
| `<project>/docs/research/RES-nnn-<slug>.md` | Markdown with front matter (`type: research, id, title, question, created, author, provenance`) | Next number | `saveSearchAnswer` (`ArchitectureStore.swift`); as `type: research` files they also get New Research's Continue / deepen and comments (feature-workflow §5.9) |

### 6.4 Settings and client storage

| Key | Store | Meaning |
|---|---|---|
| `ai.customFilters` | UserDefaults (JSON `[Filter]`) | User AI filters, shared across projects (`ImportanceRater.swift`) |
| `settings.xray.<tool>Model` | UserDefaults | X-Ray model. Defaults: `sonnet` for claude, `gpt-5.6-luna` for codex; empty means the general model (`AIAssistants.swift`) |
| `settings.ai.backend` | UserDefaults | Active CLI tool (`AIAssistants.swift`) |
| `actions.outputLanguage` | UserDefaults | AI output language. It feeds `graphLanguage` and `reasonLanguage` (`OutputLanguage.swift`, `ArchitectureStore.swift`) |
| `markview-xray-details-hidden` | WKWebView `localStorage` | Whether the details panel is hidden (`markview-architecture-*.js`) |
| `markview-xray-details-width` | `localStorage` via `MVPanels.resizable` | Width of the details panel |

The temporary ⚡ filter (`CodeAndXRayCoordinator.temporaryFilter`, one per window), `searchSymbols`,
`searchAnswers`, `edgeNotes`, `prExplanations` and live streams are memory-only.

---

## 7. Concurrency and threading

- **`ArchitectureStore`** is `@MainActor`, and so are all its mutations. Work runs in
  unstructured `Task { }` blocks that inherit the main actor. Heavy work goes to
  `Task.detached`:
  - `scanner.run()`
  - digest and clustering
  - `configExcerpts`
  - outline loading and local outlining
  - keyword scoring
  - `symbolHints`
  - `linkEvidence`
  - PR source listing, diff and fetch
  - `XRaySearch.places`
- **Scanner parallelism.** `DispatchQueue.concurrentPerform` over documents
  (`ArchitectureScanner.swift`) and over complexity writes into
  `withUnsafeMutableBufferPointer` slots, one index per iteration. Progress uses the locked
  `ProgressCounter`. `onProgress` hops to main with `Task { @MainActor }`
  (`ArchitectureStore.swift`).
- **Parallel AI calls.**
  - Naming: a `withThrowingTaskGroup` whose child tasks are `@MainActor`. Each awaits
    `CLICompletion.run`, so the CLIs run in parallel.
  - File outlining: explicit requests for different files run in independent tasks;
    automatic outlines are local and need no assistant calls.
  - CLI activity callbacks arrive on the reader queue and are re-dispatched with
    `Task { @MainActor }`.
- **Coalescing.** Streamed text bumps `revision` at most every 300 ms (edges, chat,
  findings). Streamed JSON is re-parsed at most every 700 ms (search, ratings). `progress`
  is throttled to 250 ms in `EditorView` (`EditorView.swift`). **`revision` is not
  throttled.** Every bump re-encodes the whole payload.
- **Guards.**
  - `busy` serializes `scan`, `analyze` and `reviewPR`/`reviewAgain`. A call made while
    busy returns silently.
  - Per-item sets block duplicate requests: `describing`, `outlining`, `rating`,
    `prExplaining`.
- (`IncrementalCompiler` and `DependencyGraphScheduler` ran synchronously in the block-delta path in 2.17.0; both are deleted, and the
  block delta is a task chain on the `SemanticDatabase` actor.)

**Main-thread hazards.** These are verified in code, and they conflict with the rules in
`CLAUDE.md`:

1. `prFileURL` runs `git show` through `runTool`, which calls `waitUntilExit()`,
   synchronously on the main actor from the `openFile` handler
   (`ArchitectureStore.swift`, `WorkspaceManager.swift`).
2. `rateImportance` reads whole document files with `String(contentsOf:)` on main while it
   builds the items (`ArchitectureStore.swift`).
3. `prFileNotes` runs `lineMap`, an LCS table of up to 8,000,000 cells, on main each time
   `codeNotesJSON` is built for a changed file (`ArchitectureStore.swift`,
   `WorkspaceManager.swift`).
4. `commit` calls `saveArchitecture` synchronously on main. That is a full delete and
   reinsert of every node, edge and metric, on every commit: rating, override, search,
   and each analysis step (`ArchitectureStore.swift`).
5. `payloadJSON` encodes the whole snapshot, plus up to 20,000 content nodes and
   `withChangeNotes`, on main for every `revision` bump. The resulting string goes through
   `evaluateJavaScript` (`EditorView.swift`).
6. `GraphCreatorSheet.availableFiles()` walks the whole workspace on main. It is called in
   `body` and up to three times in `onAppear` (`GraphCreatorSheet.swift`). `generate()` reads the chosen files on main.
7. `ModuleExplorerView.body` queries `db.getUsageStats()` on every render
   (`ModuleExplorerView.swift`).

---

## 8. Error handling and edge cases

- **Errors reach the user through `error`**, which the web toolbar shows in red
  (`markview-architecture-*.js`). The strings include "Could not save the
  architecture", "Analysis failed", "<filter> rating failed", "Search failed", "Review
  failed" and "Could not load the pull request. Check that GitHub CLI (gh) is installed and
  signed in." `CancellationError` is swallowed everywhere.
- **Library load failure.** "Architecture view failed to load" is shown, and `libs` is
  reset so the next call retries.
- **No git.** `listFiles` falls back to walking the directory. Hidden folders are skipped
  except `.github` (`ArchitectureScanner.swift`). History, co-change and PR
  sources are then empty (`listPRSources` returns `[]` outside a work tree).
- **Large or generated files.**
  - Only the first 512 KB of a file is read (`maxParseBytes`).
  - Files larger than that, and names containing `.min.`, `.bundle.` or `.bundled.`, are
    left out of the graph.
  - Makefiles and Procfiles are excluded from the graph.
- **Commit weighting.** `git log` is capped at 20,000 commits for metrics and 3000 for
  co-change. Commits touching more than 25 files add no co-change (`XRayCluster.swift`).
- **Prompt determinism.** Units are capped at 360 and every sort breaks ties by path, so
  the same project yields the same prompt and a cache hit (`XRayDigest.swift`).
- **Validating AI output.**
  - Deployment parents and edges must reference returned ids. `runs` must reference known
    modules (`ArchitectureStore.swift`).
  - Cluster `mergeInto` must be a listed id. Subsystem members must be known and appear
    only once.
  - Importance levels must belong to the enum.
  - Search places must lie inside root, and their lines are clamped
    (`XRaySearch.swift`).
  - Outline lines are clamped (`XRayContent.swift`).
  - PR change lines are clamped to at least 1. Part names must be known
    (`ArchitectureStore.swift`).
- **The LCS gives up** when the table would exceed 8 million cells. The file is then
  treated as unmapped.
- **Stuck regrouping** is detected by the share of unassigned files (`needsRegrouping`).
- **A PR that cannot be fetched** (offline, no access) falls back to `gh pr diff`. The
  viewer then shows local files. Line comments need a fetched head commit,
  otherwise: "Only a pull request fetched from GitHub can get line comments.".
- **Paths from the web view.**
  - `openFile` rejects paths outside the X-Ray root (`WorkspaceManager.swift`).
  - `prFileURL` rejects `..` (`ArchitectureStore.swift`).
  - `openURL` accepts only `https://github.com` (`WorkspaceManager.swift`).
  - `prAction` checks `op` and `method` against an allowlist.
- **Saved answers** use `.withoutOverwriting`, so an existing file is never replaced
  (`ArchitectureStore.swift`).
- **Canvas parse errors** show the raw JSON with an error banner (`markview-canvas.js`).

---

## 9. Extension points and recipes

### Support a new language in the scanner

1. Make sure `FileType.codeLanguage(for:)` returns an id for the extension, and that the id
   is not in `nonGraphLanguages` (`ArchitectureScanner.swift`).
2. **Links.** In the Core package, add the language to `SourceImports` (a reader that returns `SourceImport` values) or, for a
   language whose files are tied by type names, to `SourceTypeNames`. The X-Ray, the Audit and the Code Organism read it at once.
3. **Declared dependencies.** Add the manifest name to `manifestNames` and a
   parser branch to `declaredDependencies`. Without this, package imports
   produce no `x:` nodes.
4. **Complexity.** Add a function regex to `functionPatterns`, with group 1 as
   the name. Indentation-based languages must be added to `indentBased`.
5. **Tests.** Extend `isTestPath` and `testedStem` for new naming conventions.
6. **X-Ray prompts and contents.** Add a declaration regex to
   `XRayDigest.declarationPatterns` (`XRayDigest.swift`) and to
   `XRayContent.codePatterns`, mapping keywords in `group(ofKeyword:)`
   (`XRayContent.swift`).

### Add a metric overlay

1. Compute the per-file value in `computeMetrics` and add a field to `FileMetrics`. It is
   stored as JSON, so no schema change is needed.
2. In JS, add a branch to `overlayInfo`, `overlayValue`, `overlayFlag` and `scales`, plus a
   report scorer in `renderReport` (`markview-architecture-*.js`).
3. Add an `<option>` to `#arch-overlay` in `index.html`.

### Add an X-Ray AI pass

Use `xrayCall`: you get the cached answer, the X-Ray model, low effort and progress
tracking. Keep the prompt deterministic (sorted input), or the cache will never hit. Send
results through the snapshot or a published dictionary included in `payloadJSON`, and bump
`revision`. For streamed output, coalesce the bumps the way `explainEdge` does
(`ArchitectureStore.swift`).

### Add a bridge action

1. Post it from JS with `post('<action>', {...})`.
2. Add a `case` to `CodeAndXRayCoordinator.handleArchitectureAction` and validate the payload
   there.
3. Implement the method on `ArchitectureStore`.

The `arch` routing in `WebViewBridge` needs no change.

### Add a view

1. Produce an `ArchView` with a unique id prefix and insert it into `snapshot.views`.
   `saveArchitecture` stores views generically.
2. Add the order to `loadArchitecture` if it matters.
3. Add a `[data-arch-view]` button in `index.html` and labels in `renderCrumbs` and
   `renderEmpty`.
4. Decide whether it belongs in `codeViews` (`markview-architecture-*.js`).

---

## 10. Risks, tech debt, oddities

1. **Main-thread blocking.** See the list in §7, especially `git show` with
   `waitUntilExit` (`ArchitectureStore.swift`) and the full DB rewrite on every
   commit.
2. **`reset()` leaves the scan, the analysis and `busy` alone**
   (`ArchitectureStore.swift`). If you switch workspaces mid-scan:
   - The old scan's `Task` still commits its result into the reused `architecture` store,
     and saves it with the captured old `db`.
   - `busy` stays true, so the new project's `scan` is refused silently.

   `analysisTask` is not cancelled on reset either.
3. **Folder X-Rays write into the folder.** `persistenceFile` and `cacheDirectory` point at
   the project `.dde` (`WorkspaceManager.swift`). But `XRayContent.save` uses the
   X-Ray root, which for a folder X-Ray is the folder itself (`XRayContent.swift`,
   `ArchitectureStore.swift`). The result is `<folder>/.dde/cache/xray-content/`.
   This contradicts the comment at `ArchitectureStore.swift`.
4. **The outline cache key is the absolute path** (`XRayContent.swift`), so moving
   or renaming the project throws away every outline.
5. **Root-level files get no `signature`** (`ArchitectureScanner.swift` compared
   with). Effects:
   - `nodes[0].signature` ignores them, so `logicalSignature` does not change when only
     root files change.
   - Their descriptions never count as stale.
6. **Stuck edge explanation.** `explainEdge` for PR-only nodes (new files the JS adds in
   `buildPRView`) finds no node and returns without writing a note
   (`ArchitectureStore.swift`). The panel then shows "The AI is reading the code
   behind this link…" forever (`markview-architecture-*.js`).
7. **Role colours.** Logical components get `role = layer` (`ArchitectureStore.swift`),
   but `roleColor` in JS has no key for `presentation`, `application`, `infrastructure` or
   `platform` (`markview-architecture-*.js`, compare `ArchitectureStore.swift`).
   Components in those layers stay uncoloured.
8. **Dead code.** `roles` (`ArchitectureStore.swift`) and `tagVocabulary`
   are unused. Nothing sets the Modules-node `role` any more; it only survives from older
   snapshots.
9. **`IncrementalCompiler` and `DependencyGraphScheduler` were mostly vestigial (2.17.0).** Fixed: both types are deleted, and
   the document-id collision they caused (`compileDelta` used the bare file name) is gone with them. One producer of the old scheme
   remains: `ProjectContext.indexSingleFile` still uses `fileURL.lastPathComponent` as the document id of a single-file workspace.
10. **`ModuleExplorerView` is misnamed.** It is the Terminal tab
    (`ModuleExplorerView.swift`).
11. **`GraphCreatorSheet`** is only a prompt builder. It recomputes `availableFiles()` many
    times per render, uses only `.md` files, and silently truncates the source to
    15,000 characters.
12. **Canvas HTML injection.**
    - Text nodes render through the shared `md` instance with `html: true`
      (`markview-canvas.js`, `markview-state.js`). No sanitizer is bundled.
    - `n.color` and `e.color` go unescaped into a `style` attribute through string
      concatenation (`markview-canvas.js`, and the edge equivalent in `renderCanvasProps`).

    A crafted `.canvas` file can inject markup into the web view that owns the Swift bridge.
13. **The code prompt contains long runs of spaces.** `XRayContent.codeSystemPrompt` has
    lines joined without `\` continuations (`XRayContent.swift`). That is harmless, but
    it changes the cache keys if the string is ever fixed.
14. **Unbounded session dictionaries.** `searchSymbols`, `searchAnswers`,
    `searchSummaries`, `edgeNotes` and `prExplanations` are never pruned
    (`ArchitectureStore.swift`).
15. **`deleteFilter` misses folder X-Rays.** It forgets ratings only in the project X-Ray
    and never calls `filtersChanged()` on folder stores (`WorkspaceManager.swift`).
    Compare `setTemporaryFilter` at.
16. **Content sent to external AI CLIs.** This includes:
    - deployment config files, up to 40,000 characters (Dockerfiles, workflows,
      `.xcconfig`, `.tf`, `Info.plist`),
    - untracked files in local PR diffs (up to 200 files of 512 KB),
    - documents or code, up to 2500 lines, only for explicitly requested deep outlines.

    These can hold secrets that `.gitignore` does not exclude. There is no redaction.
17. **One huge file (2.17.0).** `ArchitectureStore.swift` was 3136 lines and mixed the X-Ray with the whole PR review product.
    Done: the review moved to `ChangeReviewStore` (956 lines), and `ArchitectureStore.swift` is 1889 lines now.
18. **Performance of `withContents`** (`ArchitectureStore.swift`). Every payload
    rebuilds up to 20,000 content nodes and re-sorts the files.

---

## Glossary

- **X-Ray.** The Architecture tab. The **details panel** (users say "explanations") is the
  right-hand panel rendered by `renderDetails`.
- **Structure view.** The `modules` view: folders, files and import edges.
- **Logical view.** Subsystems (`s-*`) contain components (`c-*`), which contain files.
  It is derived by `applyLogical`.
- **Unit.** A folder chosen by `XRayDigest.plan` as the atom for clustering and prompts.
- **Cluster.** A Louvain community of code units, divided again while it is too large to be one part of the system; folders of one
  name in different layers (`Models/QA`, `Views/QA`) are tied. All documents are one cluster and all tests another. The assistant
  names it and may divide it. It becomes a component. A **group** is the
  coarser community and becomes a provisional subsystem.
- **Draft (`logicalDraft`).** The grouping shown before the AI has named anything.
- **Override.** A user's choice of component for a path. It beats the AI's assignment.
- **Signature.** A hash of file sizes and mtimes. It marks descriptions and ratings as
  stale.
- **Outline or contents.** The collections, groups and items of a file (`XRayContent`).
- **AI filter.** A criterion with levels. Importance is built in; user filters are stored
  in UserDefaults.
- **⚡ search or temporary filter.** A one-off `tmp-*` filter answered by a read-only AI
  agent. Its answer can be saved to `docs/research`.
- **Provisional rating.** A keyword-only rating that the AI has not confirmed yet. It is
  drawn dashed.
- **PR overlay and PR X-Ray.** A change (`local` or `gh:<n>`) drawn over the X-Ray, or as
  its own tab, with review, analysis and chat.
- **Edge lifting.** Drawing each file-level edge between the nearest *drawn* ancestors.
- **Answer cache.** `.dde/cache/xray/<hash>.json`, keyed by the complete AI request.
