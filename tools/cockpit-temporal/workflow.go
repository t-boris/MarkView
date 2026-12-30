package cockpit

import (
	"strings"
	"time"

	"go.temporal.io/sdk/temporal"
	"go.temporal.io/sdk/workflow"
)

// nonPrerequisiteFailureContinues is the change id of the rule that only a failed prerequisite pauses the run.
const nonPrerequisiteFailureContinues = "non-prerequisite-failure-continues"

// parallelStepGroups is the change id of the rule that the members of a step group run at the same time.
const parallelStepGroups = "parallel-step-groups"

// autonomousRecoveryV2 is the change id of the rule that failed prerequisite recovery may try distinct authorized remedies within bounds.
const autonomousRecoveryV2 = "autonomous-recovery-v2"

// finalVerificationContinuationV1 is the change id of the rule that failed final verification may run bounded continuation or pause for owner approval, and that tried remedies are never repeated.
const finalVerificationContinuationV1 = "final-verification-continuation-v1"

// laterRevisionAfterFailureV1 is the change id of the rule that a revision accepted while a step ran, and starting after that
// step, never skips it when it fails: the revision is withdrawn and the failure is handled first.
const laterRevisionAfterFailureV1 = "later-revision-after-failure-v1"

// changeRules says which of the later rules apply to this run; a run keeps the rules its history was written with.
type changeRules struct {
	failureGatesOnlyPrerequisites         bool
	runsGroups                            bool
	supportsMultiRemedyRecovery           bool
	supportsFinalVerificationContinuation bool
	withdrawsLaterRevision                bool
}

// readChangeRules asks for the versions in a fixed order: the order is part of the recorded history.
func readChangeRules(ctx workflow.Context) changeRules {
	applies := func(changeID string) bool {
		return workflow.GetVersion(ctx, changeID, workflow.DefaultVersion, 1) == 1
	}
	var rules changeRules
	// A failed step that is not a prerequisite is recorded and the run goes on (BUG-130). A run started before this change keeps
	// pausing on every failed step, so that its history replays as it was written.
	rules.failureGatesOnlyPrerequisites = applies(nonPrerequisiteFailureContinues)
	// The members of a group start together (cockpit-runs-independent-plan-steps-side-by-side). A run started before this change
	// runs every step on its own, so that its history replays as it was written.
	rules.runsGroups = applies(parallelStepGroups)
	// A failed prerequisite recovery may try distinct authorized remedies within bounds (reliable-unattended-co-pilot-runs).
	// A run started before this change keeps the single-assignment recovery path so that its history replays as it was written.
	rules.supportsMultiRemedyRecovery = applies(autonomousRecoveryV2)
	// Failed final verification may run bounded continuation or pause for owner input, and remedies already tried are never repeated.
	// A run started before this change keeps the earlier behavior so that its history replays as it was written.
	rules.supportsFinalVerificationContinuation = applies(finalVerificationContinuationV1)
	// A revision accepted while a step ran covers the steps after it (cockpit-runs-to-the-end-the-supervisor-decides). When that
	// step fails, the revision is withdrawn so that the failure is recovered or decided, not skipped. A run started before this
	// change keeps applying it, so that its history replays as it was written.
	rules.withdrawsLaterRevision = applies(laterRevisionAfterFailureV1)
	return rules
}

// planRun is the progress of one workflow execution through its plan.
type planRun struct {
	ctx       workflow.Context
	plan      Plan
	state     State
	rules     changeRules
	starts    workflow.ReceiveChannel
	controls  workflow.ReceiveChannel
	revisions workflow.ReceiveChannel
	// pending is an accepted revision that waits for a step boundary.
	pending            *Revision
	failedPrerequisite bool
	recovery           recoveryProgress
	// The members of the group at Current that passed in its current pass: a retry runs only the others. Nil outside a group.
	groupPassed map[string]bool
}

// Execute coordinates separate host activities in order. Activities are never retried by Temporal:
// a lost worker may have made changes, and an automatic replay could repeat them.
func Execute(ctx workflow.Context, plan Plan) (State, error) {
	run := &planRun{ctx: ctx, plan: plan, state: State{Status: "awaiting-approval", Current: -1, Fingerprint: plan.Fingerprint, Results: append([]Entry{}, plan.InitialResults...)}}
	if err := validatePlan(plan); err != nil {
		return run.state, err
	}
	if err := workflow.SetQueryHandler(ctx, "state", func() (State, error) { return run.state, nil }); err != nil {
		return run.state, err
	}
	run.rules = readChangeRules(ctx)
	run.starts = workflow.GetSignalChannel(ctx, "approve")
	run.controls = workflow.GetSignalChannel(ctx, "control")
	run.revisions = workflow.GetSignalChannel(ctx, "replan")
	run.awaitApproval()
	if run.state.Status == "stopped" {
		return run.state, nil
	}
	run.ctx = workflow.WithActivityOptions(run.ctx, workflow.ActivityOptions{
		StartToCloseTimeout: 30 * 24 * time.Hour,
		HeartbeatTimeout:    30 * time.Second,
		WaitForCancellation: true,
		RetryPolicy:         &temporal.RetryPolicy{MaximumAttempts: 1},
	})
	run.runSteps()
	return run.state, nil
}

