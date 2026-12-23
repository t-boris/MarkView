package cockpit

import (
	"context"
	"sync/atomic"
	"testing"
	"time"

	"go.temporal.io/sdk/activity"
	"go.temporal.io/sdk/testsuite"
	"go.temporal.io/sdk/workflow"
)

func TestRunStartedBeforeTheChangeStillPausesOnAFailedStep(t *testing.T) {
	var suite testsuite.WorkflowTestSuite
	env := suite.NewTestWorkflowEnvironment()
	env.OnGetVersion(nonPrerequisiteFailureContinues, workflow.DefaultVersion, 1).Return(workflow.DefaultVersion)
	var calls atomic.Int32
	env.RegisterActivityWithOptions(func(_ context.Context, _ StepTask) (Result, error) {
		if calls.Add(1) == 1 {
			return Result{Passed: false, Detail: "Temporary error", NeededInput: "Confirm retry"}, nil
		}
		return Result{Passed: true, Detail: "Fixed"}, nil
	}, activity.RegisterOptions{Name: "cockpit.run-step"})

	plan := Plan{Fingerprint: "fp-old", Steps: []Step{
		{ID: "work", Title: "Work", Agent: "Codex", Assignment: "Do work", CompletionCondition: "Done", Prerequisite: false},
	}}
	env.RegisterDelayedCallback(func() { env.SignalWorkflow("approve", Start{Fingerprint: "fp-old", Step: 0}) }, time.Second)
	env.RegisterDelayedCallback(func() {
		var paused State
		if value, err := env.QueryWorkflow("state"); err != nil || value.Get(&paused) != nil || paused.Status != "paused" || paused.NeededInput != "Confirm retry" {
			t.Errorf("a run of the earlier version pauses on the failed step: %+v %v", paused, err)
		}
		env.SignalWorkflow("control", "retry")
	}, 2*time.Second)

	env.ExecuteWorkflow(Execute, plan)
	if err := env.GetWorkflowError(); err != nil {
		t.Fatal(err)
	}
	var state State
	if err := env.GetWorkflowResult(&state); err != nil {
		t.Fatal(err)
	}
	if state.Status != "finished" || calls.Load() != 2 {
		t.Fatalf("the retried step of an earlier run must pass: %+v, calls %d", state, calls.Load())
	}
}

func TestRunStartedBeforeAutonomousRecoveryV2KeepsLegacyBehavior(t *testing.T) {
	var sequence []string
	var retried atomic.Bool
	remedyFailed := Result{
		Passed:                 false,
		Detail:                 "First remedy failed",
		NeededInput:            "Fix manually",
		NextRecoveryAssignment: "Second remedy",
	}
	unavailable := Result{Passed: false, Detail: "Prerequisite unavailable"}
	step := failingUntil(&retried, "pre", unavailable, Result{Passed: true, Detail: "Passed"})
	env := newStepEnv(loggedSteps(&sequence, always(remedyFailed), step))
	env.OnGetVersion(autonomousRecoveryV2, workflow.DefaultVersion, 1).Return(workflow.DefaultVersion)

	check := codexStep("pre", "Check prereq", "Check", "Ok")
	plan := planOf("fp-legacy-v1", recoverable(check, "First remedy", 2), codexStep("dep", "Dependent", "Work", "Done"))
	var paused State
	env.RegisterDelayedCallback(func() {
		readState(t, env, &paused)
		retried.Store(true)
		env.SignalWorkflow("control", "retry")
	}, 2*time.Second)

	state := runApproved(t, env, plan)
	// A legacy run pauses on the failed recovery instead of trying NextRecoveryAssignment.
	requireSequence(t, sequence, []string{"step:pre", "recover:1:First remedy", "step:pre", "step:dep"})
	requirePaused(t, paused, 1, "Fix manually")
	if state.Status != "finished" {
		t.Fatalf("expected finished state after retry, got %+v", state)
	}
}

func legacyRecovery(t *testing.T) func(StepTask) Result {
	return func(task StepTask) Result {
		if task.RecoveryReadOnly {
			t.Errorf("legacy version must not set RecoveryReadOnly")
		}
		return Result{Passed: true, Detail: "Legacy recovery succeeded"}
	}
}

// blipThenMissingCriterion fails the prerequisite once, and always misses a criterion at the final verification.
func blipThenMissingCriterion() func(StepTask) Result {
	blip := Result{Passed: false, Detail: "Transient auth blip", FailureCause: "authentication_required", PauseForOwner: true}
	prereq := stepFailures("pre", Result{Passed: true, Detail: "Prerequisite ok"}, blip)
	missing := Result{
		Passed:                 false,
		Detail:                 "Missing final criterion",
		NextRecoveryAssignment: "Collect read-only evidence",
		NextRecoveryReadOnly:   true,
		PauseForOwner:          true,
	}
	return func(task StepTask) Result {
		if task.Step.ID == "pre" {
			return prereq(task)
		}
		return missing
	}
}

func requireLegacyFinalContinuation(t *testing.T, state State) {
	t.Helper()
	requireEnded(t, state, "finished", 4)
	if state.Results[3].Result.Passed || !state.Results[3].Result.ContinuedAfterFailure {
		t.Fatalf("legacy non-prerequisite final step must record ContinuedAfterFailure and finish: %+v", state)
	}
}

func TestRunStartedBeforeFinalVerificationContinuationKeepsLegacyBehavior(t *testing.T) {
	var sequence []string
	env := newStepEnv(loggedSteps(&sequence, legacyRecovery(t), blipThenMissingCriterion()))
	env.OnGetVersion(finalVerificationContinuationV1, workflow.DefaultVersion, 1).Return(workflow.DefaultVersion)

	check := codexStep("pre", "Check prereq", "Check", "Ok")
	plan := planOf("fp-legacy-final", recoverable(check, "Legacy remedy", 2),
		codexStep("verify", "Final verification", "Verify", "All criteria met"))

	state := runApproved(t, env, plan)
	// The legacy run keeps the behavior from before finalVerificationContinuationV1.
	requireSequence(t, sequence, []string{"step:pre", "recover:1:Legacy remedy", "step:pre", "step:verify"})
	requireLegacyFinalContinuation(t, state)
}
