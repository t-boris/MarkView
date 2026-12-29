---
type: bug
id: BUG-189
title: UI Studio starts a project's server on a port that cannot be bound
status: done
severity: medium
reporter: Boris Tsekinovsky
created: 2026-12-29
provenance: Created by an AI agent through MarkView
schema: 1
updated: 2026-12-29
---

# UI Studio starts a project's server on a port that cannot be bound

## Summary

When another project's server holds the port a project expects, UI Studio starts the project's own server on "the first port after it that nothing listens on" (BUG-156). It decides that by trying to connect on the loopback interface. A port that nobody answers on is not a port a server can take: a socket that is bound and does not listen yet (a server that is still starting), or one that does not answer within the half second of the test, holds it. The server then ends with "Address already in use" and the session fails. Seen on CI: `UIStudioSessionHostTests.testServerOfAnotherProject` failed this way on pull request #638 (run 52541704968, job hosted-tests (4), 2026-12-29) and passed when run again.

## Steps to reproduce

1. Run a server of another project on the port this project expects (for example 3000).
2. Let any process hold the next port without listening on it (bound on the IPv6 wildcard address).
3. Open UI Studio on this project.

## Expected

The project's server is started on a port it can take: the held port is passed over.

## Actual

UI Studio gives the held port in PORT; the server ends with OSError: [Errno 48] Address already in use and the session shows "`…` stopped (exit 1)".

## Environment

Unknown

## Fix

Pull request #640, version 8.15.1 (released 2026-12-29 as v8.15.1). `freePort(after:)` asks the system: a candidate is bound on every address, for IPv6 and IPv4, without marking the address for reuse, and let go at once (`WebAppPreview.canBind`).

## Not done

- Which process held the port on the CI runner is not in the log; the same message was reproduced with a holder of the same kind.
- A port taken between the test and the server's own bind is not closed: that window is the server's start time.

## Cause

`WebAppPreview.freePort(after:)` called a port free when nothing accepted a connection on the loopback interface. A socket that is bound and does not listen (a server that is still starting) holds the port and refuses the connection, so the held port was given to the project's server in PORT. Measured with eight kinds of holder: the connection test saw three, a bind test refuses all eight.

## Verification

- New check `checkHeldPortIsPassedOver` in `testServerOfAnotherProject`: the next port is held without listening and a session is started. Before the change it failed with the message seen on CI; now the server comes up on the port after the held one.
- `freePort(after:)`: a held port is not free while it is held and is free again when it is let go; a port a server listens on cannot be bound.
- `ui-studio-session-tests` 17 tests, `ui-studio-lifetime-tests` 38 tests, the port tests three times in a row.
- Clean Debug build with 0 warnings, SwiftLint 0, unused imports 0, architecture lint, pure tier 11 suites; CI of the pull request 13 of 13.