// awaitApproval waits for a start that names the reviewed plan, or for stop.
func (run *planRun) awaitApproval() {
	for run.state.Status == "awaiting-approval" {
		selector := workflow.NewSelector(run.ctx)
		selector.AddReceive(run.starts, func(channel workflow.ReceiveChannel, _ bool) {
			var start Start
			channel.Receive(run.ctx, &start)
			run.approve(start)
		})
		selector.AddReceive(run.controls, func(channel workflow.ReceiveChannel, _ bool) {
			var command string
			channel.Receive(run.ctx, &command)
			if command == "stop" {
				run.state.Status = "stopped"
			}
		})
		selector.Select(run.ctx)
	}
}

func (run *planRun) approve(start Start) {
	if start.Fingerprint != run.plan.Fingerprint || start.Step < 0 || start.Step >= len(run.plan.Steps) {
		return
	}
	run.state.Current = start.Step
	run.state.Status = "running"
	if run.rules.runsGroups && len(start.Kept) > 0 {
		run.groupPassed = keptMembers(run.plan.Steps[start.Step:groupEnd(run.plan.Steps, start.Step)], start.Kept)
	}
}

// keptMembers marks as passed the members of the starting group that the start names as kept.
func keptMembers(members []Step, kept []string) map[string]bool {
	passed := map[string]bool{}
	for _, step := range members {
		for _, id := range kept {
			if id == step.ID {
				passed[id] = true
			}
		}
	}
	return passed
}

// runSteps runs the plan from the current step until it is finished or the run is stopped.
func (run *planRun) runSteps() {
	for run.state.Current < len(run.plan.Steps) {
		run.applyBoundaryCommands()
		if run.state.Status == "stopped" {
			return
		}
		var ended bool
		if end := groupEnd(run.plan.Steps, run.state.Current); run.rules.runsGroups && end-run.state.Current > 1 {
			ended = run.runGroupStage(end)
		} else {
			ended = run.runSingleStage()
		}
		if ended {
			return
		}
	}
	run.state.Status = "finished"
	run.state.Current = -1
}

// applyBoundaryCommands applies the waiting commands and holds a paused run; commands are applied only at a step boundary.
func (run *planRun) applyBoundaryCommands() {
	var command string
	for run.controls.ReceiveAsync(&command) {
		if command == "stop" {
			run.state.Status = "stopped"
			return
		}
		if command == "pause" {
			run.state.Status = "paused"
			run.state.Reason = "Paused by user"
		}
	}
	run.holdWhilePaused(func(command string) {
		if command == "stop" {
			run.state.Status = "stopped"
		}
		if command == "resume" {
			run.state.Status = "running"
			run.state.Reason = ""
		}
	})
}

// holdWhilePaused hands each command to apply until the run is no longer paused or an approved revision arrives.
func (run *planRun) holdWhilePaused(apply func(command string)) {
	for run.state.Status == "paused" {
		if run.pending != nil {
			run.applyRevision()
			break
		}
		selector := workflow.NewSelector(run.ctx)
		selector.AddReceive(run.controls, func(channel workflow.ReceiveChannel, _ bool) {
			var command string
			channel.Receive(run.ctx, &command)
			apply(command)
		})
		selector.AddReceive(run.revisions, run.receiveRevision)
		selector.Select(run.ctx)
	}
}

// waitAfterFailure holds the run paused on a failed step until the person retries, stops, leaves the last step to the owner
// (finish) or an approved revision arrives; it reports whether the run has ended.
func (run *planRun) waitAfterFailure(reason string, needed string) bool {
	run.state.Status = "paused"
	run.state.Reason = reason
	run.state.NeededInput = needed
	run.holdWhilePaused(func(command string) {
		if command == "stop" {
			run.state.Status = "stopped"
		}
		if command == "retry" {
			run.state.Status = "running"
			run.state.Reason = ""
			run.resetFailure()
		}
		// finish leaves the failed last step to the owner: nothing is left to run, so the run ends as finished, with the
		// step's failure in its results. A failed step that another one follows is not left this way: a revision takes it
		// out of the plan and the run goes on (BUG-196).
		if command == "finish" && run.state.Current == len(run.plan.Steps)-1 {
			run.state.Status = "finished"
			run.state.Current = -1
		}
	})
	return run.state.Status == "stopped" || run.state.Status == "finished"
}

