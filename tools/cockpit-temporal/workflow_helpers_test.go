package cockpit

import (
	"context"
	"fmt"
	"reflect"
	"sync/atomic"
	"testing"
	"time"

	"go.temporal.io/sdk/testsuite"
)

// stepActivity is the signature of the activity the workflow starts for a step.
type stepActivity = func(context.Context, StepTask) (Result, error)

// newStepEnv is a test workflow environment whose steps are answered by run.
func newStepEnv(run stepActivity) *testsuite.TestWorkflowEnvironment {
	var suite testsuite.WorkflowTestSuite
	env := suite.NewTestWorkflowEnvironment()
	registerStep(env, run)
	return env
}

func approveFirstStep(env *testsuite.TestWorkflowEnvironment, fingerprint string, delay time.Duration) {
	env.RegisterDelayedCallback(func() { env.SignalWorkflow("approve", Start{Fingerprint: fingerprint, Step: 0}) }, delay)
}

func controlAt(env *testsuite.TestWorkflowEnvironment, command string, delay time.Duration) {
	env.RegisterDelayedCallback(func() { env.SignalWorkflow("control", command) }, delay)
}

// runApproved approves the plan at its first step after a second, runs it and returns the final state.
func runApproved(t *testing.T, env *testsuite.TestWorkflowEnvironment, plan Plan) State {
	t.Helper()
	approveFirstStep(env, plan.Fingerprint, time.Second)
	env.ExecuteWorkflow(Execute, plan)
	return finish(t, env)
}

// readState reads the running workflow's state into the given one; a failed read is reported and returns false.
func readState(t *testing.T, env *testsuite.TestWorkflowEnvironment, into *State) bool {
	state, err := queryState(env)
	if err != nil {
		t.Errorf("query failed: %v", err)
		return false
	}
	*into = state
	return true
}

// inspectAt reads the state into paused after delay, then sends the control command.
func inspectAt(t *testing.T, env *testsuite.TestWorkflowEnvironment, delay time.Duration, paused *State, command string) {
	env.RegisterDelayedCallback(func() {
		readState(t, env, paused)
		env.SignalWorkflow("control", command)
	}, delay)
}

func codexStep(id, title, assignment, condition string) Step {
	return Step{ID: id, Title: title, Agent: "Codex", Assignment: assignment, CompletionCondition: condition}
}

// prerequisite marks the step as one the later steps depend on.
func prerequisite(step Step) Step {
	step.Prerequisite = true
	return step
}

// recoverable is a prerequisite step with an authorized recovery.
func recoverable(step Step, remedy string, attempts int) Step {
	step = prerequisite(step)
	step.Recovery = &StepRecovery{Assignment: remedy, MaxAttempts: attempts}
	return step
}

func planOf(fingerprint string, steps ...Step) Plan {
	return Plan{Fingerprint: fingerprint, Steps: steps}
}

// loggedSteps answers recovery attempts with recovery and the plan's own steps with step, and records each call as
// "recover:<attempt>:<assignment>" or "step:<id>".
func loggedSteps(log *[]string, recovery, step func(StepTask) Result) stepActivity {
	return func(_ context.Context, task StepTask) (Result, error) {
		if task.RecoveryAttempt > 0 {
			*log = append(*log, fmt.Sprintf("recover:%d:%s", task.RecoveryAttempt, task.Step.Assignment))
			return recovery(task), nil
		}
		*log = append(*log, "step:"+task.Step.ID)
		return step(task), nil
	}
}

func always(result Result) func(StepTask) Result {
	return func(StepTask) Result { return result }
}

// stepFailures answers the first runs of the step with the given id with the failures, one each, and every other call with pass.
func stepFailures(id string, pass Result, failures ...Result) func(StepTask) Result {
	next := 0
	return func(task StepTask) Result {
		if task.Step.ID != id || next == len(failures) {
			return pass
		}
		next++
		return failures[next-1]
	}
}

// failingUntil answers the step with the given id with failure until retried is set, and every other call with pass.
func failingUntil(retried *atomic.Bool, id string, failure, pass Result) func(StepTask) Result {
	return func(task StepTask) Result {
		if task.Step.ID == id && !retried.Load() {
			return failure
		}
		return pass
	}
}

// attemptAnswers answers recovery attempt n with the n-th answer; an attempt past them fails the test.
func attemptAnswers(t *testing.T, answers ...Result) func(StepTask) Result {
	return func(task StepTask) Result {
		if task.RecoveryAttempt > len(answers) {
			t.Errorf("unexpected recovery attempt %d", task.RecoveryAttempt)
			return Result{}
		}
		return answers[task.RecoveryAttempt-1]
	}
}

func requireSequence(t *testing.T, got, want []string) {
	t.Helper()
	if !reflect.DeepEqual(got, want) {
		t.Fatalf("unexpected sequence: got %v, want %v", got, want)
	}
}

func requireEnded(t *testing.T, state State, status string, results int) {
	t.Helper()
	if state.Status != status || len(state.Results) != results {
		t.Fatalf("unexpected final state: %+v", state)
	}
}

// requirePaused checks a run that waits for the owner after the given number of recovery attempts.
func requirePaused(t *testing.T, paused State, attempts int, neededInput string) {
	t.Helper()
	if paused.Status != "paused" || paused.RecoveryAttempts != attempts || paused.NeededInput != neededInput {
		t.Fatalf("unexpected paused state: %+v", paused)
	}
}

func requireFingerprint(t *testing.T, entries []Entry, fingerprint string) {
	t.Helper()
	for _, entry := range entries {
		if entry.PlanFingerprint != fingerprint {
			t.Fatalf("expected the plan fingerprint %s on all entries, got %+v", fingerprint, entry)
		}
	}
}
