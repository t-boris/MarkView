package cockpit

import (
	"strings"

	"go.temporal.io/sdk/workflow"
)

type groupMember struct {
	future workflow.Future
	cancel workflow.CancelFunc
	done   bool
	result Result
}

type groupMembers []*groupMember

func (members groupMembers) cancelUnfinished() {
	for _, member := range members {
		if !member.done {
			member.cancel()
		}
	}
}

// startGroup starts every step of indices at once.
func (run *planRun) startGroup(indices []int) groupMembers {
	ids := make([]string, len(indices))
	for k, index := range indices {
		ids[k] = run.plan.Steps[index].ID
	}
	prior := append([]Entry{}, run.state.Results...)
	members := make(groupMembers, len(indices))
	for k, index := range indices {
		step := run.plan.Steps[index]
		activityCtx, cancel := workflow.WithCancel(run.ctx)
		task := run.stepTask(step, append([]Entry{}, prior...))
		task.ContinuesAfterFailure = run.continuesAfterFailure(step)
		task.GroupMembers = ids
		members[k] = &groupMember{cancel: cancel, future: workflow.ExecuteActivity(activityCtx, "cockpit.run-step", task)}
	}
	return members
}

// groupWait is the progress of the wait for a started group.
type groupWait struct {
	members      groupMembers
	remaining    int
	interruption string
	firstErr     error
}

// settle takes the result of a member that has ended; the first activity error cancels the others.
func (run *planRun) settle(wait *groupWait, member *groupMember) func(workflow.Future) {
	return func(f workflow.Future) {
		err := f.Get(run.ctx, &member.result)
		member.done = true
		wait.remaining--
		if err != nil && wait.firstErr == nil && wait.interruption == "" {
			wait.firstErr = err
			wait.members.cancelUnfinished()
		}
	}
}

// runGroup starts every step of indices at once and waits until each has ended. Stop or pause cancels them all; an activity
// error cancels the others, and the group returns the first error.
func (run *planRun) runGroup(indices []int) ([]Result, string, error) {
	members := run.startGroup(indices)
	wait := &groupWait{members: members, remaining: len(members)}
	for wait.remaining > 0 {
		selector := workflow.NewSelector(run.ctx)
		for _, member := range members {
			if !member.done {
				selector.AddFuture(member.future, run.settle(wait, member))
			}
		}
		selector.AddReceive(run.controls, run.interruptOn(&wait.interruption, members.cancelUnfinished))
		selector.AddReceive(run.revisions, run.receiveRevision)
		selector.Select(run.ctx)
	}
	results := make([]Result, len(members))
	for k, m := range members {
		m.cancel()
		results[k] = m.result
	}
	return results, wait.interruption, wait.firstErr
}

// runGroupStage runs the group from the current step up to end and moves the run on; it reports whether the run has ended.
func (run *planRun) runGroupStage(end int) bool {
	if run.groupPassed == nil {
		run.groupPassed = map[string]bool{}
	}
	var indices []int
	for index := run.state.Current; index < end; index++ {
		if !run.groupPassed[run.plan.Steps[index].ID] {
			indices = append(indices, index)
		}
	}
	var results []Result
	if len(indices) > 0 {
		var interruption string
		var err error
		results, interruption, err = run.runGroup(indices)
		if run.endIfInterrupted(interruption, err, "The agents were interrupted; detached background processes may still be running.") {
			return true
		}
	}
	failure := run.recordGroup(indices, results)
	var revision Revision
	run.drainRevisions(&revision)
	if failure != nil {
		run.failedPrerequisite = true
		run.withdrawBypassingRevision()
		return run.waitAfterFailure(failure.reason, failure.needed)
	}
	run.resetFailure()
	run.groupPassed = nil
	if run.pending != nil {
		run.applyRevision()
		return false
	}
	run.state.Current = end
	return false
}

// recordGroup records the results in plan order, whatever order the members ended in, and returns why the run has to pause:
// only a failed prerequisite pauses it, and the first one gives the reason.
func (run *planRun) recordGroup(indices []int, results []Result) *pauseCause {
	var failure *pauseCause
	for k, index := range indices {
		step := run.plan.Steps[index]
		result := results[k]
		result.ContinuedAfterFailure = !result.Passed && run.continuesAfterFailure(step)
		run.record(step, result)
		if result.Passed {
			run.groupPassed[step.ID] = true
		} else if !result.ContinuedAfterFailure && failure == nil {
			failure = &pauseCause{reason: result.Detail, needed: strings.TrimSpace(result.NeededInput)}
		}
	}
	return failure
}
