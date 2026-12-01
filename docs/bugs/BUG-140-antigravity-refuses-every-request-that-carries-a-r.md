---
type: bug
id: BUG-140
title: Antigravity refuses every request that carries a reasoning effort when a model is chosen
status: in-progress
severity: high
reporter: Boris Tsekinovsky
created: 2026-12-01
provenance: Created by an AI agent through MarkView
related: BUG-136
schema: 1
---

# Antigravity refuses every request that carries a reasoning effort when a model is chosen

## Summary

A MarkView request to Antigravity fails at once with "invalid model selection (--model "gemini-pro-orchestrator-neon" --effort "medium"): --effort is not supported for model "gemini-pro-orchestrator-neon"" (seen 2026-11-30 in the broker-fabric window, feature step "Process answers").

Cause: `AntigravityProvider.launch` passes the operation's effort as `--effort` together with the chosen `--model`. Every model id that `agy models` lists either carries its effort in the id (`gemini-4-neon-high`, `claude-opus-5-5-medium`) or has no effort at all (the Orchestrator models). Checked with agy 1.5.20 on 2026-11-30:
- `--model gemini-pro-orchestrator-neon --effort medium`: "--effort is not supported for model".
- `--model gemini-4-neon-high --effort medium`: "--model gemini-4-neon-high conflicts with --effort=medium"; the same effort (`--effort high`) is accepted.
- `--model gemini-4-neon --effort max`: "gemini-4-neon has no "max" effort (available: low, medium, high, xhigh)"; the family name takes an effort, but `agy models` does not list family names.
- No `--model` (Default) with `--effort medium` or `low`: accepted.

So every feature call ("low" for small calls, "medium" for explore, answers and apply), and every other AIOperation with an effort, fails whenever the person has chosen an Antigravity model whose effort differs, or an Orchestrator model. The hard-coded list before BUG-136 had the same shape (`gemini-4-argon-medium`), so this predates BUG-136.

## Steps to reproduce

1. In a project window choose Antigravity with the model Orchestrator (Neon) (or Gemini 4 Neon (High)) for the feature flow
2. Run a feature step that calls the assistant, for example Process answers
3. The step fails with "invalid model selection ... --effort ..."

## Expected

The request runs on the chosen Antigravity model; an effort agy cannot take with that model never makes the call fail.

## Actual

agy refuses the arguments before doing anything; the step shows "Antigravity failed: invalid model selection".

## Environment

macOS 27.2, MarkView 7.21.9, agy 1.5.20, 2026-11-30
