package cockpit

import (
	"sync/atomic"
	"testing"
	"time"
)

func requireOwnerPauseBeforeRecovery(t *testing.T, paused State) {
	t.Helper()
	requirePaused(t, paused, 0, "Sign in to staging")
	if len(paused.Results) != 1 || paused.Results[0].Result.FailureCause != "authentication_required" || !paused.Results[0].Result.PauseForOwner {
		t.Fatalf("expected immediate owner pause without recovery, got %+v", paused)
	}
}

func TestPauseForOwnerSuppressesStaticRecoveryOnAuthChallenge(t *testing.T) {
	var sequence []string
	var retried atomic.Bool
	challenge := Result{
		Passed:        false,
		Detail:        "SSO sign-in challenge detected",
		FailureCause:  "authentication_required",
		NeededInput:   "Sign in to staging",
		PauseForOwner: true,
	}
	step := failingUntil(&retried, "pre", challenge, Result{Passed: true, Detail: "Authenticated"})
	env := newStepEnv(loggedSteps(&sequence, always(Result{Passed: true, Detail: "Unexpected recovery"}), step))

	staging := codexStep("pre", "Check staging", "Open staging", "Signed in")
	plan := planOf("fp-auth-pause", recoverable(staging, "Restart local proxy", 3), codexStep("dep", "Verify app", "Verify", "Done"))
	var paused State
	env.RegisterDelayedCallback(func() {
		readState(t, env, &paused)
		retried.Store(true)
		env.SignalWorkflow("control", "retry")
	}, 2*time.Second)

	state := runApproved(t, env, plan)
	requireOwnerPauseBeforeRecovery(t, paused)
	// No "recover:" call: the static recovery is suppressed on PauseForOwner.
	requireSequence(t, sequence, []string{"step:pre", "step:pre", "step:dep"})
	requireEnded(t, state, "finished", 3)
}

// namedRemedies passes the primary remedy and the fallback A; any other remedy fails the test.
func namedRemedies(t *testing.T) func(StepTask) Result {
	return func(task StepTask) Result {
		switch task.Step.Assignment {
		case "primary":
			return Result{Passed: true, Detail: "Ran primary recovery"}
		case "A":
			return Result{Passed: true, Detail: "Ran fallback A"}
		}
		t.Errorf("unexpected remedy %q", task.Step.Assignment)
		return Result{}
	}
}

func TestPassedRemedyNotRepeatedWhenRecheckFails(t *testing.T) {
	var sequence []string
	step := stepFailures("pre", Result{Passed: true, Detail: "Passed"},
		Result{Passed: false, Detail: "Initial failure"},
		Result{Passed: false, Detail: "Still failing after primary", NextRecoveryAssignment: "A"})
	env := newStepEnv(loggedSteps(&sequence, namedRemedies(t), step))

	check := codexStep("pre", "Check env", "Check env", "Ready")
	plan := planOf("fp-no-repeat-passed", recoverable(check, "primary", 3), codexStep("dep", "Run task", "Work", "Done"))

	state := runApproved(t, env, plan)
	// Each remedy runs once.
	requireSequence(t, sequence, []string{"step:pre", "recover:1:primary", "step:pre", "recover:2:A", "step:pre", "step:dep"})
	requireEnded(t, state, "finished", 6)
}

func TestPassedPrimaryRemedyNotRepeatedWhenRecheckHasNoNewRemedy(t *testing.T) {
	var sequence []string
	stillFailing := Result{Passed: false, Detail: "Recheck still failed", NeededInput: "Manual fix needed"}
	step := stepFailures("pre", stillFailing, Result{Passed: false, Detail: "Failed first"})
	env := newStepEnv(loggedSteps(&sequence, always(Result{Passed: true, Detail: "Ran primary"}), step))

	check := codexStep("pre", "Check env", "Check env", "Ready")
	plan := planOf("fp-no-repeat-static", recoverable(check, "primary", 3), codexStep("dep", "Run task", "Work", "Done"))
	var paused State
	inspectAt(t, env, 2*time.Second, &paused, "stop")

	runApproved(t, env, plan)
	// The primary remedy must not repeat after passing when the recheck fails with no new remedy.
	requireSequence(t, sequence, []string{"step:pre", "recover:1:primary", "step:pre"})
	requirePaused(t, paused, 1, "Manual fix needed")
}

func TestRecoveryAttemptPauseForOwnerStopsFallbackLoop(t *testing.T) {
	var sequence []string
	permissionPrompt := Result{
		Passed:                 false,
		Detail:                 "Recovery hit permission prompt",
		NeededInput:            "Approve permission",
		PauseForOwner:          true,
		NextRecoveryAssignment: "Fallback should not run",
	}
	env := newStepEnv(loggedSteps(&sequence, always(permissionPrompt), always(Result{Passed: false, Detail: "Prereq failed"})))

	check := codexStep("pre", "Check prereq", "Check", "Ok")
	plan := planOf("fp-rec-pause", recoverable(check, "primary", 3), codexStep("dep", "Work", "Work", "Done"))
	var paused State
	inspectAt(t, env, 2*time.Second, &paused, "stop")

	runApproved(t, env, plan)
	// The recovery loop stops as soon as a recovery result asks for the owner.
	requireSequence(t, sequence, []string{"step:pre", "recover:1:primary"})
	requirePaused(t, paused, 1, "Approve permission")
}
