# Discussion — PR X-Ray: show which user workflows a change affects and what to test

### AI updated the requirements · 2026-12-07

DEC-001 written into REQ-001.

### AI updated the requirements · 2026-12-07

DEC-002 written into REQ-001.

### AI updated the requirements · 2026-12-07

DEC-003 written into REQ-001.

### Antigravity · 2026-12-08

Implemented all 5 plan items (I-1 through I-5) on branch feat/pr-xray-workflow-impact:
- I-1: Unified two-sided diff parser, deterministic Myers range mapper, revision verification, direct hits, stale evidence, and incomplete coverage (PRWorkflowDirectAnalyzer, PRWorkflowImpactRunner).
- I-2: Multi-language comment/string-aware static symbol index and BFS call/reference tracer rejecting file-level-only dependencies (StaticSymbolIndex, StaticSymbolExtractor, StaticDependencyTracer, StaticTargetResolver).
- I-3: Project-persisted workflow-step-to-QA-scenario links at .markview/qa/workflow-links.json via SchemaVersionedStore + Process Explorer step inspector UI (WorkflowQALinkStore, ProcessGraphStore, markview-process-panel.js).
- I-4 & I-5: PR X-Ray workflow impact panel with separate direct/indirect hit sections, full static chains, supporting diff links, stale badges, incomplete coverage, complete-only empty state, and distinct linked/noLink/deleted QA states with direct openQAScenario navigation (markview-architecture-details.js, ToolTabsRouter.openQAScenario).
Verified with 203 MarkViewCoreTests, PRWorkflowImpactHostTests (real git repo + simulated restart + shipping WKWebView), XRayContentHostTests, ProcessGraphHostTests, XRayOwnershipHostTests, pure suites (10/10), architecture-lint, SwiftLint ratchet, and 0 compiler warnings.
