package cockpit

import (
	"context"
	"fmt"
	"reflect"
	"testing"
	"time"
)

// loggedFinalSteps is loggedSteps with each recovery call also recording whether it is read-only.
func loggedFinalSteps(log *[]string, recovery, step func(StepTask) Result) stepActivity {
	return func(_ context.Context, task StepTask) (Result, error) {
		if task.RecoveryAttempt > 0 {
			*log = append(*log, fmt.Sprintf("recover:%d:ro=%t:%s", task.RecoveryAttempt, task.RecoveryReadOnly, task.Step.Assignment))
			return recovery(task), nil
		}
		*log = append(*log, "step:"+task.Step.ID)
		return step(task), nil
	}
}

// readOnlyEvidenceRecovery checks the read-only recovery task the workflow builds for the final verification.
func readOnlyEvidenceRecovery(t *testing.T) func(StepTask) Result {
	return func(task StepTask) Result {
		if task.IsFinalStep {
			t.Errorf("recovery task must not have IsFinalStep=true")
		}
		if !task.RecoveryReadOnly {
			t.Errorf("expected read-only recovery task, got RecoveryReadOnly=false")
		}
		requireRecoveryWording(t, task.Step)
		if len(task.PriorResults) != 2 {
			t.Errorf("expected earlier completed step + failed final step in PriorResults, got %+v", task.PriorResults)
		}
		return Result{Passed: true, Detail: "Collected read-only logs for criterion 2"}
	}
}

func requireRecoveryWording(t *testing.T, step Step) {
	wantTitle := "Recover final verification: Final verification (attempt 1/3)"
	if step.Title != wantTitle {
		t.Errorf("unexpected recovery title: got %q, want %q", step.Title, wantTitle)
	}
	wantCond := `Gap resolved so final verification "Final verification" can be re-checked.`
	if step.CompletionCondition != wantCond {
		t.Errorf("unexpected recovery completion condition: got %q, want %q", step.CompletionCondition, wantCond)
	}
}

// missingCriterionSteps implements, then fails the final verification once for a missing criterion.
func missingCriterionSteps(t *testing.T) func(StepTask) Result {
	verifyRuns := 0
	return func(task StepTask) Result {
		switch task.Step.ID {
		case "impl":
			return Result{Passed: true, Detail: "Implemented feature", Build: "build-42"}
		case "verify":
			verifyRuns++
			return missingCriterionVerdict(t, task, verifyRuns)
		}
		return Result{Passed: true}
	}
}

func missingCriterionVerdict(t *testing.T, task StepTask, run int) Result {
	if !task.IsFinalStep || task.RecoveryAttempt != 0 || task.RecoveryReadOnly {
		t.Errorf("final verification step task fields invalid on run %d: IsFinalStep=%t RecoveryAttempt=%d RecoveryReadOnly=%t",
			run, task.IsFinalStep, task.RecoveryAttempt, task.RecoveryReadOnly)
	}
	if !task.ContinuesAfterFailure {
		t.Errorf("non-prerequisite final step must preserve ContinuesAfterFailure=true before execution")
	}
	if run == 1 {
		return Result{
			Passed:                 false,
			Detail:                 "Missing evidence for criterion 2",
			NextRecoveryAssignment: "Collect read-only telemetry for criterion 2",
			NextRecoveryReadOnly:   true,
		}
	}
	if len(task.PriorResults) != 3 {
		t.Errorf("final recheck did not receive prior recovery evidence: %+v", task.PriorResults)
	}
	return Result{Passed: true, Detail: "All criteria met"}
}

func requireEvidenceThenRecheck(t *testing.T, results []Entry) {
	t.Helper()
	if results[0].StepID != "impl" || !results[0].Result.Passed || results[0].Result.Build != "build-42" {
		t.Fatalf("earlier completed step result did not survive: %+v", results[0])
	}
	if results[1].Result.Passed || results[1].Result.ContinuedAfterFailure {
		t.Fatalf("failed final step requesting continuation must not be marked ContinuedAfterFailure: %+v", results[1])
	}
	if results[2].Result.RecoveryAttempt != 1 || !results[2].Result.Passed || !results[3].Result.Passed {
		t.Fatalf("unexpected recovery and recheck results: %+v", results)
	}
}

