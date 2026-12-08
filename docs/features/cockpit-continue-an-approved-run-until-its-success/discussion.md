# Discussion — Cockpit: continue an approved run until its success criteria are verified

### AI updated the requirements · 2026-12-07

DEC-038 written into REQ-001.

### AI updated the requirements · 2026-12-07

DEC-039 written into REQ-001.

### Antigravity · 2026-12-08

Implemented all five plan items (I-1 through I-5) on branch `feat/cockpit-continue-an-approved-run-until-its-success` in accordance with REQ-001, DEC-038, and DEC-039:
- I-1: Fresh-evidence selection across all untried preauthorized fallback remedies (`CockpitRecoveryPlanner`, `workflow.go` `triedRemedies`).
- I-2: Typed `failureCause` on `markview_cockpit_complete_step` (`CockpitFailureCause`), negation- and clause-aware external-auth classification, and `pauseForOwner` halting static recovery on real authentication challenges.
- I-3: Strictly read-only final verification (`CockpitStepPolicy.readOnly`, `CockpitStepAudit`, `CockpitAgentAttempt`) and post-final-verification continuation (`CockpitCompletionVerifier.planPostVerification`, Temporal `finalVerificationContinuationV1`) supporting read-only fresh evidence gathering and already-authorized repair paths (such as CI recovery) followed by rechecking in the same run.
- I-4: New post-verification write gate (`CockpitPendingWriteApproval`, `approvePendingWriteAndResume`, `revisedPlanForApprovedWrite`, `CockpitPauseHandoffCard`) resuming the same run ID with history, completed steps, and evidence preserved.
- I-5: Reliability metrics (`CockpitReliabilityMetrics`, `CockpitReliabilityComparison`) evaluating verified unattended completions and pauses resolved by retry alone against equivalent baseline scenarios.
Verified with Go workflow tests (35/35), `MarkViewCoreTests` (159/159), pure suites (10/10), `architecture-lint` (0 violations), `swiftlint-ratchet` (49/49), Cockpit hosted unit/policy tests, and packaged Temporal runtime integration tests (3/3).
