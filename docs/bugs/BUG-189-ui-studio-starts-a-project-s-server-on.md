---
type: bug
id: BUG-189
title: UI Studio starts a project's server on a port that cannot be bound
status: in-progress
severity: medium
reporter: Boris Tsekinovsky
created: 2026-12-29
provenance: Created by an AI agent through MarkView
schema: 1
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
