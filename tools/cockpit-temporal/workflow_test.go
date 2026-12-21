package cockpit

import (
	"context"
	"errors"
	"fmt"
	"reflect"
	"sync/atomic"
	"testing"
	"time"

	"go.temporal.io/sdk/activity"
	"go.temporal.io/sdk/testsuite"
	"go.temporal.io/sdk/worker"
	"go.temporal.io/sdk/workflow"
)

func TestApprovalAndPrerequisiteRetry(t *testing.T) {
	var suite testsuite.WorkflowTestSuite
	env := suite.NewTestWorkflowEnvironment()
	var calls atomic.Int32
	env.RegisterActivityWithOptions(func(_ context.Context, task StepTask) (Result, error) {
		n := calls.Add(1)
		if n == 3 && (task.PlanFingerprint != "reviewed" || len(task.PriorResults) != 2) {
			t.Error("the next agent did not receive prior results and their plan")
		}
		if task.Step.Prerequisite && n == 1 {
			return Result{Passed: false, Detail: "unavailable"}, nil
		}
		return Result{Passed: true, Detail: "done", Build: "build-1"}, nil
	}, activity.RegisterOptions{Name: "cockpit.run-step"})
	env.RegisterDelayedCallback(func() { env.SignalWorkflow("approve", Start{Fingerprint: "wrong", Step: 0}) }, time.Second)
	env.RegisterDelayedCallback(func() {
		if calls.Load() != 0 {
			t.Error("activity ran without matching approval")
		}
		env.SignalWorkflow("approve", Start{Fingerprint: "reviewed", Step: 0})
	}, 2*time.Second)
	env.RegisterDelayedCallback(func() { env.SignalWorkflow("control", "retry") }, 3*time.Second)
	env.ExecuteWorkflow(Execute, Plan{Fingerprint: "reviewed", Steps: []Step{
		{ID: "pre", Title: "Step", Agent: "Codex", Assignment: "Check", CompletionCondition: "Done", Prerequisite: true},
		{ID: "work", Title: "Step", Agent: "Claude", Assignment: "Do work", CompletionCondition: "Done"},
	}})
	if err := env.GetWorkflowError(); err != nil {
		t.Fatal(err)
	}
	var state State
	if err := env.GetWorkflowResult(&state); err != nil {
		t.Fatal(err)
	}
	if state.Status != "finished" || calls.Load() != 3 || len(state.Results) != 3 || state.Results[0].Result.Passed {
		t.Fatalf("unexpected state: %+v, calls %d", state, calls.Load())
	}
}

func TestInterruptedActivityIsNotRetried(t *testing.T) {
	var suite testsuite.WorkflowTestSuite
	env := suite.NewTestWorkflowEnvironment()
	var calls atomic.Int32
	env.RegisterActivityWithOptions(func(_ context.Context, _ StepTask) (Result, error) {
		calls.Add(1)
		return Result{}, errors.New("connection lost")
	}, activity.RegisterOptions{Name: "cockpit.run-step"})
	env.RegisterDelayedCallback(func() { env.SignalWorkflow("approve", Start{Fingerprint: "x", Step: 0}) }, time.Second)
	env.RegisterDelayedCallback(func() { env.SignalWorkflow("control", "resume") }, 2*time.Second)
	env.RegisterDelayedCallback(func() { env.SignalWorkflow("control", "stop") }, 3*time.Second)
	env.ExecuteWorkflow(Execute, Plan{Fingerprint: "x", Steps: []Step{{ID: "one", Title: "Step", Agent: "Codex", Assignment: "Change", CompletionCondition: "Done"}}})
	if err := env.GetWorkflowError(); err != nil {
		t.Fatal(err)
	}
	var state State
	if err := env.GetWorkflowResult(&state); err != nil {
		t.Fatal(err)
	}
	if calls.Load() != 1 || state.Status != "stopped" {
		t.Fatalf("activity was replayed or did not stop: %+v, calls %d", state, calls.Load())
	}
}

func TestSelectedStepSkipsPrevious(t *testing.T) {
	var suite testsuite.WorkflowTestSuite
	env := suite.NewTestWorkflowEnvironment()
	var called string
	env.RegisterActivityWithOptions(func(_ context.Context, task StepTask) (Result, error) {
		called = task.Step.ID
		return Result{Passed: true}, nil
	}, activity.RegisterOptions{Name: "cockpit.run-step"})
	env.RegisterDelayedCallback(func() { env.SignalWorkflow("approve", Start{Fingerprint: "x", Step: 1}) }, time.Second)
	env.ExecuteWorkflow(Execute, Plan{Fingerprint: "x", Steps: []Step{
		{ID: "pre", Title: "Step", Agent: "Codex", Assignment: "Check", CompletionCondition: "Done", Prerequisite: true},
		{ID: "work", Title: "Step", Agent: "Codex", Assignment: "Work", CompletionCondition: "Done"},
	}})
	if err := env.GetWorkflowError(); err != nil {
		t.Fatal(err)
	}
	if called != "work" {
		t.Fatalf("wrong step: %s", called)
	}
}

func TestStopBeforeApproval(t *testing.T) {
	var suite testsuite.WorkflowTestSuite
	env := suite.NewTestWorkflowEnvironment()
	env.RegisterDelayedCallback(func() { env.SignalWorkflow("control", "stop") }, time.Second)
	env.ExecuteWorkflow(Execute, Plan{Fingerprint: "x", Steps: []Step{{ID: "one", Title: "Step", Agent: "Codex", Assignment: "Work", CompletionCondition: "Done"}}})
	if err := env.GetWorkflowError(); err != nil {
		t.Fatal(err)
	}
	var state State
	if err := env.GetWorkflowResult(&state); err != nil {
		t.Fatal(err)
	}
	if state.Status != "stopped" {
		t.Fatalf("unexpected state: %+v", state)
	}
}

func TestPauseInterruptsActiveStep(t *testing.T) {
	var suite testsuite.WorkflowTestSuite
	env := suite.NewTestWorkflowEnvironment()
	env.SetWorkerOptions(worker.Options{MaxHeartbeatThrottleInterval: time.Millisecond})
	var calls, cancelled atomic.Int32
	release := make(chan struct{})
	defer close(release)
	env.SetOnActivityCanceledListener(func(*activity.Info) { cancelled.Add(1) })
	env.RegisterActivityWithOptions(func(ctx context.Context, _ StepTask) (Result, error) {
		calls.Add(1)
		for {
			activity.RecordHeartbeat(ctx, "running")
			select {
			case <-ctx.Done():
				return Result{}, ctx.Err()
			case <-release:
				return Result{}, errors.New("test ended")
			case <-time.After(10 * time.Millisecond):
			}
		}
	}, activity.RegisterOptions{Name: "cockpit.run-step"})
	env.RegisterDelayedCallback(func() { env.SignalWorkflow("approve", Start{Fingerprint: "x", Step: 0}) }, time.Second)
	env.RegisterDelayedCallback(func() { env.SignalWorkflow("control", "pause") }, 2*time.Second)
	env.RegisterDelayedCallback(func() { env.SignalWorkflow("control", "resume") }, 3*time.Second)
	env.RegisterDelayedCallback(func() { env.SignalWorkflow("control", "stop") }, 4*time.Second)
	env.ExecuteWorkflow(Execute, Plan{Fingerprint: "x", Steps: []Step{{ID: "one", Title: "Step", Agent: "Codex", Assignment: "Work", CompletionCondition: "Done"}}})
	if err := env.GetWorkflowError(); err != nil {
		t.Fatal(err)
	}
	var state State
	if err := env.GetWorkflowResult(&state); err != nil {
		t.Fatal(err)
	}
	if calls.Load() != 1 || cancelled.Load() != 1 || state.Status != "stopped" {
		t.Fatalf("active step was not interrupted exactly once: %+v, calls %d, cancellations %d", state, calls.Load(), cancelled.Load())
	}
}

func TestApprovedRevisionWaitsForStepBoundary(t *testing.T) {
	var suite testsuite.WorkflowTestSuite
	env := suite.NewTestWorkflowEnvironment()
	release := make(chan struct{})
	var called []string
	env.RegisterActivityWithOptions(func(_ context.Context, task StepTask) (Result, error) {
		called = append(called, task.Step.ID+":"+task.PlanFingerprint)
		if task.Step.ID == "old" {
			<-release
		}
		return Result{Passed: true}, nil
	}, activity.RegisterOptions{Name: "cockpit.run-step"})
	old := Plan{Fingerprint: "old-plan", Steps: []Step{
		{ID: "old", Title: "Old", Agent: "Codex", Assignment: "Work", CompletionCondition: "Done"},
		{ID: "obsolete", Title: "Obsolete", Agent: "Codex", Assignment: "Work", CompletionCondition: "Done"},
	}}
	next := Plan{Fingerprint: "new-plan", Steps: []Step{
		{ID: "new", Title: "New", Agent: "Codex", Assignment: "New work", CompletionCondition: "Done"},
	}}
	env.RegisterDelayedCallback(func() { env.SignalWorkflow("approve", Start{Fingerprint: "old-plan", Step: 0}) }, time.Second)
	env.RegisterDelayedCallback(func() { env.SignalWorkflow("replan", Revision{ExpectedFingerprint: "wrong", Plan: next, Step: 0}) }, 1500*time.Millisecond)
	env.RegisterDelayedCallback(func() { env.SignalWorkflow("replan", Revision{ExpectedFingerprint: "old-plan", Plan: next, Step: 0}) }, 2*time.Second)
	env.RegisterDelayedCallback(func() { close(release) }, 3*time.Second)
	env.ExecuteWorkflow(Execute, old)
	if err := env.GetWorkflowError(); err != nil {
		t.Fatal(err)
	}
	var state State
	if err := env.GetWorkflowResult(&state); err != nil {
		t.Fatal(err)
	}
	if len(called) != 2 || called[0] != "old:old-plan" || called[1] != "new:new-plan" || len(state.Results) != 2 ||
		state.Results[0].PlanFingerprint != "old-plan" || state.Results[1].PlanFingerprint != "new-plan" || state.Fingerprint != "new-plan" {
		t.Fatalf("revision did not apply at the boundary: %+v, calls %v", state, called)
	}
}

