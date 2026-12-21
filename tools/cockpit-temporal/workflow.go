package cockpit

import (
	"fmt"
	"strings"
	"time"

	"go.temporal.io/sdk/temporal"
	"go.temporal.io/sdk/workflow"
)

const maxStepRecoveryAttempts = 3

// nonPrerequisiteFailureContinues is the change id of the rule that only a failed prerequisite pauses the run.
const nonPrerequisiteFailureContinues = "non-prerequisite-failure-continues"

// parallelStepGroups is the change id of the rule that the members of a step group run at the same time.
const parallelStepGroups = "parallel-step-groups"

// autonomousRecoveryV2 is the change id of the rule that failed prerequisite recovery may try distinct authorized remedies within bounds.
const autonomousRecoveryV2 = "autonomous-recovery-v2"

// finalVerificationContinuationV1 is the change id of the rule that failed final verification may run bounded continuation or pause for owner approval, and that tried remedies are never repeated.
const finalVerificationContinuationV1 = "final-verification-continuation-v1"

// laterRevisionAfterFailureV1 is the change id of the rule that a revision accepted while a step ran, and starting after that
// step, never skips it when it fails: the revision is withdrawn and the failure is handled first.
const laterRevisionAfterFailureV1 = "later-revision-after-failure-v1"

// maxGroupMembers is the most steps one group runs at the same time; the app allows no more (CockpitPlan.groupLimit).
const maxGroupMembers = 3

// StepRecovery describes a bounded recovery attempt authorized by the approved plan when a prerequisite fails.
type StepRecovery struct {
	Assignment  string `json:"assignment"`
	MaxAttempts int    `json:"maxAttempts"`
}

// Plan is the already reviewed process. The fingerprint ties a start signal to the reviewed plan.
type Plan struct {
	Fingerprint     string   `json:"fingerprint"`
	Goal            string   `json:"goal"`
	Controls        string   `json:"controls"`
	SuccessCriteria []string `json:"successCriteria"`
	Steps           []Step   `json:"steps"`
	InitialResults  []Entry  `json:"initialResults,omitempty"`
}
type Step struct {
	ID                  string        `json:"id"`
	Title               string        `json:"title"`
	Agent               string        `json:"agent"`
	Assignment          string        `json:"assignment"`
	CompletionCondition string        `json:"completionCondition"`
	Prerequisite        bool          `json:"prerequisite"`
	QAScenarioID        string        `json:"qaScenarioID,omitempty"`
	Recovery            *StepRecovery `json:"recovery,omitempty"`
	// Group labels the adjacent steps that run at the same time; empty for a step that runs on its own.
	Group string `json:"group,omitempty"`
}
type Start struct {
	Fingerprint string `json:"fingerprint"`
	Step        int    `json:"step"`
	// Kept names the members of the starting group that passed before an interruption: they do not run again.
	Kept []string `json:"kept,omitempty"`
}
type Revision struct {
	ExpectedFingerprint string `json:"expectedFingerprint"`
	Plan                Plan   `json:"plan"`
	Step                int    `json:"step"`
}
type Result struct {
	Passed                 bool      `json:"passed"`
	Detail                 string    `json:"detail"`
	Build                  string    `json:"build"`
	ScenarioID             string    `json:"scenarioID,omitempty"`
	QARunID                string    `json:"qaRunID,omitempty"`
	Progress               *Progress `json:"progress,omitempty"`
	Interrupted            bool      `json:"interrupted,omitempty"`
	NeededInput            string    `json:"neededInput,omitempty"`
	RecoveryAttempt        int       `json:"recoveryAttempt,omitempty"`
	NextRecoveryAssignment string    `json:"nextRecoveryAssignment,omitempty"`
	FailureCause           string    `json:"failureCause,omitempty"`
	NextRecoveryReadOnly   bool      `json:"nextRecoveryReadOnly,omitempty"`
	PauseForOwner          bool      `json:"pauseForOwner,omitempty"`
	// ContinuedAfterFailure marks a failed step after which the run went on to the next step (a step that is not a prerequisite).
	ContinuedAfterFailure bool `json:"continuedAfterFailure,omitempty"`
}
type Progress struct {
	PassNumber       int               `json:"passNumber"`
	Activity         string            `json:"activity"`
	ScenarioCoverage []string          `json:"scenarioCoverage"`
	Bugs             []string          `json:"bugs"`
	Fixes            []string          `json:"fixes"`
	LatestChange     string            `json:"latestChange"`
	Blockers         []string          `json:"blockers"`
	BuildLogPath     *string           `json:"buildLogPath,omitempty"`
	CriteriaResults  []CriterionResult `json:"criteriaResults,omitempty"`
	ResolvedFailures []string          `json:"resolvedFailures,omitempty"`
}
type CriterionResult struct {
	Criterion string `json:"criterion"`
	Met       bool   `json:"met"`
	Evidence  string `json:"evidence"`
}
type Entry struct {
	StepID          string `json:"stepID"`
	PlanFingerprint string `json:"planFingerprint"`
	Result          Result `json:"result"`
}
type StepTask struct {
	Step            Step     `json:"step"`
	PlanFingerprint string   `json:"planFingerprint"`
	Goal            string   `json:"goal"`
	Controls        string   `json:"controls"`
	SuccessCriteria []string `json:"successCriteria"`
	PriorResults    []Entry  `json:"priorResults"`
	IsFinalStep      bool     `json:"isFinalStep"`
	RecoveryAttempt  int      `json:"recoveryAttempt,omitempty"`
	RecoveryReadOnly bool     `json:"recoveryReadOnly,omitempty"`
	// ContinuesAfterFailure tells the host, before the step runs, that the run goes on if this step fails, so the run record
	// follows the workflow's decision instead of making its own.
	ContinuesAfterFailure bool `json:"continuesAfterFailure,omitempty"`
	// GroupMembers lists the steps started together with this one, this one included, in plan order; empty when it runs alone.
	GroupMembers []string `json:"groupMembers,omitempty"`
}
type State struct {
	Status             string  `json:"status"`
	Current            int     `json:"current"`
	Reason             string  `json:"reason"`
	NeededInput        string  `json:"neededInput,omitempty"`
	RecoveryAttempts   int     `json:"recoveryAttempts,omitempty"`
	Fingerprint        string  `json:"fingerprint"`
	PendingFingerprint string  `json:"pendingFingerprint"`
	Results            []Entry `json:"results"`
}

