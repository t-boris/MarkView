---
type: bug
id: BUG-177
title: "UI Studio opens only the sign-in page of an application that reads its own database"
status: in-review
severity: high
reporter: Boris Tsekinovsky
created: 2026-12-27
provenance: Created by an AI agent through MarkView
schema: 1
updated: 2026-12-27
---

# UI Studio opens only the sign-in page of an application that reads its own database

## Summary

Boris (2026-12-27, NoDNA, MarkView 8.7.0): "When I open UI Studio it loads for a long time but cannot open anything
except the sign-in page. It finds the other pages, but when I try to open any of them it keeps loading and nothing
happens. First an error appears, then it disappears, then the sign-in page is shown again, and so on without end. The
UI of such a simple site must open without problems." Then: "We must emulate everything!!!" and "but this part was
never done!!! Do it urgently!!!"

Root causes, from `.dde/studio/session.log` and `.dde/studio/history.json` of the project:

1. NoDNA reads its accounts and every screen's data from PostgreSQL inside the server process. UI Studio simulated only
   what leaves the application over HTTP, so the simulated sign-in answered, the application looked the user up in its
   database, found nobody, and stayed on the sign-in page. DEC-007 had left the database "for a decision of its own".
2. The server was started with `AUTH_SECRET=markview-test-auth-secret` (25 characters). The application refuses a
   secret under 32 characters, so its sign-in action answered 500 before anything else.
3. The automatic repair asked the assistant for a signed-in scenario at every open and for every screen. The assistant
   answered each time (five times since 2026-12-21) that a scenario cannot change either cause; its reasons were not
   shown, the status said "Ready: every request is simulated" on the sign-in page, and the next open asked again. Each
   attempt tried a scenario for some seconds (the error that appears and disappears) and went back.
4. A request waited for two animation frames before the page's picture. A page nobody sees gets none (a tab in the
   background, a covered window), so a repair started by itself waited until the person returned.
5. A scenario's restoration steps ran as soon as the page was loaded and quiet, 0.8 s after the page arrived in one
   run, before React had taken the form over. The browser then posted the sign-in form itself and the server refused it
   ("Invalid Server Actions request"). The race is there at every open; it was lost after a restart of the server.
6. A restart of the development server left the old page alive. Its development client reloaded it when the server was
   back, in a race with the session's own load: either the reload cancelled that load ("The page did not finish
   loading", and then "Ready" on the sign-in page, because a load that failed was not kept as the restoration's
   problem), or the cancellation of the reload was taken for the end of the session's load and the steps were skipped.

Fix (DEC-016): the server is started on a test database beside the project's own, built by the project's migration
command and filled once by the assistant with test accounts and records; the seed is checked and saved with the
project. A secret's test value keeps the real one's length and alphabet. Saved scenarios get a test user the database
has. When a sign-in still cannot be made, the assistant's reasons are shown, the status says the application is on its
sign-in page, and the repair is not repeated by itself in that open. The picture's preparation waits 600 ms at most.
On a page React hydrates, a step waits until React has taken its element over (15 s at most, then the step fails and
says so). The page is replaced by an empty one before its server stops, only the session's own navigation ends the wait
for a load, and a load that fails is the restoration's problem until the next restoration.

## Steps to reproduce

1. Open NoDNA (Next.js with server components, drizzle on a local PostgreSQL, sign-in through a local GoTrue).
2. Open UI Studio and wait; choose any screen under Screens.

## Expected

The screens open signed in as a test user and show test data.

## Actual

Every screen ends on the sign-in page. The banner alternates between "Repairing by itself" and the sign-in page.

## Environment

MarkView 8.7.0, macOS 27.3, NoDNA at Next.js 16.5.3 with PostgreSQL 17 in Docker on 127.0.0.1.

## Verification

On a copy of NoDNA (the project's own folder and database were only read), in the Debug build driven by
`tools/tests/app-probe` with the real assistant (Claude Code), 2026-12-27:

- First open from nothing: the test database `nodna_markview_studio` was built by `npm run db:migrate` and filled on the
  assistant's first attempt in 2 min 24 s (one approved member, a family of 12 people); five saved scenarios were moved
  to the test user; the automatic repair then made the signed-in scenario, and the page went `/sign-in` → `/people`.
  The capture shows the People page with 12 people. 4.5 minutes in all, before the 3-second limit below.
- Second open on another saved screen (Family tree): signed in 6 s after the server started, no assistant call; the
  capture shows the tree with the test family. The Environment panel shows the project's database, the test database,
  the test user, the notes and the migration command.
- "Build Again" five times in a row in one session: the server restarted, the steps signed in each time
  (`POST /sign-in 200`, `/sign-in` → `/`). Before causes 5 and 6 were fixed, the second and third restart failed.
- The helper refuses a name that is not `<database>_markview_studio` and the project's own database, answers which
  test users a column lacks, refuses a lookup whose table name is not a name, and leaves the mark of the database
  unchanged when a statement fails.
- `UIStudioLifetimeHostTests`: `testTestDatabaseModel`, `testSecretTestValuesKeepTheRealLength`,
  `testServerConnectionsModel`. Package tests 454 passed, pure tier 11 suites passed, architecture lint and SwiftLint
  ratchet hold, `check:editor` and the vendor build leave the bundle unchanged.

Not checked: the installed app on Boris's NoDNA; a remote database and a project without a migration command in the app
(the model's answers for both are tested); "Prepare Test Data Again" by hand; projects on `pg` instead of `postgres`.

