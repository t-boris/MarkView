package cockpit

import (
	"context"
	"fmt"
	"reflect"
	"sync/atomic"
	"testing"
	"time"

	"go.temporal.io/sdk/activity"
	"go.temporal.io/sdk/testsuite"
	"go.temporal.io/sdk/workflow"
)

func requireRevisionAtBoundary(t *testing.T, state State, called []string) {
	t.Helper()
	if len(called) != 2 || called[0] != "old:old-plan" || called[1] != "new:new-plan" || len(state.Results) != 2 ||
		state.Results[0].PlanFingerprint != "old-plan" || state.Results[1].PlanFingerprint != "new-plan" || state.Fingerprint != "new-plan" {
		t.Fatalf("revision did not apply at the boundary: %+v, calls %v", state, called)
	}
}

func TestApprovedRevisionWaitsForStepBoundary(t *testing.T) {
	release := make(chan struct{})
	var called []string
	env := newStepEnv(func(_ context.Context, task StepTask) (Result, error) {
		called = append(called, task.Step.ID+":"+task.PlanFingerprint)
		if task.Step.ID == "old" {
			<-release
		}
		return Result{Passed: true}, nil
	})
	old := planOf("old-plan", codexStep("old", "Old", "Work", "Done"), codexStep("obsolete", "Obsolete", "Work", "Done"))
	next := planOf("new-plan", codexStep("new", "New", "New work", "Done"))
	approveFirstStep(env, "old-plan", time.Second)
	env.RegisterDelayedCallback(func() { env.SignalWorkflow("replan", Revision{ExpectedFingerprint: "wrong", Plan: next, Step: 0}) }, 1500*time.Millisecond)
	env.RegisterDelayedCallback(func() { env.SignalWorkflow("replan", Revision{ExpectedFingerprint: "old-plan", Plan: next, Step: 0}) }, 2*time.Second)
	env.RegisterDelayedCallback(func() { close(release) }, 3*time.Second)
	env.ExecuteWorkflow(Execute, old)
	state := finish(t, env)
	requireRevisionAtBoundary(t, state, called)
}

// signInFailsOnce records each call and fails the first run of a prerequisite for want of a sign-in.
func signInFailsOnce(called *[]string) stepActivity {
	var prereqCalls atomic.Int32
	return func(_ context.Context, task StepTask) (Result, error) {
		*called = append(*called, task.Step.ID+":"+task.PlanFingerprint)
		if task.Step.Prerequisite && prereqCalls.Add(1) == 1 {
			return Result{Passed: false, Detail: "Redirected to sign-in", NeededInput: "Supply a production test account"}, nil
		}
		return Result{Passed: true, Detail: "ok"}, nil
	}
}

// loginPlan is a sign-in prerequisite followed by the work that depends on it.
func loginPlan(fingerprint string, check Step, dependentID string) Plan {
	check.CompletionCondition = "Signed in"
	return planOf(fingerprint, prerequisite(check), codexStep(dependentID, "Dependent work", "Work", "Done"))
}

// inspectThenRevise checks that the run still waits on the first plan, then sends the revision that starts at its prerequisite.
func inspectThenRevise(t *testing.T, env *testsuite.TestWorkflowEnvironment, revision Plan) {
	var state State
	if !readState(t, env, &state) {
		return
	}
	if state.Status != "paused" || state.Fingerprint != "fp-1" || state.NeededInput != "Supply a production test account" {
		t.Errorf("bypass revision should not resume paused prerequisite: %+v", state)
	}
	// Valid revision starts at the prerequisite (Step 0).
	env.SignalWorkflow("replan", Revision{ExpectedFingerprint: "fp-1", Plan: revision, Step: 0})
}