func TestContinuationCarriesInterruptedEvidence(t *testing.T) {
	var suite testsuite.WorkflowTestSuite
	env := suite.NewTestWorkflowEnvironment()
	var received []Entry
	env.RegisterActivityWithOptions(func(_ context.Context, task StepTask) (Result, error) {
		received = task.PriorResults
		return Result{Passed: true}, nil
	}, activity.RegisterOptions{Name: "cockpit.run-step"})
	env.RegisterDelayedCallback(func() { env.SignalWorkflow("approve", Start{Fingerprint: "resume", Step: 0}) }, time.Second)
	plan := Plan{Fingerprint: "resume", Steps: []Step{{ID: "step", Title: "Continue", Agent: "Codex", Assignment: "Work", CompletionCondition: "Done"}},
		InitialResults: []Entry{{StepID: "earlier", PlanFingerprint: "old", Result: Result{Interrupted: true, Detail: "partial", Progress: &Progress{PassNumber: 1, Activity: "changed"}}}}}
	env.ExecuteWorkflow(Execute, plan)
	if err := env.GetWorkflowError(); err != nil {
		t.Fatal(err)
	}
	if len(received) != 1 || !received[0].Result.Interrupted || received[0].Result.Progress == nil || received[0].Result.Progress.Activity != "changed" {
		t.Fatalf("continuation lost interrupted evidence: %+v", received)
	}
}

func TestFailedPrerequisiteRevisionCannotBypassUnpassedPrerequisite(t *testing.T) {
	var suite testsuite.WorkflowTestSuite
	env := suite.NewTestWorkflowEnvironment()
	var called []string
	var prereqCalls atomic.Int32
	env.RegisterActivityWithOptions(func(_ context.Context, task StepTask) (Result, error) {
		called = append(called, task.Step.ID+":"+task.PlanFingerprint)
		if task.Step.Prerequisite && prereqCalls.Add(1) == 1 {
			return Result{Passed: false, Detail: "Redirected to sign-in", NeededInput: "Supply a production test account"}, nil
		}
		return Result{Passed: true, Detail: "ok"}, nil
	}, activity.RegisterOptions{Name: "cockpit.run-step"})

	initial := Plan{Fingerprint: "fp-1", Steps: []Step{
		{ID: "pre-1", Title: "Check login", Agent: "Codex", Assignment: "Check", CompletionCondition: "Signed in", Prerequisite: true},
		{ID: "dep-1", Title: "Dependent work", Agent: "Codex", Assignment: "Work", CompletionCondition: "Done"},
	}}
	// Refined plan with new UUIDs where step 0 is still an unpassed prerequisite.
	bypassSameID := Plan{Fingerprint: "fp-bypass-same", Steps: []Step{
		{ID: "pre-1", Title: "Check login", Agent: "Codex", Assignment: "Check revised", CompletionCondition: "Signed in", Prerequisite: true},
		{ID: "dep-1", Title: "Dependent work", Agent: "Codex", Assignment: "Work", CompletionCondition: "Done"},
	}}
	bypassNewID := Plan{Fingerprint: "fp-bypass-new", Steps: []Step{
		{ID: "pre-2", Title: "Check login revised", Agent: "Codex", Assignment: "Check revised", CompletionCondition: "Signed in", Prerequisite: true},
		{ID: "dep-2", Title: "Dependent work", Agent: "Codex", Assignment: "Work", CompletionCondition: "Done"},
	}}
	validRevision := Plan{Fingerprint: "fp-valid", Steps: []Step{
		{ID: "pre-2", Title: "Check login revised", Agent: "Codex", Assignment: "Use test account", CompletionCondition: "Signed in", Prerequisite: true},
		{ID: "dep-2", Title: "Dependent work", Agent: "Codex", Assignment: "Work", CompletionCondition: "Done"},
	}}

	env.RegisterDelayedCallback(func() { env.SignalWorkflow("approve", Start{Fingerprint: "fp-1", Step: 0}) }, time.Second)
	env.RegisterDelayedCallback(func() {
		// Both bypass revisions target Step 1 while Step 0 is still an unpassed prerequisite: both must be ignored.
		env.SignalWorkflow("replan", Revision{ExpectedFingerprint: "fp-1", Plan: bypassSameID, Step: 1})
		env.SignalWorkflow("replan", Revision{ExpectedFingerprint: "fp-1", Plan: bypassNewID, Step: 1})
	}, 2*time.Second)
	env.RegisterDelayedCallback(func() {
		value, err := env.QueryWorkflow("state")
		if err != nil {
			t.Errorf("query failed: %v", err)
			return
		}
		var state State
		if err := value.Get(&state); err != nil {
			t.Errorf("decode failed: %v", err)
			return
		}
		if state.Status != "paused" || state.Fingerprint != "fp-1" || state.NeededInput != "Supply a production test account" {
			t.Errorf("bypass revision should not resume paused prerequisite: %+v", state)
		}
		// Valid revision starts at the prerequisite (Step 0).
		env.SignalWorkflow("replan", Revision{ExpectedFingerprint: "fp-1", Plan: validRevision, Step: 0})
	}, 3*time.Second)

	env.ExecuteWorkflow(Execute, initial)
	if err := env.GetWorkflowError(); err != nil {
		t.Fatal(err)
	}
	var state State
	if err := env.GetWorkflowResult(&state); err != nil {
		t.Fatal(err)
	}
	wantCalled := []string{"pre-1:fp-1", "pre-2:fp-valid", "dep-2:fp-valid"}
	if len(called) != len(wantCalled) || called[0] != wantCalled[0] || called[1] != wantCalled[1] || called[2] != wantCalled[2] {
		t.Fatalf("unexpected execution order: got %v, want %v", called, wantCalled)
	}
	if state.Status != "finished" || len(state.Results) != 3 || state.Results[0].PlanFingerprint != "fp-1" || state.Results[1].PlanFingerprint != "fp-valid" {
		t.Fatalf("earlier result lost its original fingerprint: %+v", state)
	}
}

func TestFailedPrerequisiteRevisionAllowedWhenPrerequisiteRemoved(t *testing.T) {
	var suite testsuite.WorkflowTestSuite
	env := suite.NewTestWorkflowEnvironment()
	var called []string
	env.RegisterActivityWithOptions(func(_ context.Context, task StepTask) (Result, error) {
		called = append(called, task.Step.ID)
		if task.Step.ID == "pre-1" {
			return Result{Passed: false, Detail: "unavailable"}, nil
		}
		return Result{Passed: true, Detail: "ok"}, nil
	}, activity.RegisterOptions{Name: "cockpit.run-step"})

	initial := Plan{Fingerprint: "fp-1", Steps: []Step{
		{ID: "pre-1", Title: "Check", Agent: "Codex", Assignment: "Check", CompletionCondition: "Ok", Prerequisite: true},
		{ID: "dep-1", Title: "Work", Agent: "Codex", Assignment: "Work", CompletionCondition: "Done"},
	}}
	relaxed := Plan{Fingerprint: "fp-2", Steps: []Step{
		{ID: "pre-1", Title: "Check", Agent: "Codex", Assignment: "Check", CompletionCondition: "Ok", Prerequisite: false},
		{ID: "dep-1", Title: "Work", Agent: "Codex", Assignment: "Work", CompletionCondition: "Done"},
	}}

	env.RegisterDelayedCallback(func() { env.SignalWorkflow("approve", Start{Fingerprint: "fp-1", Step: 0}) }, time.Second)
	env.RegisterDelayedCallback(func() { env.SignalWorkflow("replan", Revision{ExpectedFingerprint: "fp-1", Plan: relaxed, Step: 1}) }, 2*time.Second)

	env.ExecuteWorkflow(Execute, initial)
	if err := env.GetWorkflowError(); err != nil {
		t.Fatal(err)
	}
	if len(called) != 2 || called[0] != "pre-1" || called[1] != "dep-1" {
		t.Fatalf("expected revision with removed prerequisite to run step 1, got %v", called)
	}
}

func TestFailedPrerequisiteBoundedRecoverySucceedsAndReruns(t *testing.T) {
	var suite testsuite.WorkflowTestSuite
	env := suite.NewTestWorkflowEnvironment()
	var attempts []string
	prereqRuns := 0
	env.RegisterActivityWithOptions(func(_ context.Context, task StepTask) (Result, error) {
		if task.RecoveryAttempt > 0 {
			attempts = append(attempts, "recover:"+task.Step.Assignment)
			if len(task.PriorResults) != 1 || task.PriorResults[0].Result.Passed {
				t.Errorf("recovery did not receive failed prerequisite evidence: %+v", task.PriorResults)
			}
			return Result{Passed: true, Detail: "Created test account"}, nil
		}
		attempts = append(attempts, "step:"+task.Step.ID)
		if task.Step.ID == "pre" {
			prereqRuns++
			if prereqRuns == 1 {
				return Result{Passed: false, Detail: "Sign-in required", NeededInput: "Need account"}, nil
			}
		}
		return Result{Passed: true, Detail: "Passed"}, nil
	}, activity.RegisterOptions{Name: "cockpit.run-step"})

	plan := Plan{Fingerprint: "fp-rec", Steps: []Step{
		{ID: "pre", Title: "Check chat", Agent: "Codex", Assignment: "Send test chat", CompletionCondition: "Reply received", Prerequisite: true,
			Recovery: &StepRecovery{Assignment: "Create disposable test account", MaxAttempts: 1}},
		{ID: "dep", Title: "Run QA", Agent: "Codex", Assignment: "Run QA", CompletionCondition: "Done"},
	}}
	env.RegisterDelayedCallback(func() { env.SignalWorkflow("approve", Start{Fingerprint: "fp-rec", Step: 0}) }, time.Second)

	env.ExecuteWorkflow(Execute, plan)
	if err := env.GetWorkflowError(); err != nil {
		t.Fatal(err)
	}
	var state State
	if err := env.GetWorkflowResult(&state); err != nil {
		t.Fatal(err)
	}
	want := []string{"step:pre", "recover:Create disposable test account", "step:pre", "step:dep"}
	if len(attempts) != len(want) || attempts[0] != want[0] || attempts[1] != want[1] || attempts[2] != want[2] || attempts[3] != want[3] {
		t.Fatalf("unexpected bounded recovery sequence: got %v, want %v", attempts, want)
	}
	if state.Status != "finished" || len(state.Results) != 4 || state.Results[1].Result.RecoveryAttempt != 1 {
		t.Fatalf("unexpected final state after recovery: %+v", state)
	}
	for _, entry := range state.Results {
		if entry.PlanFingerprint != "fp-rec" {
			t.Fatalf("expected original plan fingerprint on all entries, got %+v", entry)
		}
	}
}

