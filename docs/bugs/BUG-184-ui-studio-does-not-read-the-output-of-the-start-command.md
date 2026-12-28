---
type: bug
id: BUG-184
title: "UI Studio: the output of the start command is not read, so its instructions are never followed"
status: in-review
severity: high
reporter: Boris Tsekinovsky
created: 2026-12-28
provenance: Created by an AI agent through MarkView from Boris, 2026-12-28 ("in UI Studio I cannot start the application: it runs npm start and does not look at the output at all, and the instructions are there")
schema: 1
updated: 2026-12-28
---

# UI Studio: the output of the start command is not read, so its instructions are never followed

## Summary

UI Studio starts the project's development server and looks in its output for one thing: a local address. When the
server does not come up, the person gets a general sentence ("The development server stopped (exit 1)", "did not
print an address within 3 minutes"), the raw output and a "Try again" button. What the output says must be done
first (build, set the project up, copy the example settings, use the development script) is left to the person,
and "Try again" repeats the same start.

The report is from a project on another computer: its output is not available here.

## Cause

Nothing reads the output of the start command for its meaning. `awaitAddress` searches it for an address, and the
failure paths of `StudioSession.startServer` only show it.

## Decision of the owner

Boris, 2026-12-28: the command the output asks for is run by MarkView itself, with no question ("Всё сам"), rather
than offered as a button.

## Fix

A start that does not come up has its output read by the assistant, and what the output asks for is done
(`StudioStartAdvice`, `StudioSession.followOutput`):

- **When it is read.** The server ended; the packages did not install; the server printed something, then nothing
  for 30 seconds, and listens nowhere (it is read while it runs, so a server that waits for something is not waited
  for three minutes); or it printed no address in three minutes.
- **What the assistant answers** (`ui-studio:start`, with the command, how it ended, the end of the output, and the
  project to read): the commands to run first and, when it must change, the start command; "wait" for a server that
  is only slow; or what only the person can give, with the reason in one sentence.
- **What MarkView does.** It runs the commands in the application's folder, each to its end (ten minutes at most), in
  the environment the server is started with (the simulated services, the test database), shows their output where
  the server's is shown, and starts the server again, with the other start command when one was named. A command
  that fails is read in its turn. The output of one start is read four times at most, and a step that was done and
  did not help is not done again.
- **What MarkView never runs by itself**, whatever the assistant answers (`StudioStartAdvice.refusal`): a command
  with administrator rights, a recursive deletion, a reset, clean or push of the repository, a script piped from a
  download, signing in, deploying or publishing, dropping or resetting data. The person reads which command it is
  and why.
- **A database.** The assistant is told whether the server runs on UI Studio's test database. On the project's own
  database a command that writes to it is the person's.
- The state line says what is being done ("Reading the output of `npm start`", "Running `npm run build`: the output
  of the server asks for it"), the log keeps each step, and a start that cannot go on says why in place of "The
  development server stopped (exit 1)".

## Not done

- The project of the report is on another computer: its output was never seen and the fix was not run on it.
- Another start command is used for this session and is not written to the project: the next opening reads the
  output again (a few seconds). `.markview/preview.json` remains the way to declare it.
- A server that asks a question on its input and waits is told nothing (its input is closed, as before).
- A server that ends later, after it had come up, is shown as before; only a start is read.
- Not looked at in the installed app.

## Verification

- Hosted `UIStudioLifetimeHostTests`: 36 tests, 0 failures. The new test drives the session's own start seven ways with
  a stand-in assistant: a step run and the server up; "needs you" with nothing run; an administrator command named
  and not run; a step that did not help not done twice; another start command; a quiet server read after 2 s while
  it runs; a slow server left alone on "wait". A second test pins the refusals and the reading of the answer.
- The real assistant on ten invented outputs, three times each (a production start with no build, a missing
  secret, an example settings file to copy, a client to generate, a wrong Node version, a compiling server,
  migrations on the project's own database and on the test database, a sign-in, the project's own setup script):
  the same verdict in all three runs of every case. One run of one case differed first and was right to: the
  invented project did not list the tool its output named.
- The whole start once with the real assistant: the server that asks for its setup script was up in 9 seconds, the
  script ran once.

