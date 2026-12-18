---
type: bug
id: BUG-147
title: The app crashes when a terminal is closed while its PTY sources are still registered
status: in-progress
severity: high
reporter: Boris Tsekinovsky
created: 2026-12-18
provenance: Created by an AI agent through MarkView
related: BUG-146
schema: 1
---

# The app crashes when a terminal is closed while its PTY sources are still registered

## Summary

MarkView 7.58.0 crashed on 2026-12-18 at 11:59:33 (crash report MarkView-2026-12-18-115942.ips: EXC_BAD_ACCESS in libdispatch, _dispatch_source_merge_evt -> _dispatch_bug_kevent_vanished -> _dispatch_continuation_get_function_symbol). Ten seconds earlier a managed Cockpit run in another project had received the report of its "Build and release" step and closed the step's agent terminal. The crash ended that run mid-flight; it was then continued from step 1 (BUG-146).

Cause: `TerminalSession.terminate` and `TerminalSession.processExited` cancel the read source and the write source of the PTY master and close the master in the same call. Cancelling a dispatch source is asynchronous; closing its descriptor before the cancel handler has run is a client error in libdispatch ("monitored resource vanished before the source cancel handler was invoked"). A standalone program with the same sequence produces that libdispatch report; with the close moved after the cancel handlers it never does. Every other dispatch source in the app (PipeReader, the two file watchers) already closes its descriptor in the cancel handler; this is the only site (2 call sites).

## Steps to reproduce

1. Run a managed Cockpit plan, or open and close agent terminals repeatedly while they produce output
2. Each closed terminal cancels its PTY sources and closes the master at once
3. Rarely (a race) the app crashes in libdispatch with EXC_BAD_ACCESS

## Expected

Closing a terminal (by the person, by Cockpit after a step, or when its shell exits) never crashes the app: the PTY master is closed only after every dispatch source on it has finished cancelling.

## Actual

The master is closed right after `cancel()`; when the kernel reports the vanished descriptor for a source whose handler was already released, the app dies with SIGSEGV and every window, terminal and running Cockpit step is lost.

## Environment

MarkView 7.58.0, macOS 27.2 (Darwin 27.2.0), arm64
