package main

import (
	"context"
	"encoding/json"
	"flag"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"time"

	"github.com/t-boris/MarkView/cockpit-temporal/localserver"
)

func main() {
	runtime := flag.String("runtime", "", "private per-launch directory")
	state := flag.String("state", "", "private persistent directory")
	postgres := flag.String("postgres", "", "packaged PostgreSQL directory")
	supervisor := flag.String("supervisor", "", "packaged PostgreSQL supervisor")
	flag.Parse()
	// The app creates a private directory for each launch (localserver.IsRuntimeName). Remove it after normal shutdown
	// too, including when the parent app exits before it can clean up; only an empty directory is removed.
	appRuntime := filepath.IsAbs(*runtime) && localserver.IsRuntimeName(filepath.Base(*runtime))
	cleanupRuntime := func() {
		if appRuntime {
			_ = os.Remove(*runtime)
		}
	}
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	go func() { _, _ = io.Copy(io.Discard, os.Stdin); cancel() }()
	server, err := localserver.Start(ctx, localserver.Options{Runtime: *runtime, State: *state, PostgresBinaries: *postgres, PostgresSupervisor: *supervisor})
	if err != nil {
		cleanupRuntime()
		fmt.Fprintln(os.Stderr, "Local Temporal could not start; check its packaged dependencies and private storage.")
		os.Exit(1)
	}
	defer cleanupRuntime()
	defer server.Close()
	// This server holds its own directory's lock now, so the directories of servers that are gone can go.
	if appRuntime {
		localserver.SweepStaleRuntimes(*runtime, time.Now())
	}
	if err := json.NewEncoder(os.Stdout).Encode(server.Endpoint); err != nil {
		return
	}
	<-ctx.Done()
}