func TestFailedPrerequisiteBoundedRecoveryExhaustedKeepsDependentPaused(t *testing.T) {
	var suite testsuite.WorkflowTestSuite
	env := suite.NewTestWorkflowEnvironment()
	var sequence []string
	var retried atomic.Bool
	env.RegisterActivityWithOptions(func(_ context.Context, task StepTask) (Result, error) {
		if task.RecoveryAttempt > 0 {
			sequence = append(sequence, "recover")
			return Result{Passed: true, Detail: "Attempted sign-in"}, nil
		}
		sequence = append(sequence, task.Step.ID)
		if task.Step.ID == "pre" && !retried.Load() {
			return Result{Passed: false, Detail: "MFA required", NeededInput: "Provide MFA code"}, nil
		}
		return Result{Passed: true, Detail: "Passed"}, nil
	}, activity.RegisterOptions{Name: "cockpit.run-step"})

	plan := Plan{Fingerprint: "fp-exhaust", Steps: []Step{
		{ID: "pre", Title: "Check chat", Agent: "Codex", Assignment: "Check", CompletionCondition: "Ok", Prerequisite: true,
			Recovery: &StepRecovery{Assignment: "Try saved login", MaxAttempts: 1}},
		{ID: "dep", Title: "Dependent", Agent: "Codex", Assignment: "Work", CompletionCondition: "Done"},
	}}
	env.RegisterDelayedCallback(func() { env.SignalWorkflow("approve", Start{Fingerprint: "fp-exhaust", Step: 0}) }, time.Second)
	env.RegisterDelayedCallback(func() {
		value, err := env.QueryWorkflow("state")
		if err != nil {
			t.Errorf("query failed: %v", err)
			return
		}
		var state State
		if err := value.Get(&state); err != nil {
			t.Errorf("decode failed: %v", err)
			return
		}
		if state.Status != "paused" || state.NeededInput != "Provide MFA code" {
			t.Errorf("expected paused state requesting MFA code, got %+v", state)
		}
		retried.Store(true)
		env.SignalWorkflow("control", "retry")
	}, 3*time.Second)

	env.ExecuteWorkflow(Execute, plan)
	if err := env.GetWorkflowError(); err != nil {
		t.Fatal(err)
	}
	want := []string{"pre", "recover", "pre", "pre", "dep"}
	if len(sequence) != len(want) || sequence[0] != want[0] || sequence[1] != want[1] || sequence[2] != want[2] || sequence[3] != want[3] || sequence[4] != want[4] {
		t.Fatalf("unexpected sequence: got %v, want %v", sequence, want)
	}
}

func TestFailedNonPrerequisiteStepIsRecordedAndTheRunGoesOn(t *testing.T) {
	var suite testsuite.WorkflowTestSuite
	env := suite.NewTestWorkflowEnvironment()
	var sequence []string
	env.RegisterActivityWithOptions(func(_ context.Context, task StepTask) (Result, error) {
		sequence = append(sequence, task.Step.ID)
		if task.ContinuesAfterFailure != (task.Step.ID != "gate") {
			t.Errorf("the host must learn before step %s whether a failure stops the run", task.Step.ID)
		}
		if task.Step.ID == "qa" {
			// A host that claims the run goes on is not trusted: the workflow decides.
			return Result{Passed: false, Detail: "QA blocked at n3", NeededInput: "Open application A"}, nil
		}
		if task.Step.ID == "gate" {
			return Result{Passed: false, Detail: "CI is red", ContinuedAfterFailure: true}, nil
		}
		if task.Step.ID == "fix" && (len(task.PriorResults) != 1 || task.PriorResults[0].Result.Passed || task.PriorResults[0].Result.Detail != "QA blocked at n3") {
			t.Error("the next step did not receive the failed step's result")
		}
		return Result{Passed: true, Detail: "Fixed"}, nil
	}, activity.RegisterOptions{Name: "cockpit.run-step"})

	plan := Plan{Fingerprint: "fp-nonpre", Steps: []Step{
		{ID: "qa", Title: "Discovery QA", Agent: "Codex", Assignment: "Run QA", CompletionCondition: "Every branch reported"},
		{ID: "fix", Title: "Fix what QA found", Agent: "Codex", Assignment: "Fix", CompletionCondition: "Fixed"},
		{ID: "gate", Title: "CI", Agent: "Codex", Assignment: "Check CI", CompletionCondition: "Green", Prerequisite: true},
	}}
	env.RegisterDelayedCallback(func() { env.SignalWorkflow("approve", Start{Fingerprint: "fp-nonpre", Step: 0}) }, time.Second)
	pausedAtGate := false
	env.RegisterDelayedCallback(func() {
		var paused State
		if value, err := env.QueryWorkflow("state"); err == nil && value.Get(&paused) == nil {
			pausedAtGate = paused.Status == "paused" && paused.Current == 2
		}
		env.SignalWorkflow("control", "stop")
	}, 2*time.Second)

	env.ExecuteWorkflow(Execute, plan)
	if err := env.GetWorkflowError(); err != nil {
		t.Fatal(err)
	}
	var state State
	if err := env.GetWorkflowResult(&state); err != nil {
		t.Fatal(err)
	}
	if !pausedAtGate || state.Status != "stopped" || state.Current != 2 || len(sequence) != 3 || sequence[0] != "qa" || sequence[1] != "fix" || sequence[2] != "gate" {
		t.Fatalf("a failed step that is not a prerequisite must not stop the run, a failed prerequisite must: %+v, sequence %v", state, sequence)
	}
	if len(state.Results) != 3 || state.Results[0].Result.Passed || state.Results[0].Result.NeededInput != "Open application A" ||
		!state.Results[0].Result.ContinuedAfterFailure || !state.Results[1].Result.Passed || state.Results[2].Result.ContinuedAfterFailure {
		t.Fatalf("the failure must stay in the results, marked as gone past: %+v", state.Results)
	}
	if state.Reason != "CI is red" {
		t.Fatalf("the run pauses on the prerequisite with its reason: %+v", state)
	}
}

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

func TestFailedRecoveryTriesDifferentAuthorizedRemedyWithinLimits(t *testing.T) {
	var suite testsuite.WorkflowTestSuite
	env := suite.NewTestWorkflowEnvironment()
	var sequence []string
	prereqRuns := 0
	env.RegisterActivityWithOptions(func(_ context.Context, task StepTask) (Result, error) {
		if task.RecoveryAttempt > 0 {
			sequence = append(sequence, fmt.Sprintf("recover:%d:%s", task.RecoveryAttempt, task.Step.Assignment))
			if task.RecoveryAttempt == 1 {
				return Result{
					Passed:                 false,
					Detail:                 "Restarting proxy failed",
					NextRecoveryAssignment: "Switch to fallback staging port",
				}, nil
			}
			if task.RecoveryAttempt == 2 {
				if len(task.PriorResults) != 2 || task.PriorResults[1].Result.RecoveryAttempt != 1 {
					t.Errorf("second recovery attempt did not receive first recovery evidence: %+v", task.PriorResults)
				}
				return Result{
					Passed: true,
					Detail: "Switched to fallback staging port",
					Progress: &Progress{
						PassNumber:       1,
						Activity:         "Recovered prerequisite",
						ResolvedFailures: []string{"F-port-conflict"},
					},
				}, nil
			}
			t.Errorf("unexpected recovery attempt %d", task.RecoveryAttempt)
		}
		sequence = append(sequence, "step:"+task.Step.ID)
		if task.Step.ID == "pre" {
			prereqRuns++
			if prereqRuns == 1 {
				return Result{Passed: false, Detail: "Staging port 8080 refused connection"}, nil
			}
		}
		return Result{Passed: true, Detail: "Passed"}, nil
	}, activity.RegisterOptions{Name: "cockpit.run-step"})

	plan := Plan{Fingerprint: "fp-multi-rem", Steps: []Step{
		{ID: "pre", Title: "Check server", Agent: "Codex", Assignment: "Ping server", CompletionCondition: "200 OK", Prerequisite: true,
			Recovery: &StepRecovery{Assignment: "Restart local proxy", MaxAttempts: 3}},
		{ID: "dep", Title: "Run verification", Agent: "Codex", Assignment: "Verify feature", CompletionCondition: "All criteria met"},
	}}
	env.RegisterDelayedCallback(func() { env.SignalWorkflow("approve", Start{Fingerprint: "fp-multi-rem", Step: 0}) }, time.Second)

	env.ExecuteWorkflow(Execute, plan)
	if err := env.GetWorkflowError(); err != nil {
		t.Fatal(err)
	}
	var state State
	if err := env.GetWorkflowResult(&state); err != nil {
		t.Fatal(err)
	}
	want := []string{
		"step:pre",
		"recover:1:Restart local proxy",
		"recover:2:Switch to fallback staging port",
		"step:pre",
		"step:dep",
	}
	if !reflect.DeepEqual(sequence, want) {
		t.Fatalf("unexpected recovery sequence: got %v, want %v", sequence, want)
	}
	if state.Status != "finished" || len(state.Results) != 5 {
		t.Fatalf("unexpected final state: %+v", state)
	}
	if state.Results[2].Result.Progress == nil || !reflect.DeepEqual(state.Results[2].Result.Progress.ResolvedFailures, []string{"F-port-conflict"}) {
		t.Fatalf("expected ResolvedFailures to survive Temporal serialization: %+v", state.Results[2].Result.Progress)
	}
}

