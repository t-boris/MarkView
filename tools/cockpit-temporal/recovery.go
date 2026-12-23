package cockpit

import (
	"fmt"
	"strings"
)

// recoveryProgress is what has been spent on the failed step: the attempts and the remedies.
type recoveryProgress struct {
	attempts       int
	failedRemedies map[string]bool
	triedRemedies  map[string]bool
}

// pauseCause is what the paused run tells the person.
type pauseCause struct {
	reason string
	needed string
}

// failedStep is a step whose failure holds the run back, while it is recovered or waited on.
type failedStep struct {
	step    Step
	result  Result
	isFinal bool
	pause   pauseCause
	// received is where the revisions that arrived while the step or its recovery ran are decoded.
	received Revision
}

type recoveryOutcome int

const (
	// recoveryFailed leaves the run to wait on the failed step.
	recoveryFailed recoveryOutcome = iota
	// recoveryPassed lets the run take up the plan again.
	recoveryPassed
	// recoveryEndedRun means the run was stopped or interrupted during an attempt.
	recoveryEndedRun
)

// remedy is one recovery assignment to try.
type remedy struct {
	assignment string
	readOnly   bool
}

// handleFailedStep recovers the step when the plan allows it and otherwise waits on it; it reports whether the run has ended.
func (run *planRun) handleFailedStep(failed *failedStep) bool {
	failed.pause = pauseCause{reason: failed.result.Detail, needed: strings.TrimSpace(failed.result.NeededInput)}
	switch run.recover(failed) {
	case recoveryEndedRun:
		return true
	case recoveryPassed:
		return false
	}
	run.failedPrerequisite = failed.step.Prerequisite
	if run.failedPrerequisite {
		run.withdrawBypassingRevision()
	}
	// A revision accepted while the step (or its recovery) ran and starting after it would skip the failed step: it is
	// withdrawn, so the run waits at the step. Here, after recovery, so that a pending revision still holds recovery back
	// as the host's record expects.
	if run.rules.withdrawsLaterRevision && run.pending != nil && run.pending.Step > run.state.Current {
		run.withdrawRevision()
	}
	return run.waitAfterFailure(failed.pause.reason, failed.pause.needed)
}

// recover applies the recovery rule of the run's version; a pending revision holds recovery back.
func (run *planRun) recover(failed *failedStep) recoveryOutcome {
	switch {
	case run.pending != nil:
		return recoveryFailed
	case !run.rules.supportsMultiRemedyRecovery:
		return run.recoverWithPlannedAssignment(failed)
	case run.rules.supportsFinalVerificationContinuation:
		if failed.result.PauseForOwner || !(failed.step.Prerequisite || failed.isFinal) {
			return recoveryFailed
		}
		return run.recoverWithRemedies(failed)
	case failed.step.Prerequisite:
		return run.recoverWithRemedies(failed)
	}
	return recoveryFailed
}

// recoverWithPlannedAssignment is the recovery of the first version: one attempt per failure with the plan's assignment.
func (run *planRun) recoverWithPlannedAssignment(failed *failedStep) recoveryOutcome {
	step := failed.step
	if !step.Prerequisite || step.Recovery == nil || strings.TrimSpace(step.Recovery.Assignment) == "" || run.recovery.attempts >= step.Recovery.MaxAttempts {
		return recoveryFailed
	}
	run.startAttempt()
	recStep := recoveryStep(failed, step.Recovery.Assignment, run.recovery.attempts, step.Recovery.MaxAttempts)
	recResult, ended := run.attemptRecovery(failed, recStep, false)
	if ended {
		return recoveryEndedRun
	}
	if recResult.Passed {
		run.takeUpAfterRecovery()
		return recoveryPassed
	}
	failed.pause.update(recResult)
	return recoveryFailed
}

// recoverWithRemedies tries distinct remedies until one passes, the bound is reached or none is left.
func (run *planRun) recoverWithRemedies(failed *failedStep) recoveryOutcome {
	next, maxAttempts := run.firstRemedy(failed)
	for run.recovery.attempts < maxAttempts && next.assignment != "" && run.pending == nil {
		if run.recovery.failedRemedies[next.assignment] || run.recovery.triedRemedies[next.assignment] {
			break
		}
		run.startAttempt()
		run.rememberTried(next.assignment)
		recStep := recoveryStep(failed, next.assignment, run.recovery.attempts, maxAttempts)
		recResult, ended := run.attemptRecovery(failed, recStep, next.readOnly)
		if ended {
			return recoveryEndedRun
		}
		if recResult.Passed {
			run.takeUpAfterRecovery()
			return recoveryPassed
		}
		run.rememberFailed(next.assignment)
		failed.pause.update(recResult)
		following, ok := run.followingRemedy(recResult, maxAttempts)
		if !ok {
			break
		}
		next = following
	}
	return recoveryFailed
}

