---
type: bug
id: BUG-142
title: Cockpit loses control of its runs after macOS clears /tmp
status: in-progress
severity: high
reporter: Boris Tsekinovsky
created: 2026-12-17
provenance: Created by an AI agent through MarkView
schema: 1
---

# Cockpit loses control of its runs after macOS clears /tmp

## Summary

The Cockpit runtime keeps its per-launch TLS client identity (ca.pem, identity.pem, identity-key.pem) in /tmp/mvt-<uuid>/. macOS com.apple.tmp_cleaner (daily at 00:00) deletes old files in /tmp. The local Temporal server and worker keep running with the keys in memory, but every new request of the app through bin/control (state, replan, retry, stop) then fails with "local Temporal credentials unavailable". The app shows only a generic failure. An approved plan change of a paused run is saved as the run's pending revision before the replan signal is sent; when the signal fails, the revision stays pending, and every other revision is refused with a greyed "Review and approve changes" and no reason. The paused run cannot be continued or ended, and as an unfinished run it blocks every new Cockpit run of the project.

## Steps to reproduce

1. Start a Cockpit run in a project window and let it pause on a failed step (MarkView project, run "Build the Interactive Code Atlas", paused 2026-12-12 15:59 at step 17).
2. Keep the window open past the next midnight cleanup of /tmp at least three days after the runtime started (runtime /tmp/mvt-b6c4ea8c… created 2026-12-12 11:13; its TLS files were gone on 2026-12-17).
3. Generate a revised plan for the paused run and approve the changes.
4. Generate another plan, or try to start the feature's plan.

## Expected

The run takes the approved changes and continues, or the app says exactly why it cannot. Retry and End run work. A new plan can start once the old run is ended.

## Actual

Nothing happens after the approval: the run stays paused with the revision pending. The next plan shows "Review and approve changes" disabled with no explanation. bin/control exits 1 with "local Temporal credentials unavailable" for every request; the app reports only a generic command failure. The paused run blocks every new run of the project.

## Environment

MarkView 7.41.0 installed (same runtime code on main 7.54.0), macOS 27.2, project /Users/boris/github.com/MarkView. Server pid 64546 and worker pid 55612 still running; /tmp/mvt-b6c4ea8c-3adc-4024-b428-0e684f3e97b2 holds only embedded-postgres-*/postgres.log. broker-fabric's runtime /tmp/mvt-71b6b9f9… lost its keys on 2026-12-16.