func TestFailedRecoveryDoesNotRepeatSameRemedy(t *testing.T) {
	var suite testsuite.WorkflowTestSuite
	env := suite.NewTestWorkflowEnvironment()
	var sequence []string
	env.RegisterActivityWithOptions(func(_ context.Context, task StepTask) (Result, error) {
		if task.RecoveryAttempt > 0 {
			sequence = append(sequence, fmt.Sprintf("recover:%d:%s", task.RecoveryAttempt, task.Step.Assignment))
			return Result{
				Passed:                 false,
				Detail:                 "Still blocked on proxy",
				NeededInput:            "Check firewall rules",
				NextRecoveryAssignment: "  Restart local proxy  ",
			}, nil
		}
		sequence = append(sequence, "step:"+task.Step.ID)
		return Result{Passed: false, Detail: "Proxy down"}, nil
	}, activity.RegisterOptions{Name: "cockpit.run-step"})

	plan := Plan{Fingerprint: "fp-no-repeat", Steps: []Step{
		{ID: "pre", Title: "Check proxy", Agent: "Codex", Assignment: "Ping proxy", CompletionCondition: "200 OK", Prerequisite: true,
			Recovery: &StepRecovery{Assignment: "Restart local proxy", MaxAttempts: 3}},
		{ID: "dep", Title: "Dependent", Agent: "Codex", Assignment: "Work", CompletionCondition: "Done"},
	}}
	env.RegisterDelayedCallback(func() { env.SignalWorkflow("approve", Start{Fingerprint: "fp-no-repeat", Step: 0}) }, time.Second)
	var paused State
	env.RegisterDelayedCallback(func() {
		if value, err := env.QueryWorkflow("state"); err != nil || value.Get(&paused) != nil {
			t.Errorf("query failed: %v", err)
		}
		env.SignalWorkflow("control", "stop")
	}, 2*time.Second)

	env.ExecuteWorkflow(Execute, plan)
	if err := env.GetWorkflowError(); err != nil {
		t.Fatal(err)
	}
	var state State
	if err := env.GetWorkflowResult(&state); err != nil {
		t.Fatal(err)
	}
	want := []string{"step:pre", "recover:1:Restart local proxy"}
	if !reflect.DeepEqual(sequence, want) {
		t.Fatalf("workflow repeated failed remedy: got %v, want %v", sequence, want)
	}
	if paused.Status != "paused" || paused.RecoveryAttempts != 1 || paused.Reason != "Still blocked on proxy" || paused.NeededInput != "Check firewall rules" {
		t.Fatalf("expected paused state after duplicate failed remedy, got %+v", paused)
	}
	if state.Status != "stopped" {
		t.Fatalf("expected stopped final state, got %+v", state)
	}
}

func TestFailedRecoveryWithNoNewRemedyPausesEvenWithAttemptsRemaining(t *testing.T) {
	var suite testsuite.WorkflowTestSuite
	env := suite.NewTestWorkflowEnvironment()
	var sequence []string
	env.RegisterActivityWithOptions(func(_ context.Context, task StepTask) (Result, error) {
		if task.RecoveryAttempt > 0 {
			sequence = append(sequence, fmt.Sprintf("recover:%d:%s", task.RecoveryAttempt, task.Step.Assignment))
			return Result{
				Passed:      false,
				Detail:      "Credentials expired",
				NeededInput: "Refresh staging token",
			}, nil
		}
		sequence = append(sequence, "step:"+task.Step.ID)
		return Result{Passed: false, Detail: "Unauthorized"}, nil
	}, activity.RegisterOptions{Name: "cockpit.run-step"})

	plan := Plan{Fingerprint: "fp-no-new", Steps: []Step{
		{ID: "pre", Title: "Auth check", Agent: "Codex", Assignment: "Check auth", CompletionCondition: "Authorized", Prerequisite: true,
			Recovery: &StepRecovery{Assignment: "Use cached token", MaxAttempts: 3}},
		{ID: "dep", Title: "Dependent", Agent: "Codex", Assignment: "Work", CompletionCondition: "Done"},
	}}
	env.RegisterDelayedCallback(func() { env.SignalWorkflow("approve", Start{Fingerprint: "fp-no-new", Step: 0}) }, time.Second)
	var paused State
	env.RegisterDelayedCallback(func() {
		if value, err := env.QueryWorkflow("state"); err != nil || value.Get(&paused) != nil {
			t.Errorf("query failed: %v", err)
		}
		env.SignalWorkflow("control", "stop")
	}, 2*time.Second)

	env.ExecuteWorkflow(Execute, plan)
	if err := env.GetWorkflowError(); err != nil {
		t.Fatal(err)
	}
	var state State
	if err := env.GetWorkflowResult(&state); err != nil {
		t.Fatal(err)
	}
	want := []string{"step:pre", "recover:1:Use cached token"}
	if !reflect.DeepEqual(sequence, want) {
		t.Fatalf("workflow should pause without looping when no new remedy is provided: got %v, want %v", sequence, want)
	}
	if paused.Status != "paused" || paused.RecoveryAttempts != 1 || paused.Reason != "Credentials expired" || paused.NeededInput != "Refresh staging token" {
		t.Fatalf("expected paused state with attempts remaining, got %+v", paused)
	}
	if state.Status != "stopped" {
		t.Fatalf("expected stopped final state, got %+v", state)
	}
}

