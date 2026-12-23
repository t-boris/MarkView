package cockpit

import (
	"context"
	"reflect"
	"sync/atomic"
	"testing"
	"time"

	"go.temporal.io/sdk/testsuite"
)

func requireFailedEvidence(t *testing.T, prior []Entry) {
	if len(prior) != 1 || prior[0].Result.Passed {
		t.Errorf("recovery did not receive failed prerequisite evidence: %+v", prior)
	}
}

func TestFailedPrerequisiteBoundedRecoverySucceedsAndReruns(t *testing.T) {
	var attempts []string
	signInRequired := Result{Passed: false, Detail: "Sign-in required", NeededInput: "Need account"}
	step := stepFailures("pre", Result{Passed: true, Detail: "Passed"}, signInRequired)
	env := newStepEnv(func(_ context.Context, task StepTask) (Result, error) {
		if task.RecoveryAttempt > 0 {
			attempts = append(attempts, "recover:"+task.Step.Assignment)
			requireFailedEvidence(t, task.PriorResults)
			return Result{Passed: true, Detail: "Created test account"}, nil
		}
		attempts = append(attempts, "step:"+task.Step.ID)
		return step(task), nil
	})

	chat := codexStep("pre", "Check chat", "Send test chat", "Reply received")
	plan := planOf("fp-rec", recoverable(chat, "Create disposable test account", 1), codexStep("dep", "Run QA", "Run QA", "Done"))

	state := runApproved(t, env, plan)
	requireSequence(t, attempts, []string{"step:pre", "recover:Create disposable test account", "step:pre", "step:dep"})
	requireEnded(t, state, "finished", 4)
	if state.Results[1].Result.RecoveryAttempt != 1 {
		t.Fatalf("unexpected final state after recovery: %+v", state)
	}
	requireFingerprint(t, state.Results, "fp-rec")
}

// retryAfterCodeRequest checks that the run waits for the MFA code, then lets the prerequisite pass and retries.
func retryAfterCodeRequest(t *testing.T, env *testsuite.TestWorkflowEnvironment, retried *atomic.Bool) {
	var state State
	if !readState(t, env, &state) {
		return
	}
	if state.Status != "paused" || state.NeededInput != "Provide MFA code" {
		t.Errorf("expected paused state requesting MFA code, got %+v", state)
	}
	retried.Store(true)
	env.SignalWorkflow("control", "retry")
}

func TestFailedPrerequisiteBoundedRecoveryExhaustedKeepsDependentPaused(t *testing.T) {
	var sequence []string
	var retried atomic.Bool
	codeRequired := Result{Passed: false, Detail: "MFA required", NeededInput: "Provide MFA code"}
	step := failingUntil(&retried, "pre", codeRequired, Result{Passed: true, Detail: "Passed"})
	env := newStepEnv(func(_ context.Context, task StepTask) (Result, error) {
		if task.RecoveryAttempt > 0 {
			sequence = append(sequence, "recover")
			return Result{Passed: true, Detail: "Attempted sign-in"}, nil
		}
		sequence = append(sequence, task.Step.ID)
		return step(task), nil
	})

	chat := codexStep("pre", "Check chat", "Check", "Ok")
	plan := planOf("fp-exhaust", recoverable(chat, "Try saved login", 1), codexStep("dep", "Dependent", "Work", "Done"))
	env.RegisterDelayedCallback(func() { retryAfterCodeRequest(t, env, &retried) }, 3*time.Second)

	runApproved(t, env, plan)
	requireSequence(t, sequence, []string{"pre", "recover", "pre", "pre", "dep"})
}

// fallbackPortRecovery fails the first remedy, naming a second one, which succeeds when it receives the first one's evidence.
func fallbackPortRecovery(t *testing.T) func(StepTask) Result {
	answers := attemptAnswers(t,
		Result{Passed: false, Detail: "Restarting proxy failed", NextRecoveryAssignment: "Switch to fallback staging port"},
		Result{Passed: true, Detail: "Switched to fallback staging port",
			Progress: &Progress{PassNumber: 1, Activity: "Recovered prerequisite", ResolvedFailures: []string{"F-port-conflict"}}})
	return func(task StepTask) Result {
		if task.RecoveryAttempt == 2 && (len(task.PriorResults) != 2 || task.PriorResults[1].Result.RecoveryAttempt != 1) {
			t.Errorf("second recovery attempt did not receive first recovery evidence: %+v", task.PriorResults)
		}
		return answers(task)
	}
}

func requireResolvedFailure(t *testing.T, progress *Progress) {
	t.Helper()
	if progress == nil || !reflect.DeepEqual(progress.ResolvedFailures, []string{"F-port-conflict"}) {
		t.Fatalf("expected ResolvedFailures to survive Temporal serialization: %+v", progress)
	}
}

func TestFailedRecoveryTriesDifferentAuthorizedRemedyWithinLimits(t *testing.T) {
	var sequence []string
	refused := Result{Passed: false, Detail: "Staging port 8080 refused connection"}
	step := stepFailures("pre", Result{Passed: true, Detail: "Passed"}, refused)
	env := newStepEnv(loggedSteps(&sequence, fallbackPortRecovery(t), step))

	server := codexStep("pre", "Check server", "Ping server", "200 OK")
	plan := planOf("fp-multi-rem", recoverable(server, "Restart local proxy", 3),
		codexStep("dep", "Run verification", "Verify feature", "All criteria met"))

	state := runApproved(t, env, plan)
	requireSequence(t, sequence, []string{
		"step:pre",
		"recover:1:Restart local proxy",
		"recover:2:Switch to fallback staging port",
		"step:pre",
		"step:dep",
	})
	requireEnded(t, state, "finished", 5)
	requireResolvedFailure(t, state.Results[2].Result.Progress)
}