func validatePlan(plan Plan) error {
	if plan.Fingerprint == "" || len(plan.Steps) == 0 {
		return fmt.Errorf("invalid plan")
	}
	seen := make(map[string]bool)
	for _, step := range plan.Steps {
		if step.ID == "" || step.Title == "" || step.Agent == "" || step.Assignment == "" || step.CompletionCondition == "" || seen[step.ID] {
			return fmt.Errorf("invalid step")
		}
		if step.Recovery != nil {
			if !step.Prerequisite || strings.TrimSpace(step.Recovery.Assignment) == "" || step.Recovery.MaxAttempts < 1 || step.Recovery.MaxAttempts > maxStepRecoveryAttempts {
				return fmt.Errorf("invalid step recovery")
			}
		}
		seen[step.ID] = true
	}
	return nil
}

// groupEnd returns the index after the last step that starts together with step current: the end of its group when the
// group may run at once (2 to maxGroupMembers adjacent steps with the same label, none with a recovery or a QA scenario,
// the plan's last step not among them), or current+1. A run that reaches a group inside it runs the members from there on.
func groupEnd(steps []Step, current int) int {
	if current < 0 || current >= len(steps) || steps[current].Group == "" {
		return current + 1
	}
	label := steps[current].Group
	start, end := current, current+1
	for start > 0 && steps[start-1].Group == label {
		start--
	}
	for end < len(steps) && steps[end].Group == label {
		end++
	}
	if end-start < 2 || end-start > maxGroupMembers || end >= len(steps) {
		return current + 1
	}
	for _, step := range steps[start:end] {
		if step.Recovery != nil || step.QAScenarioID != "" {
			return current + 1
		}
	}
	return end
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

// Execute coordinates separate host activities in order. Activities are never retried by Temporal:
// a lost worker may have made changes, and an automatic replay could repeat them.
func Execute(ctx workflow.Context, plan Plan) (State, error) {
	state := State{Status: "awaiting-approval", Current: -1, Fingerprint: plan.Fingerprint, Results: append([]Entry{}, plan.InitialResults...)}
	if err := validatePlan(plan); err != nil {
		return state, err
	}
	if err := workflow.SetQueryHandler(ctx, "state", func() (State, error) { return state, nil }); err != nil {
		return state, err
	}
	// A failed step that is not a prerequisite is recorded and the run goes on (BUG-130). A run started before this change keeps
	// pausing on every failed step, so that its history replays as it was written.
	failureGatesOnlyPrerequisites := workflow.GetVersion(ctx, nonPrerequisiteFailureContinues, workflow.DefaultVersion, 1) == 1
	// The members of a group start together (cockpit-runs-independent-plan-steps-side-by-side). A run started before this change
	// runs every step on its own, so that its history replays as it was written.
	runsGroups := workflow.GetVersion(ctx, parallelStepGroups, workflow.DefaultVersion, 1) == 1
	// A failed prerequisite recovery may try distinct authorized remedies within bounds (reliable-unattended-co-pilot-runs).
	// A run started before this change keeps the single-assignment recovery path so that its history replays as it was written.
	supportsMultiRemedyRecovery := workflow.GetVersion(ctx, autonomousRecoveryV2, workflow.DefaultVersion, 1) == 1
	// Failed final verification may run bounded continuation or pause for owner input, and remedies already tried are never repeated.
	// A run started before this change keeps the earlier behavior so that its history replays as it was written.
	supportsFinalVerificationContinuation := workflow.GetVersion(ctx, finalVerificationContinuationV1, workflow.DefaultVersion, 1) == 1
	// A revision accepted while a step ran covers the steps after it (cockpit-runs-to-the-end-the-supervisor-decides). When that
	// step fails, the revision is withdrawn so that the failure is recovered or decided, not skipped. A run started before this
	// change keeps applying it, so that its history replays as it was written.
	withdrawsLaterRevision := workflow.GetVersion(ctx, laterRevisionAfterFailureV1, workflow.DefaultVersion, 1) == 1
	starts := workflow.GetSignalChannel(ctx, "approve")
	controls := workflow.GetSignalChannel(ctx, "control")
	revisions := workflow.GetSignalChannel(ctx, "replan")
	var pending *Revision
	failedPrerequisite := false
	recoveryAttempts := 0
	var failedRemedies map[string]bool
	var triedRemedies map[string]bool
	// The members of the group at Current that passed in its current pass: a retry runs only the others. Nil outside a group.
	var groupPassed map[string]bool
	acceptRevision := func(revision Revision) {
		if revision.ExpectedFingerprint != plan.Fingerprint || revision.Plan.Fingerprint == plan.Fingerprint || validatePlan(revision.Plan) != nil || revision.Step < 0 || revision.Step >= len(revision.Plan.Steps) {
			return
		}
		if failedPrerequisite && revisionBypassesPrerequisite(revision, state.Results) {
			return
		}
		pending = &revision
		state.PendingFingerprint = revision.Plan.Fingerprint
	}
	applyRevision := func() {
		plan = pending.Plan
		state.Current = pending.Step
		state.Fingerprint = plan.Fingerprint
		state.PendingFingerprint = ""
		state.Status = "running"
		state.Reason = ""
		state.NeededInput = ""
		state.RecoveryAttempts = 0
		failedPrerequisite = false
		recoveryAttempts = 0
		failedRemedies = nil
		triedRemedies = nil
		groupPassed = nil
		pending = nil
	}
	for state.Status == "awaiting-approval" {
		selector := workflow.NewSelector(ctx)
		selector.AddReceive(starts, func(channel workflow.ReceiveChannel, _ bool) {
			var start Start
			channel.Receive(ctx, &start)
			if start.Fingerprint == plan.Fingerprint && start.Step >= 0 && start.Step < len(plan.Steps) {
				state.Current = start.Step
				state.Status = "running"
				if runsGroups && len(start.Kept) > 0 {
					groupPassed = map[string]bool{}
					for _, step := range plan.Steps[start.Step:groupEnd(plan.Steps, start.Step)] {
						for _, id := range start.Kept {
							if id == step.ID {
								groupPassed[id] = true
							}
						}
					}
				}
			}
		})
		selector.AddReceive(controls, func(channel workflow.ReceiveChannel, _ bool) {
			var command string
			channel.Receive(ctx, &command)
			if command == "stop" {
				state.Status = "stopped"
			}
		})
		selector.Select(ctx)
	}
	if state.Status == "stopped" {
		return state, nil
	}
	ctx = workflow.WithActivityOptions(ctx, workflow.ActivityOptions{
		StartToCloseTimeout: 30 * 24 * time.Hour,
		HeartbeatTimeout:    30 * time.Second,
		WaitForCancellation: true,
		RetryPolicy:         &temporal.RetryPolicy{MaximumAttempts: 1},
	})
	runActivity := func(task StepTask) (Result, error, string) {
		var result Result
		activityCtx, cancelActivity := workflow.WithCancel(ctx)
		defer cancelActivity()
		future := workflow.ExecuteActivity(activityCtx, "cockpit.run-step", task)
		var err error
		completed := false
		interruption := ""
		var command string
		for !completed {
			selector := workflow.NewSelector(ctx)
			selector.AddFuture(future, func(f workflow.Future) { err = f.Get(ctx, &result); completed = true })
			selector.AddReceive(controls, func(channel workflow.ReceiveChannel, _ bool) {
				channel.Receive(ctx, &command)
				if command == "stop" || (command == "pause" && interruption == "") {
					interruption = command
					cancelActivity()
				}
			})
			selector.AddReceive(revisions, func(channel workflow.ReceiveChannel, _ bool) {
				var revision Revision
				channel.Receive(ctx, &revision)
				acceptRevision(revision)
			})
			selector.Select(ctx)
		}
		return result, err, interruption
	}
	waitStoppedAfterInterruption := func(reason string) (State, error) {
		state.Status = "interrupted"
		state.Reason = reason
		var command string
		for {
			controls.Receive(ctx, &command)
			if command == "stop" {
				state.Status = "stopped"
				return state, nil
			}
		}
	}
	// runGroup starts every step of indices at once and waits until each has ended. Stop or pause cancels them all; an activity
	// error cancels the others, and the group returns the first error.
	runGroup := func(indices []int) ([]Result, error, string) {
		type member struct {
			future workflow.Future
			cancel workflow.CancelFunc
			done   bool
			result Result
		}
		ids := make([]string, len(indices))
		for k, index := range indices {
			ids[k] = plan.Steps[index].ID
		}
		prior := append([]Entry{}, state.Results...)
		members := make([]*member, len(indices))
		for k, index := range indices {
			step := plan.Steps[index]
			activityCtx, cancel := workflow.WithCancel(ctx)
			members[k] = &member{cancel: cancel, future: workflow.ExecuteActivity(activityCtx, "cockpit.run-step", StepTask{
				Step:                  step,
				PlanFingerprint:       plan.Fingerprint,
				Goal:                  plan.Goal,
				Controls:              plan.Controls,
				SuccessCriteria:       plan.SuccessCriteria,
				PriorResults:          append([]Entry{}, prior...),
				ContinuesAfterFailure: failureGatesOnlyPrerequisites && !step.Prerequisite,
				GroupMembers:          ids,
			})}
		}
		cancelAll := func() {
			for _, m := range members {
				if !m.done {
					m.cancel()
				}
			}
		}
		var firstErr error
		interruption := ""
		remaining := len(members)
		for remaining > 0 {
			selector := workflow.NewSelector(ctx)
			for _, m := range members {
				if m.done {
					continue
				}
				m := m
				selector.AddFuture(m.future, func(f workflow.Future) {
					err := f.Get(ctx, &m.result)
					m.done = true
					remaining--
					if err != nil && firstErr == nil && interruption == "" {
						firstErr = err
						cancelAll()
					}
				})
			}
			selector.AddReceive(controls, func(channel workflow.ReceiveChannel, _ bool) {
				var command string
				channel.Receive(ctx, &command)
				if command == "stop" || (command == "pause" && interruption == "") {
					interruption = command
					cancelAll()
				}
			})
			selector.AddReceive(revisions, func(channel workflow.ReceiveChannel, _ bool) {
				var revision Revision
				channel.Receive(ctx, &revision)
				acceptRevision(revision)
			})
			selector.Select(ctx)
		}
		results := make([]Result, len(members))
		for k, m := range members {
			m.cancel()
			results[k] = m.result
		}
		return results, firstErr, interruption
	}
	// waitAfterFailure holds the run paused on a failed step until the person retries, stops or an approved revision arrives;
	// it reports whether the run was stopped.
	waitAfterFailure := func(reason string, needed string) bool {
		var command string
		state.Status = "paused"
		state.Reason = reason
		state.NeededInput = needed
		for state.Status == "paused" {
			if pending != nil {
				applyRevision()
				break
			}
			selector := workflow.NewSelector(ctx)
			selector.AddReceive(controls, func(channel workflow.ReceiveChannel, _ bool) {
				channel.Receive(ctx, &command)
				if command == "stop" {
					state.Status = "stopped"
				}
				if command == "retry" {
					state.Status = "running"
					state.Reason = ""
					state.NeededInput = ""
					state.RecoveryAttempts = 0
					failedPrerequisite = false
					recoveryAttempts = 0
					failedRemedies = nil
					triedRemedies = nil
				}
			})
			selector.AddReceive(revisions, func(channel workflow.ReceiveChannel, _ bool) {
				var revision Revision
				channel.Receive(ctx, &revision)
				acceptRevision(revision)
			})
			selector.Select(ctx)
		}
		return state.Status == "stopped"
	}
	for state.Current < len(plan.Steps) {
		// Commands are applied only at a step boundary.
		var command string
		for controls.ReceiveAsync(&command) {
			if command == "stop" {
				state.Status = "stopped"
				return state, nil
			}
			if command == "pause" {
				state.Status = "paused"
				state.Reason = "Paused by user"
			}
		}
		for state.Status == "paused" {
			if pending != nil {
				applyRevision()
				break
			}
			selector := workflow.NewSelector(ctx)
			selector.AddReceive(controls, func(channel workflow.ReceiveChannel, _ bool) {
				channel.Receive(ctx, &command)
				if command == "stop" {
					state.Status = "stopped"
				}
				if command == "resume" {
					state.Status = "running"
					state.Reason = ""
				}
			})
			selector.AddReceive(revisions, func(channel workflow.ReceiveChannel, _ bool) {
				var revision Revision
				channel.Receive(ctx, &revision)
				acceptRevision(revision)
			})
			selector.Select(ctx)
		}
		if state.Status == "stopped" {
			return state, nil
		}
		if end := groupEnd(plan.Steps, state.Current); runsGroups && end-state.Current > 1 {
			if groupPassed == nil {
				groupPassed = map[string]bool{}
			}
			var indices []int
			for index := state.Current; index < end; index++ {
				if !groupPassed[plan.Steps[index].ID] {
					indices = append(indices, index)
				}
			}
			var results []Result
			if len(indices) > 0 {
				var err error
				var interruption string
				results, err, interruption = runGroup(indices)
				if interruption == "stop" {
					state.Status = "stopped"
					return state, nil
				}
				if interruption == "pause" {
					return waitStoppedAfterInterruption("The agents were interrupted; detached background processes may still be running.")
				}
				if err != nil {
					return waitStoppedAfterInterruption(err.Error())
				}
			}
			// The results go in plan order whatever order the members ended in; only a failed prerequisite pauses the run.
			pauseReason, pauseNeeded, failed := "", "", false
			for k, index := range indices {
				step := plan.Steps[index]
				result := results[k]
				result.ContinuedAfterFailure = !result.Passed && failureGatesOnlyPrerequisites && !step.Prerequisite
				state.Results = append(state.Results, Entry{StepID: step.ID, PlanFingerprint: plan.Fingerprint, Result: result})
				if result.Passed {
					groupPassed[step.ID] = true
				} else if !result.ContinuedAfterFailure && !failed {
					failed = true
					pauseReason = result.Detail
					pauseNeeded = strings.TrimSpace(result.NeededInput)
				}
			}
			var revision Revision
			for revisions.ReceiveAsync(&revision) {
				acceptRevision(revision)
			}
			if failed {
				failedPrerequisite = true
				if pending != nil && revisionBypassesPrerequisite(*pending, state.Results) {
					pending = nil
					state.PendingFingerprint = ""
				}
				if waitAfterFailure(pauseReason, pauseNeeded) {
					return state, nil
				}
				continue
			}
			failedPrerequisite = false
			recoveryAttempts = 0
			failedRemedies = nil
			triedRemedies = nil
			state.RecoveryAttempts = 0
			state.NeededInput = ""
			groupPassed = nil
			if pending != nil {
				applyRevision()
				continue
			}
			state.Current = end
			continue
		}
		groupPassed = nil
		step := plan.Steps[state.Current]
		isFinalStep := state.Current == len(plan.Steps)-1
		continuesAfterFailure := failureGatesOnlyPrerequisites && !step.Prerequisite
		result, err, interruption := runActivity(StepTask{
			Step:                  step,
			PlanFingerprint:       plan.Fingerprint,
			Goal:                  plan.Goal,
			Controls:              plan.Controls,
			SuccessCriteria:       plan.SuccessCriteria,
			PriorResults:          append([]Entry{}, state.Results...),
			IsFinalStep:           isFinalStep,
			ContinuesAfterFailure: continuesAfterFailure,
		})
		if interruption == "stop" {
			state.Status = "stopped"
			return state, nil
		}
		if interruption == "pause" {
			return waitStoppedAfterInterruption("The agent was interrupted; detached background processes may still be running.")
		}
		if err != nil {
			// The activity may have changed the world before failing. Never repeat it here.
			return waitStoppedAfterInterruption(err.Error())
		}
		// The workflow decides, never the host's answer: only a step that is not a prerequisite lets the run go on after failing,
		// unless final verification requires bounded continuation or an explicit owner pause.
		if supportsFinalVerificationContinuation {
			needsFinalContinuation := isFinalStep && !result.Passed && (strings.TrimSpace(result.NextRecoveryAssignment) != "" || result.PauseForOwner)
			explicitOwnerPause := !result.Passed && result.PauseForOwner
			result.ContinuedAfterFailure = !result.Passed && continuesAfterFailure && !needsFinalContinuation && !explicitOwnerPause
		} else {
			result.ContinuedAfterFailure = !result.Passed && continuesAfterFailure
		}
		state.Results = append(state.Results, Entry{StepID: step.ID, PlanFingerprint: plan.Fingerprint, Result: result})
		var revision Revision
		for revisions.ReceiveAsync(&revision) {
			acceptRevision(revision)
		}
		if !result.Passed && !result.ContinuedAfterFailure {
			pauseReason := result.Detail
			pauseNeeded := strings.TrimSpace(result.NeededInput)
			if !supportsMultiRemedyRecovery {
				if step.Prerequisite && step.Recovery != nil && strings.TrimSpace(step.Recovery.Assignment) != "" && recoveryAttempts < step.Recovery.MaxAttempts && pending == nil {
					recoveryAttempts++
					state.RecoveryAttempts = recoveryAttempts
					recStep := step
					recStep.Title = fmt.Sprintf("Recover prerequisite: %s (attempt %d/%d)", step.Title, recoveryAttempts, step.Recovery.MaxAttempts)
					recStep.Assignment = step.Recovery.Assignment
					recStep.CompletionCondition = fmt.Sprintf("Blocker resolved so prerequisite %q can be re-checked.", step.Title)
					recStep.QAScenarioID = ""
					recResult, recErr, recInterruption := runActivity(StepTask{
						Step:            recStep,
						PlanFingerprint: plan.Fingerprint,
						Goal:            plan.Goal,
						Controls:        plan.Controls,
						SuccessCriteria: plan.SuccessCriteria,
						PriorResults:    append([]Entry{}, state.Results...),
						IsFinalStep:     false,
						RecoveryAttempt: recoveryAttempts,
					})
					if recInterruption == "stop" {
						state.Status = "stopped"
						return state, nil
					}
					if recInterruption == "pause" {
						return waitStoppedAfterInterruption("The agent was interrupted; detached background processes may still be running.")
					}
					if recErr != nil {
						return waitStoppedAfterInterruption(recErr.Error())
					}
					recResult.RecoveryAttempt = recoveryAttempts
					state.Results = append(state.Results, Entry{StepID: step.ID, PlanFingerprint: plan.Fingerprint, Result: recResult})
					for revisions.ReceiveAsync(&revision) {
						acceptRevision(revision)
					}
					if recResult.Passed {
						if pending != nil {
							if revisionBypassesPrerequisite(*pending, state.Results) {
								pending = nil
								state.PendingFingerprint = ""
							} else {
								applyRevision()
							}
						}
						continue
					}
					if strings.TrimSpace(recResult.Detail) != "" {
						pauseReason = recResult.Detail
					}
					if strings.TrimSpace(recResult.NeededInput) != "" {
						pauseNeeded = strings.TrimSpace(recResult.NeededInput)
					}
				}
			} else if supportsFinalVerificationContinuation {
				if !result.PauseForOwner && (step.Prerequisite || isFinalStep) && pending == nil {
					maxAttempts := 0
					remedyAssignment := ""
					remedyReadOnly := result.NextRecoveryReadOnly
					if step.Recovery != nil && strings.TrimSpace(step.Recovery.Assignment) != "" {
						maxAttempts = step.Recovery.MaxAttempts
						if maxAttempts > maxStepRecoveryAttempts {
							maxAttempts = maxStepRecoveryAttempts
						}
						remedyAssignment = strings.TrimSpace(result.NextRecoveryAssignment)
						if remedyAssignment == "" && !triedRemedies[strings.TrimSpace(step.Recovery.Assignment)] {
							remedyAssignment = strings.TrimSpace(step.Recovery.Assignment)
						}
					} else if strings.TrimSpace(result.NextRecoveryAssignment) != "" {
						maxAttempts = maxStepRecoveryAttempts
						remedyAssignment = strings.TrimSpace(result.NextRecoveryAssignment)
					}
					recovered := false
					for recoveryAttempts < maxAttempts && remedyAssignment != "" && pending == nil {
						if failedRemedies[remedyAssignment] || triedRemedies[remedyAssignment] {
							break
						}
						recoveryAttempts++
						state.RecoveryAttempts = recoveryAttempts
						if triedRemedies == nil {
							triedRemedies = map[string]bool{}
						}
						triedRemedies[remedyAssignment] = true
						recStep := step
						if isFinalStep && !step.Prerequisite {
							recStep.Title = fmt.Sprintf("Recover final verification: %s (attempt %d/%d)", step.Title, recoveryAttempts, maxAttempts)
							recStep.CompletionCondition = fmt.Sprintf("Gap resolved so final verification %q can be re-checked.", step.Title)
						} else {
							recStep.Title = fmt.Sprintf("Recover prerequisite: %s (attempt %d/%d)", step.Title, recoveryAttempts, maxAttempts)
							recStep.CompletionCondition = fmt.Sprintf("Blocker resolved so prerequisite %q can be re-checked.", step.Title)
						}
						recStep.Assignment = remedyAssignment
						recStep.QAScenarioID = ""
						recResult, recErr, recInterruption := runActivity(StepTask{
							Step:             recStep,
							PlanFingerprint:  plan.Fingerprint,
							Goal:             plan.Goal,
							Controls:         plan.Controls,
							SuccessCriteria:  plan.SuccessCriteria,
							PriorResults:     append([]Entry{}, state.Results...),
							IsFinalStep:      false,
							RecoveryAttempt:  recoveryAttempts,
							RecoveryReadOnly: remedyReadOnly,
						})
						if recInterruption == "stop" {
							state.Status = "stopped"
							return state, nil
						}
						if recInterruption == "pause" {
							return waitStoppedAfterInterruption("The agent was interrupted; detached background processes may still be running.")
						}
						if recErr != nil {
							return waitStoppedAfterInterruption(recErr.Error())
						}
						recResult.RecoveryAttempt = recoveryAttempts
						state.Results = append(state.Results, Entry{StepID: step.ID, PlanFingerprint: plan.Fingerprint, Result: recResult})
						for revisions.ReceiveAsync(&revision) {
							acceptRevision(revision)
						}
						if recResult.Passed {
							if pending != nil {
								if revisionBypassesPrerequisite(*pending, state.Results) {
									pending = nil
									state.PendingFingerprint = ""
								} else {
									applyRevision()
								}
							}
							recovered = true
							break
						}
						if failedRemedies == nil {
							failedRemedies = map[string]bool{}
						}
						failedRemedies[remedyAssignment] = true
						if strings.TrimSpace(recResult.Detail) != "" {
							pauseReason = recResult.Detail
						}
						if strings.TrimSpace(recResult.NeededInput) != "" {
							pauseNeeded = strings.TrimSpace(recResult.NeededInput)
						}
						if recResult.PauseForOwner {
							break
						}
						if recoveryAttempts < maxAttempts && pending == nil {
							next := strings.TrimSpace(recResult.NextRecoveryAssignment)
							if next != "" && !failedRemedies[next] && !triedRemedies[next] {
								remedyAssignment = next
								remedyReadOnly = recResult.NextRecoveryReadOnly
								continue
							}
						}
						break
					}
					if recovered {
						continue
					}
				}
			} else if step.Prerequisite && pending == nil {
				maxAttempts := 0
				remedyAssignment := ""
				if step.Recovery != nil && strings.TrimSpace(step.Recovery.Assignment) != "" {
					maxAttempts = step.Recovery.MaxAttempts
					if maxAttempts > maxStepRecoveryAttempts {
						maxAttempts = maxStepRecoveryAttempts
					}
					remedyAssignment = strings.TrimSpace(result.NextRecoveryAssignment)
					if remedyAssignment == "" {
						remedyAssignment = strings.TrimSpace(step.Recovery.Assignment)
					}
				} else if strings.TrimSpace(result.NextRecoveryAssignment) != "" {
					maxAttempts = maxStepRecoveryAttempts
					remedyAssignment = strings.TrimSpace(result.NextRecoveryAssignment)
				}
				recovered := false
				for recoveryAttempts < maxAttempts && remedyAssignment != "" && pending == nil {
					if failedRemedies[remedyAssignment] {
						break
					}
					recoveryAttempts++
					state.RecoveryAttempts = recoveryAttempts
					recStep := step
					recStep.Title = fmt.Sprintf("Recover prerequisite: %s (attempt %d/%d)", step.Title, recoveryAttempts, maxAttempts)
					recStep.Assignment = remedyAssignment
					recStep.CompletionCondition = fmt.Sprintf("Blocker resolved so prerequisite %q can be re-checked.", step.Title)
					recStep.QAScenarioID = ""
					recResult, recErr, recInterruption := runActivity(StepTask{
						Step:            recStep,
						PlanFingerprint: plan.Fingerprint,
						Goal:            plan.Goal,
						Controls:        plan.Controls,
						SuccessCriteria: plan.SuccessCriteria,
						PriorResults:    append([]Entry{}, state.Results...),
						IsFinalStep:     false,
						RecoveryAttempt: recoveryAttempts,
					})
					if recInterruption == "stop" {
						state.Status = "stopped"
						return state, nil
					}
					if recInterruption == "pause" {
						return waitStoppedAfterInterruption("The agent was interrupted; detached background processes may still be running.")
					}
					if recErr != nil {
						return waitStoppedAfterInterruption(recErr.Error())
					}
					recResult.RecoveryAttempt = recoveryAttempts
					state.Results = append(state.Results, Entry{StepID: step.ID, PlanFingerprint: plan.Fingerprint, Result: recResult})
					for revisions.ReceiveAsync(&revision) {
						acceptRevision(revision)
					}
					if recResult.Passed {
						if pending != nil {
							if revisionBypassesPrerequisite(*pending, state.Results) {
								pending = nil
								state.PendingFingerprint = ""
							} else {
								applyRevision()
							}
						}
						recovered = true
						break
					}
					if failedRemedies == nil {
						failedRemedies = map[string]bool{}
					}
					failedRemedies[remedyAssignment] = true
					if strings.TrimSpace(recResult.Detail) != "" {
						pauseReason = recResult.Detail
					}
					if strings.TrimSpace(recResult.NeededInput) != "" {
						pauseNeeded = strings.TrimSpace(recResult.NeededInput)
					}
					if recoveryAttempts < maxAttempts && pending == nil {
						next := strings.TrimSpace(recResult.NextRecoveryAssignment)
						if next != "" && !failedRemedies[next] {
							remedyAssignment = next
							continue
						}
					}
					break
				}
				if recovered {
					continue
				}
			}
			failedPrerequisite = step.Prerequisite
			if pending != nil && failedPrerequisite && revisionBypassesPrerequisite(*pending, state.Results) {
				pending = nil
				state.PendingFingerprint = ""
			}
			// A revision accepted while the step (or its recovery) ran and starting after it would skip the failed step: it is
			// withdrawn, so the run waits at the step. Here, after recovery, so that a pending revision still holds recovery back
			// as the host's record expects.
			if withdrawsLaterRevision && pending != nil && pending.Step > state.Current {
				pending = nil
				state.PendingFingerprint = ""
			}
			if waitAfterFailure(pauseReason, pauseNeeded) {
				return state, nil
			}
			continue
		}
		failedPrerequisite = false
		recoveryAttempts = 0
		failedRemedies = nil
		triedRemedies = nil
		state.RecoveryAttempts = 0
		state.NeededInput = ""
		if pending != nil {
			applyRevision()
			continue
		}
		state.Current++
	}
	state.Status = "finished"
	state.Current = -1
	return state, nil
}
