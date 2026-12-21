---
type: bug
id: BUG-157
title: "UI Studio: an optional call on the simulated Electron bridge returns no promise"
status: in-review
severity: high
reporter: Boris Tsekinovsky
created: 2026-12-21
provenance: Created by an AI agent through MarkView
schema: 1
---

# UI Studio: an optional call on the simulated Electron bridge returns no promise

## Summary

In an Electron app shown by UI Studio, an optional call with spread arguments on a preload method (`backend.orders.getCapabilities?.(...args)`) breaks the page. Compilers turn it into `method.call.apply(method, [owner, ...args])`. The simulated bridge invents a member for every name, so `call` and `apply` became parts of the IPC address, the method passed as an argument was taken for a listener callback, and the call returned an unsubscribe function instead of a promise. Subscriptions written as `onEvent?.(callback)` are registered at `.../onEvent/call` for the same reason, so no simulated channel reaches them.

## Steps to reproduce

1. Open UI Studio on an Electron renderer built for a target without optional chaining
2. Let the page run `window.app.orders.getCapabilities?.(...args).then(...)`

## Expected

The call is a request to the method's own address and returns a promise; an optional subscription listens at the method's own address.

## Actual

`TypeError: work.then is not a function`; the dev server's error overlay covers the page, the preview is stale, and Fix data cannot repair it.

## Environment

MarkView 7.66.1, macOS