func TestFailedRecoveryDoesNotRepeatSameRemedy(t *testing.T) {
	var sequence []string
	blocked := Result{
		Passed:                 false,
		Detail:                 "Still blocked on proxy",
		NeededInput:            "Check firewall rules",
		NextRecoveryAssignment: "  Restart local proxy  ",
	}
	env := newStepEnv(loggedSteps(&sequence, always(blocked), always(Result{Passed: false, Detail: "Proxy down"})))

	proxy := codexStep("pre", "Check proxy", "Ping proxy", "200 OK")
	plan := planOf("fp-no-repeat", recoverable(proxy, "Restart local proxy", 3), codexStep("dep", "Dependent", "Work", "Done"))
	var paused State
	inspectAt(t, env, 2*time.Second, &paused, "stop")

	state := runApproved(t, env, plan)
	requireSequence(t, sequence, []string{"step:pre", "recover:1:Restart local proxy"})
	requirePaused(t, paused, 1, "Check firewall rules")
	if paused.Reason != "Still blocked on proxy" {
		t.Fatalf("expected paused state after duplicate failed remedy, got %+v", paused)
	}
	if state.Status != "stopped" {
		t.Fatalf("expected stopped final state, got %+v", state)
	}
}

func TestFailedRecoveryWithNoNewRemedyPausesEvenWithAttemptsRemaining(t *testing.T) {
	var sequence []string
	expired := Result{Passed: false, Detail: "Credentials expired", NeededInput: "Refresh staging token"}
	env := newStepEnv(loggedSteps(&sequence, always(expired), always(Result{Passed: false, Detail: "Unauthorized"})))

	auth := codexStep("pre", "Auth check", "Check auth", "Authorized")
	plan := planOf("fp-no-new", recoverable(auth, "Use cached token", 3), codexStep("dep", "Dependent", "Work", "Done"))
	var paused State
	inspectAt(t, env, 2*time.Second, &paused, "stop")

	state := runApproved(t, env, plan)
	requireSequence(t, sequence, []string{"step:pre", "recover:1:Use cached token"})
	requirePaused(t, paused, 1, "Refresh staging token")
	if paused.Reason != "Credentials expired" {
		t.Fatalf("expected paused state with attempts remaining, got %+v", paused)
	}
	if state.Status != "stopped" {
		t.Fatalf("expected stopped final state, got %+v", state)
	}
}

func TestFailedPrerequisiteWithoutStaticRecoveryUsesNextRecoveryAssignment(t *testing.T) {
	var sequence []string
	stopped := Result{Passed: false, Detail: "Local service stopped", NextRecoveryAssignment: "Start local service on port 4000"}
	step := stepFailures("pre", Result{Passed: true, Detail: "Passed"}, stopped)
	env := newStepEnv(loggedSteps(&sequence, always(Result{Passed: true, Detail: "Started local service"}), step))

	plan := planOf("fp-dyn-rec",
		prerequisite(codexStep("pre", "Check service", "Ping service", "Healthy")),
		codexStep("dep", "Dependent", "Work", "Done"))

	state := runApproved(t, env, plan)
	requireSequence(t, sequence, []string{"step:pre", "recover:1:Start local service on port 4000", "step:pre", "step:dep"})
	requireEnded(t, state, "finished", 4)
	if state.Results[1].Result.RecoveryAttempt != 1 {
		t.Fatalf("unexpected final state: %+v", state)
	}
}

func requireThirdRemedyPassed(t *testing.T, results []Entry) {
	t.Helper()
	if results[3].Result.RecoveryAttempt != 3 || !results[4].Result.Passed {
		t.Fatalf("unexpected final results: %+v", results)
	}
}

func TestThreeAttemptFallbackBRunsOnceAndRechecksPrerequisite(t *testing.T) {
	var sequence []string
	recovery := attemptAnswers(t,
		Result{Passed: false, Detail: "primary failed", NextRecoveryAssignment: "A"},
		Result{Passed: false, Detail: "A failed", NextRecoveryAssignment: "B"},
		Result{Passed: true, Detail: "B succeeded"})
	step := stepFailures("pre", Result{Passed: true, Detail: "Passed"}, Result{Passed: false, Detail: "Prerequisite down"})
	env := newStepEnv(loggedSteps(&sequence, recovery, step))

	backend := codexStep("pre", "Check backend", "Ping backend", "200 OK")
	plan := planOf("fp-three-fallback", recoverable(backend, "primary", 3), codexStep("dep", "Run work", "Do work", "Done"))

	state := runApproved(t, env, plan)
	// Each remedy runs on its own attempt, the fallback B exactly once.
	requireSequence(t, sequence, []string{"step:pre", "recover:1:primary", "recover:2:A", "recover:3:B", "step:pre", "step:dep"})
	requireEnded(t, state, "finished", 6)
	requireThirdRemedyPassed(t, state.Results)
}
