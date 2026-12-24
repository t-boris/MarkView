package cockpit

import (
	"fmt"
	"strings"
)

func validatePlan(plan Plan) error {
	if plan.Fingerprint == "" || len(plan.Steps) == 0 {
		return fmt.Errorf("invalid plan")
	}
	seen := make(map[string]bool)
	for _, step := range plan.Steps {
		if !step.isComplete() || seen[step.ID] {
			return fmt.Errorf("invalid step")
		}
		if !step.hasValidRecovery() {
			return fmt.Errorf("invalid step recovery")
		}
		seen[step.ID] = true
	}
	return nil
}

// isComplete reports whether the step names everything an agent needs to run it and to know when it is done.
func (step Step) isComplete() bool {
	return step.ID != "" && step.Title != "" && step.Agent != "" && step.Assignment != "" && step.CompletionCondition != ""
}

// hasValidRecovery reports whether the step has no recovery, or a bounded one on a prerequisite.
func (step Step) hasValidRecovery() bool {
	if step.Recovery == nil {
		return true
	}
	return step.Prerequisite && strings.TrimSpace(step.Recovery.Assignment) != "" && step.Recovery.MaxAttempts >= 1 && step.Recovery.MaxAttempts <= maxStepRecoveryAttempts
}

// groupEnd returns the index after the last step that starts together with step current: the end of its group when the
// group may run at once (2 to maxGroupMembers adjacent steps with the same label, none with a recovery or a QA scenario,
// the plan's last step not among them), or current+1. A run that reaches a group inside it runs the members from there on.
func groupEnd(steps []Step, current int) int {
	if current < 0 || current >= len(steps) || steps[current].Group == "" {
		return current + 1
	}
	start, end := groupBounds(steps, current)
	if end-start < 2 || end-start > maxGroupMembers || end >= len(steps) || !canRunTogether(steps[start:end]) {
		return current + 1
	}
	return end
}

// groupBounds returns the range of adjacent steps that carry the label of step current.
func groupBounds(steps []Step, current int) (int, int) {
	label := steps[current].Group
	start, end := current, current+1
	for start > 0 && steps[start-1].Group == label {
		start--
	}
	for end < len(steps) && steps[end].Group == label {
		end++
	}
	return start, end
}

func canRunTogether(members []Step) bool {
	for _, step := range members {
		if step.Recovery != nil || step.QAScenarioID != "" {
			return false
		}
	}
	return true
}

func hasPassedPrerequisite(results []Entry, stepID string) bool {
	for _, entry := range results {
		if entry.StepID == stepID && entry.Result.Passed && entry.Result.RecoveryAttempt == 0 {
			return true
		}
	}
	return false
}

// revisionBypassesPrerequisite reports whether starting a revision at revision.Step would skip an
// unpassed prerequisite step in the revised plan while the run is paused on a failed prerequisite.
func revisionBypassesPrerequisite(revision Revision, results []Entry) bool {
	for i := 0; i < revision.Step && i < len(revision.Plan.Steps); i++ {
		if revision.Plan.Steps[i].Prerequisite && !hasPassedPrerequisite(results, revision.Plan.Steps[i].ID) {
			return true
		}
	}
	return false
}