func TestFailedPrerequisiteRevisionCannotBypassUnpassedPrerequisite(t *testing.T) {
	var called []string
	env := newStepEnv(signInFailsOnce(&called))

	initial := loginPlan("fp-1", codexStep("pre-1", "Check login", "Check", ""), "dep-1")
	// Refined plan with new UUIDs where step 0 is still an unpassed prerequisite.
	bypassSameID := loginPlan("fp-bypass-same", codexStep("pre-1", "Check login", "Check revised", ""), "dep-1")
	bypassNewID := loginPlan("fp-bypass-new", codexStep("pre-2", "Check login revised", "Check revised", ""), "dep-2")
	validRevision := loginPlan("fp-valid", codexStep("pre-2", "Check login revised", "Use test account", ""), "dep-2")

	env.RegisterDelayedCallback(func() {
		// Both bypass revisions target Step 1 while Step 0 is still an unpassed prerequisite: both must be ignored.
		env.SignalWorkflow("replan", Revision{ExpectedFingerprint: "fp-1", Plan: bypassSameID, Step: 1})
		env.SignalWorkflow("replan", Revision{ExpectedFingerprint: "fp-1", Plan: bypassNewID, Step: 1})
	}, 2*time.Second)
	env.RegisterDelayedCallback(func() { inspectThenRevise(t, env, validRevision) }, 3*time.Second)

	state := runApproved(t, env, initial)
	wantCalled := []string{"pre-1:fp-1", "pre-2:fp-valid", "dep-2:fp-valid"}
	requireSequence(t, called, wantCalled)
	requireEnded(t, state, "finished", 3)
	if state.Results[0].PlanFingerprint != "fp-1" || state.Results[1].PlanFingerprint != "fp-valid" {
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

// TestAStepHandedToAnotherAgentRunsAgainBeforeTheNextOne: the host gives a step whose agent cannot work at all to another agent
// by a revision it sends before the step's result (BUG-199). The step is not a prerequisite, so the run goes on after its
// failure: it goes on with the replaced step, never with the one after it.
func TestAStepHandedToAnotherAgentRunsAgainBeforeTheNextOne(t *testing.T) {
	var suite testsuite.WorkflowTestSuite
	env := suite.NewTestWorkflowEnvironment()
	var sequence []string
	gate := make(chan struct{})
	env.RegisterActivityWithOptions(func(_ context.Context, task StepTask) (Result, error) {
		sequence = append(sequence, task.Step.ID+":"+task.Step.Agent)
		if task.Step.ID == "review" && task.PlanFingerprint == "fp" {
			<-gate
			return Result{Passed: false, Detail: "The agent's own program ended its turn with an error", FailureCause: "agent_unavailable"}, nil
		}
		return Result{Passed: true}, nil
	}, activity.RegisterOptions{Name: "cockpit.run-step"})

	review := codexStep("review", "Review", "Review the work", "Reviewed")
	fix := codexStep("fix", "Fix", "Fix the findings", "Fixed")
	last := codexStep("last", "Final verification", "Check every criterion", "Every criterion is met")
	handed := review
	handed.Agent = "Claude Code"

	env.RegisterDelayedCallback(func() { env.SignalWorkflow("approve", Start{Fingerprint: "fp", Step: 0}) }, time.Second)
	env.RegisterDelayedCallback(func() {
		env.SignalWorkflow("replan", Revision{ExpectedFingerprint: "fp", Plan: planOf("fp-2", handed, fix, last), Step: 0})
		close(gate)
	}, 2*time.Second)
	env.ExecuteWorkflow(Execute, planOf("fp", review, fix, last))
	state := finish(t, env)

	requireSequence(t, sequence, []string{"review:Codex", "review:Claude Code", "fix:Codex", "last:Codex"})
	requireEnded(t, state, "finished", 4)
	if state.Fingerprint != "fp-2" || state.Results[0].Result.Passed || state.Results[0].PlanFingerprint != "fp" ||
		!state.Results[1].Result.Passed || state.Results[1].StepID != "review" || state.Results[1].PlanFingerprint != "fp-2" {
		t.Fatalf("the refused attempt stays in the results and the step passes under the revised plan: %+v", state.Results)
	}
}
