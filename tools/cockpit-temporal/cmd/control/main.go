package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"os"
	"time"

	cockpit "github.com/t-boris/MarkView/cockpit-temporal"
	"github.com/t-boris/MarkView/cockpit-temporal/localtls"
	"go.temporal.io/sdk/client"
)

type request struct {
	Address    string           `json:"address"`
	Queue      string           `json:"queue"`
	WorkflowID string           `json:"workflowID"`
	Action     string           `json:"action"`
	Plan       cockpit.Plan     `json:"plan"`
	Approval   cockpit.Start    `json:"approval"`
	Revision   cockpit.Revision `json:"revision"`
	Command    string           `json:"command"`
	TLS        localtls.Files   `json:"tls"`
}

// actionRules holds, for every known action, what its request must carry.
var actionRules = map[string]func(request) error{
	"start":   checkStart,
	"approve": checkApproval,
	"replan":  checkRevision,
	"control": checkControl,
	"state":   func(request) error { return nil },
}

func validate(req request) error {
	host, _, err := net.SplitHostPort(req.Address)
	if err != nil || net.ParseIP(host) == nil || !net.ParseIP(host).IsLoopback() {
		return errors.New("a loopback Temporal address is required")
	}
	if req.WorkflowID == "" || len(req.WorkflowID) > 200 {
		return errors.New("a valid workflow ID is required")
	}
	check, known := actionRules[req.Action]
	if !known {
		return errors.New("unknown action")
	}
	return check(req)
}

func checkStart(req request) error {
	if req.Queue == "" || req.Plan.Fingerprint == "" {
		return errors.New("a queue and plan are required")
	}
	return nil
}

func checkApproval(req request) error {
	if req.Approval.Fingerprint == "" || req.Approval.Step < 0 {
		return errors.New("an approval is required")
	}
	return nil
}

func checkRevision(req request) error {
	if req.Revision.ExpectedFingerprint == "" || req.Revision.Plan.Fingerprint == "" || req.Revision.Step < 0 {
		return errors.New("a reviewed revision and starting step are required")
	}
	return nil
}

func checkControl(req request) error {
	switch req.Command {
	case "pause", "resume", "retry", "stop", "finish":
		return nil
	}
	return errors.New("unknown control")
}

func dial(req request) (client.Client, error) {
	tlsConfig, err := localtls.Client(req.TLS)
	if err != nil {
		return nil, errors.New("local Temporal credentials unavailable")
	}
	return client.Dial(client.Options{HostPort: req.Address, Logger: cockpit.QuietSDKLogger{}, ConnectionOptions: client.ConnectionOptions{TLS: tlsConfig}})
}

func run(req request) (any, error) {
	if err := validate(req); err != nil {
		return nil, err
	}
	c, err := dial(req)
	if err != nil {
		return nil, err
	}
	defer c.Close()
	ctx, cancel := context.WithTimeout(context.Background(), 15*time.Second)
	defer cancel()
	return perform(ctx, c, req)
}

func perform(ctx context.Context, c client.Client, req request) (any, error) {
	switch req.Action {
	case "start":
		return startRun(ctx, c, req)
	case "approve":
		return nil, c.SignalWorkflow(ctx, req.WorkflowID, "", "approve", req.Approval)
	case "replan":
		return nil, c.SignalWorkflow(ctx, req.WorkflowID, "", "replan", req.Revision)
	case "control":
		return nil, c.SignalWorkflow(ctx, req.WorkflowID, "", "control", req.Command)
	case "state":
		return queryState(ctx, c, req.WorkflowID)
	}
	return nil, errors.New("unknown action")
}

func startRun(ctx context.Context, c client.Client, req request) (any, error) {
	execution, err := c.ExecuteWorkflow(ctx, client.StartWorkflowOptions{ID: req.WorkflowID, TaskQueue: req.Queue}, cockpit.Execute, req.Plan)
	if err != nil {
		return nil, err
	}
	return map[string]string{"workflowID": execution.GetID(), "runID": execution.GetRunID()}, nil
}

func queryState(ctx context.Context, c client.Client, workflowID string) (any, error) {
	value, err := c.QueryWorkflow(ctx, workflowID, "", "state")
	if err != nil {
		return nil, err
	}
	var state cockpit.State
	if err := value.Get(&state); err != nil {
		return nil, err
	}
	return state, nil
}

func main() {
	var req request
	if err := json.NewDecoder(io.LimitReader(os.Stdin, 1<<20)).Decode(&req); err != nil {
		fmt.Fprintln(os.Stderr, "invalid request")
		os.Exit(2)
	}
	value, err := run(req)
	if err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
	if err := json.NewEncoder(os.Stdout).Encode(value); err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
}