func TestRunStartedBeforeAutonomousRecoveryV2KeepsLegacyBehavior(t *testing.T) {
	var suite testsuite.WorkflowTestSuite
	env := suite.NewTestWorkflowEnvironment()
	env.OnGetVersion(autonomousRecoveryV2, workflow.DefaultVersion, 1).Return(workflow.DefaultVersion)
	var sequence []string
	var retried atomic.Bool
	env.RegisterActivityWithOptions(func(_ context.Context, task StepTask) (Result, error) {
		if task.RecoveryAttempt > 0 {
			sequence = append(sequence, fmt.Sprintf("recover:%d:%s", task.RecoveryAttempt, task.Step.Assignment))
			return Result{
				Passed:                 false,
				Detail:                 "First remedy failed",
				NeededInput:            "Fix manually",
				NextRecoveryAssignment: "Second remedy",
			}, nil
		}
		sequence = append(sequence, "step:"+task.Step.ID)
		if task.Step.ID == "pre" && !retried.Load() {
			return Result{Passed: false, Detail: "Prerequisite unavailable"}, nil
		}
		return Result{Passed: true, Detail: "Passed"}, nil
	}, activity.RegisterOptions{Name: "cockpit.run-step"})

	plan := Plan{Fingerprint: "fp-legacy-v1", Steps: []Step{
		{ID: "pre", Title: "Check prereq", Agent: "Codex", Assignment: "Check", CompletionCondition: "Ok", Prerequisite: true,
			Recovery: &StepRecovery{Assignment: "First remedy", MaxAttempts: 2}},
		{ID: "dep", Title: "Dependent", Agent: "Codex", Assignment: "Work", CompletionCondition: "Done"},
	}}
	env.RegisterDelayedCallback(func() { env.SignalWorkflow("approve", Start{Fingerprint: "fp-legacy-v1", Step: 0}) }, time.Second)
	var paused State
	env.RegisterDelayedCallback(func() {
		if value, err := env.QueryWorkflow("state"); err != nil || value.Get(&paused) != nil {
			t.Errorf("query failed: %v", err)
		}
		retried.Store(true)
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
	want := []string{"step:pre", "recover:1:First remedy", "step:pre", "step:dep"}
	if !reflect.DeepEqual(sequence, want) {
		t.Fatalf("legacy version must pause on failed recovery instead of trying NextRecoveryAssignment: got %v, want %v", sequence, want)
	}
	if paused.Status != "paused" || paused.RecoveryAttempts != 1 || paused.NeededInput != "Fix manually" {
		t.Fatalf("expected legacy paused state after first failed recovery, got %+v", paused)
	}
	if state.Status != "finished" {
		t.Fatalf("expected finished state after retry, got %+v", state)
	}
}

func TestFailedPrerequisiteWithoutStaticRecoveryUsesNextRecoveryAssignment(t *testing.T) {
	var suite testsuite.WorkflowTestSuite
	env := suite.NewTestWorkflowEnvironment()
	var sequence []string
	prereqRuns := 0
	env.RegisterActivityWithOptions(func(_ context.Context, task StepTask) (Result, error) {
		if task.RecoveryAttempt > 0 {
			sequence = append(sequence, fmt.Sprintf("recover:%d:%s", task.RecoveryAttempt, task.Step.Assignment))
			return Result{Passed: true, Detail: "Started local service"}, nil
		}
		sequence = append(sequence, "step:"+task.Step.ID)
		if task.Step.ID == "pre" {
			prereqRuns++
			if prereqRuns == 1 {
				return Result{
					Passed:                 false,
					Detail:                 "Local service stopped",
					NextRecoveryAssignment: "Start local service on port 4000",
				}, nil
			}
		}
		return Result{Passed: true, Detail: "Passed"}, nil
	}, activity.RegisterOptions{Name: "cockpit.run-step"})

	plan := Plan{Fingerprint: "fp-dyn-rec", Steps: []Step{
		{ID: "pre", Title: "Check service", Agent: "Codex", Assignment: "Ping service", CompletionCondition: "Healthy", Prerequisite: true},
		{ID: "dep", Title: "Dependent", Agent: "Codex", Assignment: "Work", CompletionCondition: "Done"},
	}}
	env.RegisterDelayedCallback(func() { env.SignalWorkflow("approve", Start{Fingerprint: "fp-dyn-rec", Step: 0}) }, time.Second)

	env.ExecuteWorkflow(Execute, plan)
	if err := env.GetWorkflowError(); err != nil {
		t.Fatal(err)
	}
	var state State
	if err := env.GetWorkflowResult(&state); err != nil {
		t.Fatal(err)
	}
	want := []string{"step:pre", "recover:1:Start local service on port 4000", "step:pre", "step:dep"}
	if !reflect.DeepEqual(sequence, want) {
		t.Fatalf("unexpected dynamic recovery sequence: got %v, want %v", sequence, want)
	}
	if state.Status != "finished" || len(state.Results) != 4 || state.Results[1].Result.RecoveryAttempt != 1 {
		t.Fatalf("unexpected final state: %+v", state)
	}
}

func TestThreeAttemptFallbackBRunsOnceAndRechecksPrerequisite(t *testing.T) {
	var suite testsuite.WorkflowTestSuite
	env := suite.NewTestWorkflowEnvironment()
	var sequence []string
	prereqRuns := 0
	bRuns := 0
	env.RegisterActivityWithOptions(func(_ context.Context, task StepTask) (Result, error) {
		if task.RecoveryAttempt > 0 {
			sequence = append(sequence, fmt.Sprintf("recover:%d:%s", task.RecoveryAttempt, task.Step.Assignment))
			switch task.RecoveryAttempt {
			case 1:
				if task.Step.Assignment != "primary" {
					t.Errorf("expected primary on attempt 1, got %q", task.Step.Assignment)
				}
				return Result{
					Passed:                 false,
					Detail:                 "primary failed",
					NextRecoveryAssignment: "A",
				}, nil
			case 2:
				if task.Step.Assignment != "A" {
					t.Errorf("expected A on attempt 2, got %q", task.Step.Assignment)
				}
				return Result{
					Passed:                 false,
					Detail:                 "A failed",
					NextRecoveryAssignment: "B",
				}, nil
			case 3:
				if task.Step.Assignment != "B" {
					t.Errorf("expected B on attempt 3, got %q", task.Step.Assignment)
				}
				bRuns++
				return Result{Passed: true, Detail: "B succeeded"}, nil
			default:
				t.Errorf("unexpected recovery attempt %d", task.RecoveryAttempt)
			}
		}
		sequence = append(sequence, "step:"+task.Step.ID)
		if task.Step.ID == "pre" {
			prereqRuns++
			if prereqRuns == 1 {
				return Result{Passed: false, Detail: "Prerequisite down"}, nil
			}
		}
		return Result{Passed: true, Detail: "Passed"}, nil
	}, activity.RegisterOptions{Name: "cockpit.run-step"})

	plan := Plan{Fingerprint: "fp-three-fallback", Steps: []Step{
		{ID: "pre", Title: "Check backend", Agent: "Codex", Assignment: "Ping backend", CompletionCondition: "200 OK", Prerequisite: true,
			Recovery: &StepRecovery{Assignment: "primary", MaxAttempts: 3}},
		{ID: "dep", Title: "Run work", Agent: "Codex", Assignment: "Do work", CompletionCondition: "Done"},
	}}
	env.RegisterDelayedCallback(func() { env.SignalWorkflow("approve", Start{Fingerprint: "fp-three-fallback", Step: 0}) }, time.Second)

	env.ExecuteWorkflow(Execute, plan)
	if err := env.GetWorkflowError(); err != nil {
		t.Fatal(err)
	}
	var state State
	if err := env.GetWorkflowResult(&state); err != nil {
		t.Fatal(err)
	}
	want := []string{"step:pre", "recover:1:primary", "recover:2:A", "recover:3:B", "step:pre", "step:dep"}
	if !reflect.DeepEqual(sequence, want) {
		t.Fatalf("unexpected recovery sequence: got %v, want %v", sequence, want)
	}
	if bRuns != 1 {
		t.Fatalf("expected fallback B to run exactly once, got %d", bRuns)
	}
	if state.Status != "finished" || len(state.Results) != 6 || state.Results[3].Result.RecoveryAttempt != 3 || !state.Results[4].Result.Passed {
		t.Fatalf("unexpected final state: %+v", state)
	}
}

func TestPauseForOwnerSuppressesStaticRecoveryOnAuthChallenge(t *testing.T) {
	var suite testsuite.WorkflowTestSuite
	env := suite.NewTestWorkflowEnvironment()
	var sequence []string
	var recoveryCalls atomic.Int32
	var retried atomic.Bool
	env.RegisterActivityWithOptions(func(_ context.Context, task StepTask) (Result, error) {
		if task.RecoveryAttempt > 0 {
			recoveryCalls.Add(1)
			sequence = append(sequence, fmt.Sprintf("recover:%d:%s", task.RecoveryAttempt, task.Step.Assignment))
			return Result{Passed: true, Detail: "Unexpected recovery"}, nil
		}
		sequence = append(sequence, "step:"+task.Step.ID)
		if task.Step.ID == "pre" && !retried.Load() {
			return Result{
				Passed:        false,
				Detail:        "SSO sign-in challenge detected",
				FailureCause:  "authentication_required",
				NeededInput:   "Sign in to staging",
				PauseForOwner: true,
			}, nil
		}
		return Result{Passed: true, Detail: "Authenticated"}, nil
	}, activity.RegisterOptions{Name: "cockpit.run-step"})

	plan := Plan{Fingerprint: "fp-auth-pause", Steps: []Step{
		{ID: "pre", Title: "Check staging", Agent: "Codex", Assignment: "Open staging", CompletionCondition: "Signed in", Prerequisite: true,
			Recovery: &StepRecovery{Assignment: "Restart local proxy", MaxAttempts: 3}},
		{ID: "dep", Title: "Verify app", Agent: "Codex", Assignment: "Verify", CompletionCondition: "Done"},
	}}
	env.RegisterDelayedCallback(func() { env.SignalWorkflow("approve", Start{Fingerprint: "fp-auth-pause", Step: 0}) }, time.Second)
	var paused State
	env.RegisterDelayedCallback(func() {
		if value, err := env.QueryWorkflow("state"); err != nil || value.Get(&paused) != nil {
			t.Errorf("query failed: %v", err)
		}
		retried.Store(true)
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
	if recoveryCalls.Load() != 0 {
		t.Fatalf("expected static recovery to be suppressed on PauseForOwner, got %d recovery calls", recoveryCalls.Load())
	}
	if paused.Status != "paused" || paused.RecoveryAttempts != 0 || paused.NeededInput != "Sign in to staging" ||
		len(paused.Results) != 1 || paused.Results[0].Result.FailureCause != "authentication_required" || !paused.Results[0].Result.PauseForOwner {
		t.Fatalf("expected immediate owner pause without recovery, got %+v", paused)
	}
	want := []string{"step:pre", "step:pre", "step:dep"}
	if !reflect.DeepEqual(sequence, want) {
		t.Fatalf("unexpected sequence: got %v, want %v", sequence, want)
	}
	if state.Status != "finished" || len(state.Results) != 3 {
		t.Fatalf("unexpected final state: %+v", state)
	}
}

func TestPassedRemedyNotRepeatedWhenRecheckFails(t *testing.T) {
	var suite testsuite.WorkflowTestSuite
	env := suite.NewTestWorkflowEnvironment()
	var sequence []string
	prereqRuns := 0
	primaryRuns := 0
	aRuns := 0
	env.RegisterActivityWithOptions(func(_ context.Context, task StepTask) (Result, error) {
		if task.RecoveryAttempt > 0 {
			sequence = append(sequence, fmt.Sprintf("recover:%d:%s", task.RecoveryAttempt, task.Step.Assignment))
			if task.Step.Assignment == "primary" {
				primaryRuns++
				return Result{Passed: true, Detail: "Ran primary recovery"}, nil
			}
			if task.Step.Assignment == "A" {
				aRuns++
				return Result{Passed: true, Detail: "Ran fallback A"}, nil
			}
			t.Errorf("unexpected remedy %q", task.Step.Assignment)
		}
		sequence = append(sequence, "step:"+task.Step.ID)
		if task.Step.ID == "pre" {
			prereqRuns++
			switch prereqRuns {
			case 1:
				return Result{Passed: false, Detail: "Initial failure"}, nil
			case 2:
				return Result{Passed: false, Detail: "Still failing after primary", NextRecoveryAssignment: "A"}, nil
			}
		}
		return Result{Passed: true, Detail: "Passed"}, nil
	}, activity.RegisterOptions{Name: "cockpit.run-step"})

	plan := Plan{Fingerprint: "fp-no-repeat-passed", Steps: []Step{
		{ID: "pre", Title: "Check env", Agent: "Codex", Assignment: "Check env", CompletionCondition: "Ready", Prerequisite: true,
			Recovery: &StepRecovery{Assignment: "primary", MaxAttempts: 3}},
		{ID: "dep", Title: "Run task", Agent: "Codex", Assignment: "Work", CompletionCondition: "Done"},
	}}
	env.RegisterDelayedCallback(func() { env.SignalWorkflow("approve", Start{Fingerprint: "fp-no-repeat-passed", Step: 0}) }, time.Second)

	env.ExecuteWorkflow(Execute, plan)
	if err := env.GetWorkflowError(); err != nil {
		t.Fatal(err)
	}
	var state State
	if err := env.GetWorkflowResult(&state); err != nil {
		t.Fatal(err)
	}
	want := []string{"step:pre", "recover:1:primary", "step:pre", "recover:2:A", "step:pre", "step:dep"}
	if !reflect.DeepEqual(sequence, want) {
		t.Fatalf("unexpected sequence: got %v, want %v", sequence, want)
	}
	if primaryRuns != 1 || aRuns != 1 {
		t.Fatalf("expected each remedy to run once, got primary=%d A=%d", primaryRuns, aRuns)
	}
	if state.Status != "finished" || len(state.Results) != 6 {
		t.Fatalf("unexpected final state: %+v", state)
	}
}

func TestPassedPrimaryRemedyNotRepeatedWhenRecheckHasNoNewRemedy(t *testing.T) {
	var suite testsuite.WorkflowTestSuite
	env := suite.NewTestWorkflowEnvironment()
	var sequence []string
	prereqRuns := 0
	env.RegisterActivityWithOptions(func(_ context.Context, task StepTask) (Result, error) {
		if task.RecoveryAttempt > 0 {
			sequence = append(sequence, fmt.Sprintf("recover:%d:%s", task.RecoveryAttempt, task.Step.Assignment))
			return Result{Passed: true, Detail: "Ran primary"}, nil
		}
		sequence = append(sequence, "step:"+task.Step.ID)
		prereqRuns++
		if prereqRuns == 1 {
			return Result{Passed: false, Detail: "Failed first"}, nil
		}
		return Result{Passed: false, Detail: "Recheck still failed", NeededInput: "Manual fix needed"}, nil
	}, activity.RegisterOptions{Name: "cockpit.run-step"})

	plan := Plan{Fingerprint: "fp-no-repeat-static", Steps: []Step{
		{ID: "pre", Title: "Check env", Agent: "Codex", Assignment: "Check env", CompletionCondition: "Ready", Prerequisite: true,
			Recovery: &StepRecovery{Assignment: "primary", MaxAttempts: 3}},
		{ID: "dep", Title: "Run task", Agent: "Codex", Assignment: "Work", CompletionCondition: "Done"},
	}}
	env.RegisterDelayedCallback(func() { env.SignalWorkflow("approve", Start{Fingerprint: "fp-no-repeat-static", Step: 0}) }, time.Second)
	var paused State
	env.RegisterDelayedCallback(func() {
		if value, err := env.QueryWorkflow("state"); err != nil || value.Get(&paused) != nil {
			t.Errorf("query failed: %v", err)
		}
		env.SignalWorkflow("control", "stop")
	}, 2*time.Second)

	env.ExecuteWorkflow(Execute, plan)
	if err := env.GetWorkflowError(); err != nil {
		t.Fatal(err)
	}
	want := []string{"step:pre", "recover:1:primary", "step:pre"}
	if !reflect.DeepEqual(sequence, want) {
		t.Fatalf("primary remedy must not repeat after passing when recheck fails with no new remedy: got %v, want %v", sequence, want)
	}
	if paused.Status != "paused" || paused.RecoveryAttempts != 1 || paused.NeededInput != "Manual fix needed" {
		t.Fatalf("expected paused state after recheck failure, got %+v", paused)
	}
}

func TestRecoveryAttemptPauseForOwnerStopsFallbackLoop(t *testing.T) {
	var suite testsuite.WorkflowTestSuite
	env := suite.NewTestWorkflowEnvironment()
	var sequence []string
	env.RegisterActivityWithOptions(func(_ context.Context, task StepTask) (Result, error) {
		if task.RecoveryAttempt > 0 {
			sequence = append(sequence, fmt.Sprintf("recover:%d:%s", task.RecoveryAttempt, task.Step.Assignment))
			return Result{
				Passed:                 false,
				Detail:                 "Recovery hit permission prompt",
				NeededInput:            "Approve permission",
				PauseForOwner:          true,
				NextRecoveryAssignment: "Fallback should not run",
			}, nil
		}
		sequence = append(sequence, "step:"+task.Step.ID)
		return Result{Passed: false, Detail: "Prereq failed"}, nil
	}, activity.RegisterOptions{Name: "cockpit.run-step"})

	plan := Plan{Fingerprint: "fp-rec-pause", Steps: []Step{
		{ID: "pre", Title: "Check prereq", Agent: "Codex", Assignment: "Check", CompletionCondition: "Ok", Prerequisite: true,
			Recovery: &StepRecovery{Assignment: "primary", MaxAttempts: 3}},
		{ID: "dep", Title: "Work", Agent: "Codex", Assignment: "Work", CompletionCondition: "Done"},
	}}
	env.RegisterDelayedCallback(func() { env.SignalWorkflow("approve", Start{Fingerprint: "fp-rec-pause", Step: 0}) }, time.Second)
	var paused State
	env.RegisterDelayedCallback(func() {
		if value, err := env.QueryWorkflow("state"); err != nil || value.Get(&paused) != nil {
			t.Errorf("query failed: %v", err)
		}
		env.SignalWorkflow("control", "stop")
	}, 2*time.Second)

	env.ExecuteWorkflow(Execute, plan)
	if err := env.GetWorkflowError(); err != nil {
		t.Fatal(err)
	}
	want := []string{"step:pre", "recover:1:primary"}
	if !reflect.DeepEqual(sequence, want) {
		t.Fatalf("recovery loop must stop immediately when recResult.PauseForOwner is true: got %v, want %v", sequence, want)
	}
	if paused.Status != "paused" || paused.RecoveryAttempts != 1 || paused.NeededInput != "Approve permission" {
		t.Fatalf("expected paused state for owner after recovery PauseForOwner, got %+v", paused)
	}
}

func TestFinalStepRecoverableMissingCriterionGathersReadOnlyEvidenceAndRechecks(t *testing.T) {
	var suite testsuite.WorkflowTestSuite
	env := suite.NewTestWorkflowEnvironment()
	var sequence []string
	verifyRuns := 0
	env.RegisterActivityWithOptions(func(_ context.Context, task StepTask) (Result, error) {
		if task.RecoveryAttempt > 0 {
			sequence = append(sequence, fmt.Sprintf("recover:%d:ro=%t:%s", task.RecoveryAttempt, task.RecoveryReadOnly, task.Step.Assignment))
			if task.IsFinalStep {
				t.Errorf("recovery task must not have IsFinalStep=true")
			}
			if !task.RecoveryReadOnly {
				t.Errorf("expected read-only recovery task, got RecoveryReadOnly=false")
			}
			wantTitle := "Recover final verification: Final verification (attempt 1/3)"
			if task.Step.Title != wantTitle {
				t.Errorf("unexpected recovery title: got %q, want %q", task.Step.Title, wantTitle)
			}
			wantCond := `Gap resolved so final verification "Final verification" can be re-checked.`
			if task.Step.CompletionCondition != wantCond {
				t.Errorf("unexpected recovery completion condition: got %q, want %q", task.Step.CompletionCondition, wantCond)
			}
			if len(task.PriorResults) != 2 {
				t.Errorf("expected earlier completed step + failed final step in PriorResults, got %+v", task.PriorResults)
			}
			return Result{Passed: true, Detail: "Collected read-only logs for criterion 2"}, nil
		}
		sequence = append(sequence, "step:"+task.Step.ID)
		if task.Step.ID == "impl" {
			return Result{Passed: true, Detail: "Implemented feature", Build: "build-42"}, nil
		}
		if task.Step.ID == "verify" {
			verifyRuns++
			if !task.IsFinalStep || task.RecoveryAttempt != 0 || task.RecoveryReadOnly {
				t.Errorf("final verification step task fields invalid on run %d: IsFinalStep=%t RecoveryAttempt=%d RecoveryReadOnly=%t",
					verifyRuns, task.IsFinalStep, task.RecoveryAttempt, task.RecoveryReadOnly)
			}
			if !task.ContinuesAfterFailure {
				t.Errorf("non-prerequisite final step must preserve ContinuesAfterFailure=true before execution")
			}
			if verifyRuns == 1 {
				return Result{
					Passed:                 false,
					Detail:                 "Missing evidence for criterion 2",
					NextRecoveryAssignment: "Collect read-only telemetry for criterion 2",
					NextRecoveryReadOnly:   true,
				}, nil
			}
			if len(task.PriorResults) != 3 {
				t.Errorf("final recheck did not receive prior recovery evidence: %+v", task.PriorResults)
			}
			return Result{Passed: true, Detail: "All criteria met"}, nil
		}
		return Result{Passed: true}, nil
	}, activity.RegisterOptions{Name: "cockpit.run-step"})

	plan := Plan{Fingerprint: "fp-final-ro", Steps: []Step{
		{ID: "impl", Title: "Implement change", Agent: "Codex", Assignment: "Implement", CompletionCondition: "Implemented"},
		{ID: "verify", Title: "Final verification", Agent: "Codex", Assignment: "Verify all criteria", CompletionCondition: "All criteria met"},
	}}
	env.RegisterDelayedCallback(func() { env.SignalWorkflow("approve", Start{Fingerprint: "fp-final-ro", Step: 0}) }, time.Second)

	env.ExecuteWorkflow(Execute, plan)
	if err := env.GetWorkflowError(); err != nil {
		t.Fatal(err)
	}
	var state State
	if err := env.GetWorkflowResult(&state); err != nil {
		t.Fatal(err)
	}
	want := []string{
		"step:impl",
		"step:verify",
		"recover:1:ro=true:Collect read-only telemetry for criterion 2",
		"step:verify",
	}
	if !reflect.DeepEqual(sequence, want) {
		t.Fatalf("unexpected final-step read-only continuation sequence: got %v, want %v", sequence, want)
	}
	if state.Status != "finished" || len(state.Results) != 4 {
		t.Fatalf("unexpected final state: %+v", state)
	}
	if state.Results[0].StepID != "impl" || !state.Results[0].Result.Passed || state.Results[0].Result.Build != "build-42" {
		t.Fatalf("earlier completed step result did not survive: %+v", state.Results[0])
	}
	if state.Results[1].Result.Passed || state.Results[1].Result.ContinuedAfterFailure {
		t.Fatalf("failed final step requesting continuation must not be marked ContinuedAfterFailure: %+v", state.Results[1])
	}
	if state.Results[2].Result.RecoveryAttempt != 1 || !state.Results[2].Result.Passed || !state.Results[3].Result.Passed {
		t.Fatalf("unexpected recovery and recheck results: %+v", state.Results)
	}
}

func TestFinalStepAuthorizedRepairThenRecheck(t *testing.T) {
	var suite testsuite.WorkflowTestSuite
	env := suite.NewTestWorkflowEnvironment()
	var sequence []string
	verifyRuns := 0
	env.RegisterActivityWithOptions(func(_ context.Context, task StepTask) (Result, error) {
		if task.RecoveryAttempt > 0 {
			sequence = append(sequence, fmt.Sprintf("recover:%d:ro=%t:%s", task.RecoveryAttempt, task.RecoveryReadOnly, task.Step.Assignment))
			if task.RecoveryReadOnly {
				t.Errorf("expected repair recovery with RecoveryReadOnly=false")
			}
			if task.IsFinalStep {
				t.Errorf("recovery task must not have IsFinalStep=true")
			}
			return Result{Passed: true, Detail: "Repaired stale fixture"}, nil
		}
		sequence = append(sequence, "step:"+task.Step.ID)
		if task.Step.ID == "verify" {
			verifyRuns++
			if verifyRuns == 1 {
				return Result{
					Passed:                 false,
					Detail:                 "Smoke test failed due to stale fixture",
					NextRecoveryAssignment: "Update stale fixture and re-run build",
					NextRecoveryReadOnly:   false,
				}, nil
			}
			if !task.IsFinalStep || task.RecoveryAttempt != 0 || task.RecoveryReadOnly {
				t.Errorf("unexpected task fields on final recheck: %+v", task)
			}
		}
		return Result{Passed: true, Detail: "Passed"}, nil
	}, activity.RegisterOptions{Name: "cockpit.run-step"})

	plan := Plan{Fingerprint: "fp-final-repair", Steps: []Step{
		{ID: "impl", Title: "Implement", Agent: "Codex", Assignment: "Implement", CompletionCondition: "Done"},
		{ID: "verify", Title: "Final verification", Agent: "Codex", Assignment: "Verify", CompletionCondition: "All green"},
	}}
	env.RegisterDelayedCallback(func() { env.SignalWorkflow("approve", Start{Fingerprint: "fp-final-repair", Step: 0}) }, time.Second)

	env.ExecuteWorkflow(Execute, plan)
	if err := env.GetWorkflowError(); err != nil {
		t.Fatal(err)
	}
	var state State
	if err := env.GetWorkflowResult(&state); err != nil {
		t.Fatal(err)
	}
	want := []string{
		"step:impl",
		"step:verify",
		"recover:1:ro=false:Update stale fixture and re-run build",
		"step:verify",
	}
	if !reflect.DeepEqual(sequence, want) {
		t.Fatalf("unexpected final-step repair sequence: got %v, want %v", sequence, want)
	}
	if state.Status != "finished" || state.Fingerprint != "fp-final-repair" || len(state.Results) != 4 {
		t.Fatalf("unexpected final state: %+v", state)
	}
	for _, entry := range state.Results {
		if entry.PlanFingerprint != "fp-final-repair" {
			t.Fatalf("expected all entries to remain in same workflow fingerprint, got %+v", entry)
		}
	}
}

func TestFinalStepPauseForOwnerWriteApprovalAndReplanResumesSameWorkflow(t *testing.T) {
	var suite testsuite.WorkflowTestSuite
	env := suite.NewTestWorkflowEnvironment()
	var sequence []string
	env.RegisterActivityWithOptions(func(_ context.Context, task StepTask) (Result, error) {
		if task.RecoveryAttempt > 0 {
			t.Errorf("recovery must not run when final step requests PauseForOwner")
		}
		sequence = append(sequence, task.Step.ID+":"+task.PlanFingerprint)
		if task.Step.ID == "impl" {
			return Result{Passed: true, Detail: "Analysis complete", Build: "build-orig"}, nil
		}
		if task.Step.ID == "verify" && task.PlanFingerprint == "fp-orig" {
			if !task.IsFinalStep || !task.ContinuesAfterFailure {
				t.Errorf("unexpected task fields on initial final verification: %+v", task)
			}
			return Result{
				Passed:        false,
				Detail:        "Repair requires write approval outside read-only plan",
				FailureCause:  "write_approval_required",
				NeededInput:   "Approve write step to apply patch",
				PauseForOwner: true,
			}, nil
		}
		if task.Step.ID == "write-fix" {
			if task.IsFinalStep || len(task.PriorResults) != 2 || task.PriorResults[0].PlanFingerprint != "fp-orig" {
				t.Errorf("approved write step did not receive preserved prior results: %+v", task)
			}
			return Result{Passed: true, Detail: "Applied approved write fix"}, nil
		}
		if task.Step.ID == "verify" && task.PlanFingerprint == "fp-revised" {
			if !task.IsFinalStep || len(task.PriorResults) != 3 {
				t.Errorf("revised final step did not receive full history: %+v", task)
			}
			return Result{Passed: true, Detail: "All criteria verified"}, nil
		}
		return Result{Passed: true}, nil
	}, activity.RegisterOptions{Name: "cockpit.run-step"})

	initial := Plan{Fingerprint: "fp-orig", Steps: []Step{
		{ID: "impl", Title: "Audit", Agent: "Codex", Assignment: "Audit codebase", CompletionCondition: "Audit ready"},
		{ID: "verify", Title: "Final verification", Agent: "Codex", Assignment: "Verify criteria", CompletionCondition: "All criteria met"},
	}}
	revised := Plan{Fingerprint: "fp-revised", Steps: []Step{
		{ID: "impl", Title: "Audit", Agent: "Codex", Assignment: "Audit codebase", CompletionCondition: "Audit ready"},
		{ID: "write-fix", Title: "Apply approved patch", Agent: "Codex", Assignment: "Patch config", CompletionCondition: "Patched"},
		{ID: "verify", Title: "Final verification", Agent: "Codex", Assignment: "Verify criteria", CompletionCondition: "All criteria met"},
	}}

	env.RegisterDelayedCallback(func() { env.SignalWorkflow("approve", Start{Fingerprint: "fp-orig", Step: 0}) }, time.Second)
	var paused State
	env.RegisterDelayedCallback(func() {
		if value, err := env.QueryWorkflow("state"); err != nil || value.Get(&paused) != nil {
			t.Errorf("query failed: %v", err)
		}
		env.SignalWorkflow("replan", Revision{ExpectedFingerprint: "fp-orig", Plan: revised, Step: 1})
	}, 2*time.Second)

	env.ExecuteWorkflow(Execute, initial)
	if err := env.GetWorkflowError(); err != nil {
		t.Fatal(err)
	}
	var state State
	if err := env.GetWorkflowResult(&state); err != nil {
		t.Fatal(err)
	}
	if paused.Status != "paused" || paused.Current != 1 || paused.Fingerprint != "fp-orig" ||
		paused.NeededInput != "Approve write step to apply patch" || len(paused.Results) != 2 ||
		paused.Results[0].StepID != "impl" || !paused.Results[0].Result.Passed || paused.Results[1].Result.ContinuedAfterFailure {
		t.Fatalf("final step PauseForOwner must pause workflow with earlier results preserved, got %+v", paused)
	}
	want := []string{"impl:fp-orig", "verify:fp-orig", "write-fix:fp-revised", "verify:fp-revised"}
	if !reflect.DeepEqual(sequence, want) {
		t.Fatalf("unexpected execution order across replan: got %v, want %v", sequence, want)
	}
	if state.Status != "finished" || state.Fingerprint != "fp-revised" || len(state.Results) != 4 {
		t.Fatalf("unexpected final state after replan: %+v", state)
	}
	if state.Results[0].PlanFingerprint != "fp-orig" || state.Results[0].Result.Build != "build-orig" ||
		state.Results[1].PlanFingerprint != "fp-orig" || !state.Results[1].Result.PauseForOwner ||
		state.Results[1].Result.FailureCause != "write_approval_required" ||
		state.Results[2].PlanFingerprint != "fp-revised" || state.Results[3].PlanFingerprint != "fp-revised" {
		t.Fatalf("original results or fingerprints were not preserved: %+v", state.Results)
	}
}

func TestRunStartedBeforeFinalVerificationContinuationKeepsLegacyBehavior(t *testing.T) {
	var suite testsuite.WorkflowTestSuite
	env := suite.NewTestWorkflowEnvironment()
	env.OnGetVersion(finalVerificationContinuationV1, workflow.DefaultVersion, 1).Return(workflow.DefaultVersion)
	var sequence []string
	prereqRuns := 0
	env.RegisterActivityWithOptions(func(_ context.Context, task StepTask) (Result, error) {
		if task.RecoveryAttempt > 0 {
			sequence = append(sequence, fmt.Sprintf("recover:%d:%s", task.RecoveryAttempt, task.Step.Assignment))
			if task.RecoveryReadOnly {
				t.Errorf("legacy version must not set RecoveryReadOnly")
			}
			return Result{Passed: true, Detail: "Legacy recovery succeeded"}, nil
		}
		sequence = append(sequence, "step:"+task.Step.ID)
		if task.Step.ID == "pre" {
			prereqRuns++
			if prereqRuns == 1 {
				return Result{
					Passed:        false,
					Detail:        "Transient auth blip",
					FailureCause:  "authentication_required",
					PauseForOwner: true,
				}, nil
			}
			return Result{Passed: true, Detail: "Prerequisite ok"}, nil
		}
		return Result{
			Passed:                 false,
			Detail:                 "Missing final criterion",
			NextRecoveryAssignment: "Collect read-only evidence",
			NextRecoveryReadOnly:   true,
			PauseForOwner:          true,
		}, nil
	}, activity.RegisterOptions{Name: "cockpit.run-step"})

	plan := Plan{Fingerprint: "fp-legacy-final", Steps: []Step{
		{ID: "pre", Title: "Check prereq", Agent: "Codex", Assignment: "Check", CompletionCondition: "Ok", Prerequisite: true,
			Recovery: &StepRecovery{Assignment: "Legacy remedy", MaxAttempts: 2}},
		{ID: "verify", Title: "Final verification", Agent: "Codex", Assignment: "Verify", CompletionCondition: "All criteria met"},
	}}
	env.RegisterDelayedCallback(func() { env.SignalWorkflow("approve", Start{Fingerprint: "fp-legacy-final", Step: 0}) }, time.Second)

	env.ExecuteWorkflow(Execute, plan)
	if err := env.GetWorkflowError(); err != nil {
		t.Fatal(err)
	}
	var state State
	if err := env.GetWorkflowResult(&state); err != nil {
		t.Fatal(err)
	}
	want := []string{"step:pre", "recover:1:Legacy remedy", "step:pre", "step:verify"}
	if !reflect.DeepEqual(sequence, want) {
		t.Fatalf("legacy workflow must keep pre-finalVerificationContinuationV1 behavior: got %v, want %v", sequence, want)
	}
	if state.Status != "finished" || len(state.Results) != 4 || state.Results[3].Result.Passed || !state.Results[3].Result.ContinuedAfterFailure {
		t.Fatalf("legacy non-prerequisite final step must record ContinuedAfterFailure and finish: %+v", state)
	}
}

// laterRevisionRun runs a plan whose second step asks for the owner while a revision starting after it arrives, and returns the
// state queried once the step ended, the steps called and the final state.
func laterRevisionRun(t *testing.T, legacy bool) (State, []string, State) {
	var suite testsuite.WorkflowTestSuite
	env := suite.NewTestWorkflowEnvironment()
	if legacy {
		env.OnGetVersion(laterRevisionAfterFailureV1, workflow.DefaultVersion, 1).Return(workflow.DefaultVersion)
	}
	release := make(chan struct{})
	var called []string
	env.RegisterActivityWithOptions(func(_ context.Context, task StepTask) (Result, error) {
		called = append(called, task.Step.ID+":"+task.PlanFingerprint)
		if task.Step.ID == "decide" {
			<-release
			return Result{Passed: false, Detail: "Needs the owner's approval", PauseForOwner: true}, nil
		}
		return Result{Passed: true}, nil
	}, activity.RegisterOptions{Name: "cockpit.run-step"})
	steps := []Step{
		{ID: "build", Title: "Build", Agent: "Codex", Assignment: "Work", CompletionCondition: "Done"},
		{ID: "decide", Title: "Decide", Agent: "Codex", Assignment: "Work", CompletionCondition: "Done"},
		{ID: "publish", Title: "Publish", Agent: "Codex", Assignment: "Work", CompletionCondition: "Done"},
	}
	old := Plan{Fingerprint: "old-plan", Steps: steps}
	next := Plan{Fingerprint: "new-plan", Steps: append(append([]Step{}, steps[:2]...),
		Step{ID: "privacy", Title: "Privacy page", Agent: "Codex", Assignment: "Write it", CompletionCondition: "Done"}, steps[2])}
	var paused State
	env.RegisterDelayedCallback(func() { env.SignalWorkflow("approve", Start{Fingerprint: "old-plan", Step: 0}) }, time.Second)
	env.RegisterDelayedCallback(func() { env.SignalWorkflow("replan", Revision{ExpectedFingerprint: "old-plan", Plan: next, Step: 2}) }, 2*time.Second)
	env.RegisterDelayedCallback(func() { close(release) }, 3*time.Second)
	env.RegisterDelayedCallback(func() {
		value, err := env.QueryWorkflow("state")
		if err == nil {
			_ = value.Get(&paused)
		}
		env.SignalWorkflow("control", "stop")
	}, 4*time.Second)
	env.ExecuteWorkflow(Execute, old)
	if err := env.GetWorkflowError(); err != nil {
		t.Fatal(err)
	}
	var final State
	if err := env.GetWorkflowResult(&final); err != nil {
		t.Fatal(err)
	}
	return paused, called, final
}

// A revision accepted while a step ran covers the steps after it; when that step fails, the run pauses on the failure (for the
// supervisor or the owner to decide) and the revision is withdrawn instead of skipping the failed step.
func TestLaterRevisionDoesNotSkipAFailedStep(t *testing.T) {
	paused, called, final := laterRevisionRun(t, false)
	if paused.Status != "paused" || paused.Current != 1 || paused.Fingerprint != "old-plan" || paused.PendingFingerprint != "" {
		t.Fatalf("the failed step was not kept, or the revision stayed pending: %+v", paused)
	}
	if want := []string{"build:old-plan", "decide:old-plan"}; !reflect.DeepEqual(called, want) || final.Status != "stopped" {
		t.Fatalf("calls %v (want %v), final %+v", called, want, final)
	}
}

// A run started before the change keeps applying such a revision, so that its history replays as it was written.
func TestLaterRevisionLegacyRunAppliesIt(t *testing.T) {
	_, called, _ := laterRevisionRun(t, true)
	if want := []string{"build:old-plan", "decide:old-plan", "privacy:new-plan", "publish:new-plan"}; !reflect.DeepEqual(called, want) {
		t.Fatalf("legacy run: calls %v, want %v", called, want)
	}
}

// recoveringRevisionRun runs build → decide (a prerequisite with a recovery) → publish. The first attempt of decide fails without an
// owner pause; a revision starting after decide is accepted while the first attempt runs (duringRecovery false) or while its recovery
// runs (duringRecovery true); the recovery fails. It returns the state at the pause and the activities called.
func recoveringRevisionRun(t *testing.T, duringRecovery bool) (State, []string) {
	var suite testsuite.WorkflowTestSuite
	env := suite.NewTestWorkflowEnvironment()
	release := make(chan struct{})
	var called []string
	env.RegisterActivityWithOptions(func(_ context.Context, task StepTask) (Result, error) {
		called = append(called, fmt.Sprintf("%s:%s:%d", task.Step.ID, task.PlanFingerprint, task.RecoveryAttempt))
		if task.Step.ID != "decide" {
			return Result{Passed: true}, nil
		}
		if (task.RecoveryAttempt > 0) == duringRecovery {
			<-release
		}
		return Result{Passed: false, Detail: "The hosting project is not ready"}, nil
	}, activity.RegisterOptions{Name: "cockpit.run-step"})
	steps := []Step{
		{ID: "build", Title: "Build", Agent: "Codex", Assignment: "Work", CompletionCondition: "Done"},
		{ID: "decide", Title: "Prepare hosting", Agent: "Codex", Assignment: "Work", CompletionCondition: "Done", Prerequisite: true,
			Recovery: &StepRecovery{Assignment: "Fix the hosting project", MaxAttempts: 1}},
		{ID: "publish", Title: "Publish", Agent: "Codex", Assignment: "Work", CompletionCondition: "Done"},
	}
	old := Plan{Fingerprint: "old-plan", Steps: steps}
	next := Plan{Fingerprint: "new-plan", Steps: append(append([]Step{}, steps[:2]...),
		Step{ID: "privacy", Title: "Privacy page", Agent: "Codex", Assignment: "Write it", CompletionCondition: "Done"}, steps[2])}
	var paused State
	env.RegisterDelayedCallback(func() { env.SignalWorkflow("approve", Start{Fingerprint: "old-plan", Step: 0}) }, time.Second)
	env.RegisterDelayedCallback(func() { env.SignalWorkflow("replan", Revision{ExpectedFingerprint: "old-plan", Plan: next, Step: 2}) }, 2*time.Second)
	env.RegisterDelayedCallback(func() { close(release) }, 3*time.Second)
	env.RegisterDelayedCallback(func() {
		value, err := env.QueryWorkflow("state")
		if err == nil {
			_ = value.Get(&paused)
		}
		env.SignalWorkflow("control", "stop")
	}, 4*time.Second)
	env.ExecuteWorkflow(Execute, old)
	if err := env.GetWorkflowError(); err != nil {
		t.Fatal(err)
	}
	return paused, called
}

// A revision that waits for the step boundary still holds a failed prerequisite's recovery back (the host records the pause): the
// run waits at the step and the revision is withdrawn, with no recovery run and no later step.
func TestLaterRevisionHoldsRecoveryBackAndIsWithdrawn(t *testing.T) {
	paused, called := recoveringRevisionRun(t, false)
	if paused.Status != "paused" || paused.Current != 1 || paused.Fingerprint != "old-plan" || paused.PendingFingerprint != "" {
		t.Fatalf("the failed prerequisite was not kept, or the revision stayed pending: %+v", paused)
	}
	if want := []string{"build:old-plan:0", "decide:old-plan:0"}; !reflect.DeepEqual(called, want) {
		t.Fatalf("calls %v, want %v", called, want)
	}
}

// A revision accepted while the recovery ran is withdrawn when the recovery fails too: the failed prerequisite is never skipped.
func TestLaterRevisionDuringRecoveryIsWithdrawn(t *testing.T) {
	paused, called := recoveringRevisionRun(t, true)
	if paused.Status != "paused" || paused.Current != 1 || paused.Fingerprint != "old-plan" || paused.PendingFingerprint != "" {
		t.Fatalf("the failed prerequisite was not kept, or the revision stayed pending: %+v", paused)
	}
	if want := []string{"build:old-plan:0", "decide:old-plan:0", "decide:old-plan:1"}; !reflect.DeepEqual(called, want) {
		t.Fatalf("calls %v, want %v", called, want)
	}
}
