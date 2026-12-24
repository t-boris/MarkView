package cockpit

import (
	"context"
	"errors"
	"sync/atomic"
	"testing"
	"time"

	"go.temporal.io/sdk/activity"
	"go.temporal.io/sdk/testsuite"
	"go.temporal.io/sdk/worker"
)

// unavailableOnce fails the first run of the prerequisite and checks what the third call is handed.
func unavailableOnce(t *testing.T, calls *atomic.Int32) stepActivity {
	return func(_ context.Context, task StepTask) (Result, error) {
		n := calls.Add(1)
		if n == 3 && (task.PlanFingerprint != "reviewed" || len(task.PriorResults) != 2) {
			t.Error("the next agent did not receive prior results and their plan")
		}
		if task.Step.Prerequisite && n == 1 {
			return Result{Passed: false, Detail: "unavailable"}, nil
		}
		return Result{Passed: true, Detail: "done", Build: "build-1"}, nil
	}
}

func TestApprovalAndPrerequisiteRetry(t *testing.T) {
	var calls atomic.Int32
	env := newStepEnv(unavailableOnce(t, &calls))
	approveFirstStep(env, "wrong", time.Second)
	env.RegisterDelayedCallback(func() {
		if calls.Load() != 0 {
			t.Error("activity ran without matching approval")
		}
		env.SignalWorkflow("approve", Start{Fingerprint: "reviewed", Step: 0})
	}, 2*time.Second)
	controlAt(env, "retry", 3*time.Second)
	env.ExecuteWorkflow(Execute, Plan{Fingerprint: "reviewed", Steps: []Step{
		{ID: "pre", Title: "Step", Agent: "Codex", Assignment: "Check", CompletionCondition: "Done", Prerequisite: true},
		{ID: "work", Title: "Step", Agent: "Claude", Assignment: "Do work", CompletionCondition: "Done"},
	}})
	state := finish(t, env)
	requireEnded(t, state, "finished", 3)
	if calls.Load() != 3 || state.Results[0].Result.Passed {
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
	var calls, cancelled atomic.Int32
	release := make(chan struct{})
	defer close(release)
	env := newStepEnv(func(ctx context.Context, _ StepTask) (Result, error) {
		calls.Add(1)
		return holdUntilCancelled(ctx, release)
	})
	env.SetWorkerOptions(worker.Options{MaxHeartbeatThrottleInterval: time.Millisecond})
	env.SetOnActivityCanceledListener(func(*activity.Info) { cancelled.Add(1) })
	approveFirstStep(env, "x", time.Second)
	controlAt(env, "pause", 2*time.Second)
	controlAt(env, "resume", 3*time.Second)
	controlAt(env, "stop", 4*time.Second)
	env.ExecuteWorkflow(Execute, Plan{Fingerprint: "x", Steps: []Step{{ID: "one", Title: "Step", Agent: "Codex", Assignment: "Work", CompletionCondition: "Done"}}})
	state := finish(t, env)
	if calls.Load() != 1 || cancelled.Load() != 1 || state.Status != "stopped" {
		t.Fatalf("active step was not interrupted exactly once: %+v, calls %d, cancellations %d", state, calls.Load(), cancelled.Load())
	}
}

func TestContinuationCarriesInterruptedEvidence(t *testing.T) {
	var received []Entry
	env := newStepEnv(func(_ context.Context, task StepTask) (Result, error) {
		received = task.PriorResults
		return Result{Passed: true}, nil
	})
	partial := Result{Interrupted: true, Detail: "partial", Progress: &Progress{PassNumber: 1, Activity: "changed"}}
	plan := planOf("resume", codexStep("step", "Continue", "Work", "Done"))
	plan.InitialResults = []Entry{{StepID: "earlier", PlanFingerprint: "old", Result: partial}}
	runApproved(t, env, plan)
	if len(received) != 1 || !received[0].Result.Interrupted || received[0].Result.Progress == nil || received[0].Result.Progress.Activity != "changed" {
		t.Fatalf("continuation lost interrupted evidence: %+v", received)
	}
}

func requireQAEvidence(t *testing.T, prior []Entry) {
	if len(prior) != 1 || prior[0].Result.Passed || prior[0].Result.Detail != "QA blocked at n3" {
		t.Error("the next step did not receive the failed step's result")
	}
}

// failedQAAndCI fails the QA step and the CI gate, and checks what each step is told and handed.
func failedQAAndCI(t *testing.T, sequence *[]string) stepActivity {
	return func(_ context.Context, task StepTask) (Result, error) {
		*sequence = append(*sequence, task.Step.ID)
		if task.ContinuesAfterFailure != (task.Step.ID != "gate") {
			t.Errorf("the host must learn before step %s whether a failure stops the run", task.Step.ID)
		}
		switch task.Step.ID {
		case "qa":
			// A host that claims the run goes on is not trusted: the workflow decides.
			return Result{Passed: false, Detail: "QA blocked at n3", NeededInput: "Open application A"}, nil
		case "gate":
			return Result{Passed: false, Detail: "CI is red", ContinuedAfterFailure: true}, nil
		case "fix":
			requireQAEvidence(t, task.PriorResults)
		}
		return Result{Passed: true, Detail: "Fixed"}, nil
	}
}

func requireStoppedAtGate(t *testing.T, paused, state State, sequence []string) {
	t.Helper()
	pausedAtGate := paused.Status == "paused" && paused.Current == 2
	if !pausedAtGate || state.Status != "stopped" || state.Current != 2 || len(sequence) != 3 || sequence[0] != "qa" || sequence[1] != "fix" || sequence[2] != "gate" {
		t.Fatalf("a failed step that is not a prerequisite must not stop the run, a failed prerequisite must: %+v, sequence %v", state, sequence)
	}
}

func requireFailureKeptInResults(t *testing.T, results []Entry) {
	t.Helper()
	if len(results) != 3 || results[0].Result.Passed || results[0].Result.NeededInput != "Open application A" ||
		!results[0].Result.ContinuedAfterFailure || !results[1].Result.Passed || results[2].Result.ContinuedAfterFailure {
		t.Fatalf("the failure must stay in the results, marked as gone past: %+v", results)
	}
}

func TestFailedNonPrerequisiteStepIsRecordedAndTheRunGoesOn(t *testing.T) {
	var sequence []string
	env := newStepEnv(failedQAAndCI(t, &sequence))

	plan := planOf("fp-nonpre",
		codexStep("qa", "Discovery QA", "Run QA", "Every branch reported"),
		codexStep("fix", "Fix what QA found", "Fix", "Fixed"),
		prerequisite(codexStep("gate", "CI", "Check CI", "Green")))
	var paused State
	inspectAt(t, env, 2*time.Second, &paused, "stop")

	state := runApproved(t, env, plan)
	requireStoppedAtGate(t, paused, state, sequence)
	requireFailureKeptInResults(t, state.Results)
	if state.Reason != "CI is red" {
		t.Fatalf("the run pauses on the prerequisite with its reason: %+v", state)
	}
}