// resetFailure forgets the failed step: what it needs and the recovery attempts and remedies spent on it.
func (run *planRun) resetFailure() {
	run.state.NeededInput = ""
	run.state.RecoveryAttempts = 0
	run.failedPrerequisite = false
	run.recovery = recoveryProgress{}
}

func (run *planRun) receiveRevision(channel workflow.ReceiveChannel, _ bool) {
	var revision Revision
	channel.Receive(run.ctx, &revision)
	run.acceptRevision(revision)
}

// drainRevisions accepts the revisions already waiting, decoding each into buffer.
func (run *planRun) drainRevisions(buffer *Revision) {
	for run.revisions.ReceiveAsync(buffer) {
		run.acceptRevision(*buffer)
	}
}

func (run *planRun) acceptRevision(revision Revision) {
	if !run.isApplicable(revision) {
		return
	}
	if run.failedPrerequisite && revisionBypassesPrerequisite(revision, run.state.Results) {
		return
	}
	run.pending = &revision
	run.state.PendingFingerprint = revision.Plan.Fingerprint
}

// isApplicable reports whether the revision replaces the current plan with a different, valid one.
func (run *planRun) isApplicable(revision Revision) bool {
	return revision.ExpectedFingerprint == run.plan.Fingerprint && revision.Plan.Fingerprint != run.plan.Fingerprint &&
		validatePlan(revision.Plan) == nil && revision.Step >= 0 && revision.Step < len(revision.Plan.Steps)
}

func (run *planRun) applyRevision() {
	run.plan = run.pending.Plan
	run.state.Current = run.pending.Step
	run.state.Fingerprint = run.plan.Fingerprint
	run.state.PendingFingerprint = ""
	run.state.Status = "running"
	run.state.Reason = ""
	run.resetFailure()
	run.groupPassed = nil
	run.pending = nil
}

func (run *planRun) withdrawRevision() {
	run.pending = nil
	run.state.PendingFingerprint = ""
}

// withdrawBypassingRevision drops a pending revision that would skip an unpassed prerequisite.
func (run *planRun) withdrawBypassingRevision() {
	if run.pending != nil && revisionBypassesPrerequisite(*run.pending, run.state.Results) {
		run.withdrawRevision()
	}
}

// runSingleStage runs the current step on its own and moves the run on; it reports whether the run has ended.
func (run *planRun) runSingleStage() bool {
	run.groupPassed = nil
	step := run.plan.Steps[run.state.Current]
	failed := failedStep{step: step, isFinal: run.state.Current == len(run.plan.Steps)-1}
	task := run.stepTask(step, append([]Entry{}, run.state.Results...))
	task.IsFinalStep = failed.isFinal
	task.ContinuesAfterFailure = run.continuesAfterFailure(step)
	result, interruption, err := run.runActivity(task)
	if run.endIfInterrupted(interruption, err, "The agent was interrupted; detached background processes may still be running.") {
		return true
	}
	result.ContinuedAfterFailure = run.continuedAfterFailure(step, result, failed.isFinal)
	run.record(step, result)
	run.drainRevisions(&failed.received)
	if !result.Passed && !result.ContinuedAfterFailure {
		failed.result = result
		return run.handleFailedStep(&failed)
	}
	run.resetFailure()
	if run.pending != nil {
		run.applyRevision()
		return false
	}
	run.state.Current++
	return false
}

// stepTask describes a step of the current plan to the host.
func (run *planRun) stepTask(step Step, prior []Entry) StepTask {
	return StepTask{
		Step:            step,
		PlanFingerprint: run.plan.Fingerprint,
		Goal:            run.plan.Goal,
		Controls:        run.plan.Controls,
		SuccessCriteria: run.plan.SuccessCriteria,
		PriorResults:    prior,
	}
}

func (run *planRun) record(step Step, result Result) {
	run.state.Results = append(run.state.Results, Entry{StepID: step.ID, PlanFingerprint: run.plan.Fingerprint, Result: result})
}

func (run *planRun) continuesAfterFailure(step Step) bool {
	return run.rules.failureGatesOnlyPrerequisites && !step.Prerequisite
}

// continuedAfterFailure is the workflow's decision, never the host's answer: only a step that is not a prerequisite lets the
// run go on after failing, unless final verification requires bounded continuation or an explicit owner pause.
func (run *planRun) continuedAfterFailure(step Step, result Result, isFinal bool) bool {
	continues := !result.Passed && run.continuesAfterFailure(step)
	if !run.rules.supportsFinalVerificationContinuation {
		return continues
	}
	needsFinalContinuation := isFinal && !result.Passed && (strings.TrimSpace(result.NextRecoveryAssignment) != "" || result.PauseForOwner)
	explicitOwnerPause := !result.Passed && result.PauseForOwner
	return continues && !needsFinalContinuation && !explicitOwnerPause
}
