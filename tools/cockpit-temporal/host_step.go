package cockpit

import "go.temporal.io/sdk/workflow"

// runActivity runs one step on the host; stop or pause cancel it. It returns the command that interrupted it, if any.
func (run *planRun) runActivity(task StepTask) (Result, string, error) {
	var result Result
	activityCtx, cancelActivity := workflow.WithCancel(run.ctx)
	defer cancelActivity()
	future := workflow.ExecuteActivity(activityCtx, "cockpit.run-step", task)
	var err error
	completed := false
	interruption := ""
	for !completed {
		selector := workflow.NewSelector(run.ctx)
		selector.AddFuture(future, func(f workflow.Future) { err = f.Get(run.ctx, &result); completed = true })
		selector.AddReceive(run.controls, run.interruptOn(&interruption, cancelActivity))
		selector.AddReceive(run.revisions, run.receiveRevision)
		selector.Select(run.ctx)
	}
	return result, interruption, err
}

// interruptOn handles a command received while steps run: stop always interrupts, pause only when nothing has yet.
func (run *planRun) interruptOn(interruption *string, cancel func()) func(workflow.ReceiveChannel, bool) {
	return func(channel workflow.ReceiveChannel, _ bool) {
		var command string
		channel.Receive(run.ctx, &command)
		if command == "stop" || (command == "pause" && *interruption == "") {
			*interruption = command
			cancel()
		}
	}
}

// endIfInterrupted ends the run when the step was stopped, paused or lost, and reports whether it did.
func (run *planRun) endIfInterrupted(interruption string, err error, pausedReason string) bool {
	switch {
	case interruption == "stop":
		run.state.Status = "stopped"
	case interruption == "pause":
		run.waitStoppedAfterInterruption(pausedReason)
	case err != nil:
		// The activity may have changed the world before failing. Never repeat it here.
		run.waitStoppedAfterInterruption(err.Error())
	default:
		return false
	}
	return true
}

// waitStoppedAfterInterruption holds an interrupted run until it is stopped.
func (run *planRun) waitStoppedAfterInterruption(reason string) {
	run.state.Status = "interrupted"
	run.state.Reason = reason
	var command string
	for {
		run.controls.Receive(run.ctx, &command)
		if command == "stop" {
			run.state.Status = "stopped"
			return
		}
	}
}