func TestFinalStepRecoverableMissingCriterionGathersReadOnlyEvidenceAndRechecks(t *testing.T) {
	var sequence []string
	env := newStepEnv(loggedFinalSteps(&sequence, readOnlyEvidenceRecovery(t), missingCriterionSteps(t)))

	plan := planOf("fp-final-ro",
		codexStep("impl", "Implement change", "Implement", "Implemented"),
		codexStep("verify", "Final verification", "Verify all criteria", "All criteria met"))

	state := runApproved(t, env, plan)
	requireSequence(t, sequence, []string{
		"step:impl",
		"step:verify",
		"recover:1:ro=true:Collect read-only telemetry for criterion 2",
		"step:verify",
	})
	requireEnded(t, state, "finished", 4)
	requireEvidenceThenRecheck(t, state.Results)
}

func fixtureRepair(t *testing.T) func(StepTask) Result {
	return func(task StepTask) Result {
		if task.RecoveryReadOnly {
			t.Errorf("expected repair recovery with RecoveryReadOnly=false")
		}
		if task.IsFinalStep {
			t.Errorf("recovery task must not have IsFinalStep=true")
		}
		return Result{Passed: true, Detail: "Repaired stale fixture"}
	}
}

// staleFixtureSteps fails the final verification once for a stale fixture, and checks the task of the recheck.
func staleFixtureSteps(t *testing.T) func(StepTask) Result {
	verifyRuns := 0
	return func(task StepTask) Result {
		passed := Result{Passed: true, Detail: "Passed"}
		if task.Step.ID != "verify" {
			return passed
		}
		verifyRuns++
		if verifyRuns == 1 {
			return Result{
				Passed:                 false,
				Detail:                 "Smoke test failed due to stale fixture",
				NextRecoveryAssignment: "Update stale fixture and re-run build",
				NextRecoveryReadOnly:   false,
			}
		}
		if !task.IsFinalStep || task.RecoveryAttempt != 0 || task.RecoveryReadOnly {
			t.Errorf("unexpected task fields on final recheck: %+v", task)
		}
		return passed
	}
}

func TestFinalStepAuthorizedRepairThenRecheck(t *testing.T) {
	var sequence []string
	env := newStepEnv(loggedFinalSteps(&sequence, fixtureRepair(t), staleFixtureSteps(t)))

	plan := planOf("fp-final-repair",
		codexStep("impl", "Implement", "Implement", "Done"),
		codexStep("verify", "Final verification", "Verify", "All green"))

	state := runApproved(t, env, plan)
	requireSequence(t, sequence, []string{
		"step:impl",
		"step:verify",
		"recover:1:ro=false:Update stale fixture and re-run build",
		"step:verify",
	})
	requireEnded(t, state, "finished", 4)
	if state.Fingerprint != "fp-final-repair" {
		t.Fatalf("unexpected final state: %+v", state)
	}
	requireFingerprint(t, state.Results, "fp-final-repair")
}

// writeApprovalSteps records each call as "<id>:<fingerprint>"; the first final verification asks for a write approval.
func writeApprovalSteps(t *testing.T, sequence *[]string) stepActivity {
	return func(_ context.Context, task StepTask) (Result, error) {
		if task.RecoveryAttempt > 0 {
			t.Errorf("recovery must not run when final step requests PauseForOwner")
		}
		*sequence = append(*sequence, task.Step.ID+":"+task.PlanFingerprint)
		return writeApprovalVerdict(t, task), nil
	}
}

func writeApprovalVerdict(t *testing.T, task StepTask) Result {
	switch task.Step.ID {
	case "impl":
		return Result{Passed: true, Detail: "Analysis complete", Build: "build-orig"}
	case "write-fix":
		if task.IsFinalStep || len(task.PriorResults) != 2 || task.PriorResults[0].PlanFingerprint != "fp-orig" {
			t.Errorf("approved write step did not receive preserved prior results: %+v", task)
		}
		return Result{Passed: true, Detail: "Applied approved write fix"}
	case "verify":
		return writeApprovalVerification(t, task)
	}
	return Result{Passed: true}
}

func writeApprovalVerification(t *testing.T, task StepTask) Result {
	switch task.PlanFingerprint {
	case "fp-orig":
		if !task.IsFinalStep || !task.ContinuesAfterFailure {
			t.Errorf("unexpected task fields on initial final verification: %+v", task)
		}
		return Result{
			Passed:        false,
			Detail:        "Repair requires write approval outside read-only plan",
			FailureCause:  "write_approval_required",
			NeededInput:   "Approve write step to apply patch",
			PauseForOwner: true,
		}
	case "fp-revised":
		if !task.IsFinalStep || len(task.PriorResults) != 3 {
			t.Errorf("revised final step did not receive full history: %+v", task)
		}
		return Result{Passed: true, Detail: "All criteria verified"}
	}
	return Result{Passed: true}
}