// firstRemedy chooses between the host's proposal and the plan's assignment and says how many attempts the step has.
func (run *planRun) firstRemedy(failed *failedStep) (remedy, int) {
	first := remedy{assignment: strings.TrimSpace(failed.result.NextRecoveryAssignment)}
	if run.rules.supportsFinalVerificationContinuation {
		first.readOnly = failed.result.NextRecoveryReadOnly
	}
	recovery := failed.step.Recovery
	if recovery != nil && strings.TrimSpace(recovery.Assignment) != "" {
		planned := strings.TrimSpace(recovery.Assignment)
		if first.assignment == "" && !run.recovery.triedRemedies[planned] {
			first.assignment = planned
		}
		return first, min(recovery.MaxAttempts, maxStepRecoveryAttempts)
	}
	if first.assignment != "" {
		return first, maxStepRecoveryAttempts
	}
	return first, 0
}

// followingRemedy is the remedy a failed attempt proposes, when it may still be tried.
func (run *planRun) followingRemedy(recResult Result, maxAttempts int) (remedy, bool) {
	finalVerification := run.rules.supportsFinalVerificationContinuation
	if finalVerification && recResult.PauseForOwner {
		return remedy{}, false
	}
	if run.recovery.attempts >= maxAttempts || run.pending != nil {
		return remedy{}, false
	}
	next := strings.TrimSpace(recResult.NextRecoveryAssignment)
	if next == "" || run.recovery.failedRemedies[next] || run.recovery.triedRemedies[next] {
		return remedy{}, false
	}
	return remedy{assignment: next, readOnly: finalVerification && recResult.NextRecoveryReadOnly}, true
}

func (run *planRun) startAttempt() {
	run.recovery.attempts++
	run.state.RecoveryAttempts = run.recovery.attempts
}

// rememberTried keeps a remedy from being repeated even after it passed; only runs with final verification continuation do.
func (run *planRun) rememberTried(assignment string) {
	if !run.rules.supportsFinalVerificationContinuation {
		return
	}
	if run.recovery.triedRemedies == nil {
		run.recovery.triedRemedies = map[string]bool{}
	}
	run.recovery.triedRemedies[assignment] = true
}

func (run *planRun) rememberFailed(assignment string) {
	if run.recovery.failedRemedies == nil {
		run.recovery.failedRemedies = map[string]bool{}
	}
	run.recovery.failedRemedies[assignment] = true
}

// recoveryStep is the step that an agent runs to remove what made the failed step fail.
func recoveryStep(failed *failedStep, assignment string, attempt int, maxAttempts int) Step {
	step := failed.step
	recStep := step
	if failed.isFinal && !step.Prerequisite {
		recStep.Title = fmt.Sprintf("Recover final verification: %s (attempt %d/%d)", step.Title, attempt, maxAttempts)
		recStep.CompletionCondition = fmt.Sprintf("Gap resolved so final verification %q can be re-checked.", step.Title)
	} else {
		recStep.Title = fmt.Sprintf("Recover prerequisite: %s (attempt %d/%d)", step.Title, attempt, maxAttempts)
		recStep.CompletionCondition = fmt.Sprintf("Blocker resolved so prerequisite %q can be re-checked.", step.Title)
	}
	recStep.Assignment = assignment
	recStep.QAScenarioID = ""
	return recStep
}

// attemptRecovery runs the current attempt and records it; it reports whether the run has ended.
func (run *planRun) attemptRecovery(failed *failedStep, recStep Step, readOnly bool) (Result, bool) {
	attempt := run.recovery.attempts
	task := run.stepTask(recStep, append([]Entry{}, run.state.Results...))
	task.RecoveryAttempt = attempt
	task.RecoveryReadOnly = readOnly
	recResult, interruption, err := run.runActivity(task)
	if run.endIfInterrupted(interruption, err, "The agent was interrupted; detached background processes may still be running.") {
		return recResult, true
	}
	recResult.RecoveryAttempt = attempt
	run.record(failed.step, recResult)
	run.drainRevisions(&failed.received)
	return recResult, false
}

// takeUpAfterRecovery applies the revision that arrived during the recovery, unless it would skip an unpassed prerequisite.
func (run *planRun) takeUpAfterRecovery() {
	run.withdrawBypassingRevision()
	if run.pending != nil {
		run.applyRevision()
	}
}

// update replaces what the person is told with what the failed attempt reports.
func (pause *pauseCause) update(recResult Result) {
	if strings.TrimSpace(recResult.Detail) != "" {
		pause.reason = recResult.Detail
	}
	if strings.TrimSpace(recResult.NeededInput) != "" {
		pause.needed = strings.TrimSpace(recResult.NeededInput)
	}
}