func requireWriteApprovalPause(t *testing.T, paused State) {
	t.Helper()
	if paused.Status != "paused" || paused.Current != 1 || paused.Fingerprint != "fp-orig" ||
		paused.NeededInput != "Approve write step to apply patch" || len(paused.Results) != 2 ||
		paused.Results[0].StepID != "impl" || !paused.Results[0].Result.Passed || paused.Results[1].Result.ContinuedAfterFailure {
		t.Fatalf("final step PauseForOwner must pause workflow with earlier results preserved, got %+v", paused)
	}
}

func requireHistoryPreserved(t *testing.T, results []Entry) {
	t.Helper()
	if results[0].PlanFingerprint != "fp-orig" || results[0].Result.Build != "build-orig" ||
		results[1].PlanFingerprint != "fp-orig" || !results[1].Result.PauseForOwner ||
		results[1].Result.FailureCause != "write_approval_required" ||
		results[2].PlanFingerprint != "fp-revised" || results[3].PlanFingerprint != "fp-revised" {
		t.Fatalf("original results or fingerprints were not preserved: %+v", results)
	}
}

func TestFinalStepPauseForOwnerWriteApprovalAndReplanResumesSameWorkflow(t *testing.T) {
	var sequence []string
	env := newStepEnv(writeApprovalSteps(t, &sequence))

	audit := codexStep("impl", "Audit", "Audit codebase", "Audit ready")
	verify := codexStep("verify", "Final verification", "Verify criteria", "All criteria met")
	initial := planOf("fp-orig", audit, verify)
	revised := planOf("fp-revised", audit, codexStep("write-fix", "Apply approved patch", "Patch config", "Patched"), verify)

	var paused State
	env.RegisterDelayedCallback(func() {
		readState(t, env, &paused)
		env.SignalWorkflow("replan", Revision{ExpectedFingerprint: "fp-orig", Plan: revised, Step: 1})
	}, 2*time.Second)

	state := runApproved(t, env, initial)
	requireWriteApprovalPause(t, paused)
	requireSequence(t, sequence, []string{"impl:fp-orig", "verify:fp-orig", "write-fix:fp-revised", "verify:fp-revised"})
	requireEnded(t, state, "finished", 4)
	if state.Fingerprint != "fp-revised" {
		t.Fatalf("unexpected final state after replan: %+v", state)
	}
	requireHistoryPreserved(t, state.Results)
}

// TestFinishLeavesTheFailedLastStepToTheOwner: a run paused on its failed last step ends as finished on "finish", with the
// failure in its results and nothing run again. The same command changes nothing while a step still follows the failed one.
func TestFinishLeavesTheFailedLastStepToTheOwner(t *testing.T) {
	var log []string
	failure := Result{Passed: false, Detail: "One criterion needs the owner's confirmation", NeededInput: "Confirm the delivery", PauseForOwner: true}
	plan := planOf("reviewed",
		codexStep("work", "Work", "Do the work", "Done"),
		prerequisite(codexStep("verify", "Final verification", "Check every criterion", "Every criterion is met")))

	env := newStepEnv(loggedSteps(&log, always(Result{Passed: true}), stepFailures("verify", Result{Passed: true, Detail: "done"}, failure)))
	var paused State
	inspectAt(t, env, 2*time.Second, &paused, "finish")
	state := runApproved(t, env, plan)
	if paused.Status != "paused" || paused.Current != 1 || paused.NeededInput != "Confirm the delivery" {
		t.Fatalf("the run did not wait on its last step: %+v", paused)
	}
	requireEnded(t, state, "finished", 2)
	if state.Current != -1 || state.Results[1].Result.Passed || !reflect.DeepEqual(log, []string{"step:work", "step:verify"}) {
		t.Fatalf("the run did not end at its failed last step: %+v, calls %v", state, log)
	}

	// A failed prerequisite that a step follows: finish is not taken, and the run still waits until it is stopped.
	log = nil
	middle := planOf("reviewed",
		prerequisite(codexStep("pre", "Prepare", "Prepare", "Prepared")),
		codexStep("work", "Work", "Do the work", "Done"))
	env = newStepEnv(loggedSteps(&log, always(Result{Passed: true}), stepFailures("pre", Result{Passed: true, Detail: "done"}, failure)))
	controlAt(env, "finish", 2*time.Second)
	var waiting State
	inspectAt(t, env, 3*time.Second, &waiting, "stop")
	state = runApproved(t, env, middle)
	if waiting.Status != "paused" || waiting.Current != 0 {
		t.Fatalf("finish ended a run that still had a step to run: %+v", waiting)
	}
	requireEnded(t, state, "stopped", 1)
	if !reflect.DeepEqual(log, []string{"step:pre"}) {
		t.Fatalf("a step ran after the failed prerequisite: %v", log)
	}
}
