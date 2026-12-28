---
type: bug
id: BUG-181
title: "X-Ray: one database is drawn twice, as its engine and as the product that provides it"
status: fixing
severity: medium
reporter: Boris Tsekinovsky
created: 2026-12-28
provenance: Created by an AI agent through MarkView from Boris, 2026-12-28 ("why do we have both PostgreSQL and the provider? Do we not use PostgreSQL at that provider?")
schema: 1
updated: 2026-12-28
---

# X-Ray: one database is drawn twice, as its engine and as the product that provides it

## Summary

A web project keeps its data in a managed PostgreSQL of a database provider and its sign-in data in the PostgreSQL of
an identity provider. The Deployment scene and the Deployment tab show a store "PostgreSQL" with "the files do not say
where it is" and, beside it, the database provider as an outside service. The application is linked to the first, its
backup job to both. It is one database. Listed as not done in BUG-180.

## Cause

The application map (`SystemMap`) lists services by product name, once for a product, and has no statement "this store
is provided by that product":

1. The inventory prompt says "list each product once under its short product name; a platform and a database on it are
   two services". The code reaches the database through a generic driver and a connection string, so the store is
   "PostgreSQL", proven by the compose file of local development.
2. A reader of one application names the target of a dump after the secret the script reads (the provider's name), and
   `addNamedServices` makes that name a second service.
3. Two different databases of the same engine (the application's and the identity provider's) are one service, because
   the name is the engine.
4. `SystemMap.overlay` adds every used service to the Deployment view under the root: nothing can stand on the place
   of its provider.

## Fix (planned)

- A service has `product` (what it is, when its name is its own) and `host` with `hostEvidence` (the managed product
  or platform that provides it in real use, when a line of the repository says so: the name of a secret or a variable,
  a deployment command, a provider's package, a comment). The inventory lists a server database, cache, bucket store or
  broker once for each separate one the applications connect to.
- A statement that reaches the provider for the same data is a statement about the store: its target is spelled as
  the store. A provider that nothing else reaches is no service of its own.
- In the Deployment view a store with a provider stands on a place named after the provider; a store without one stays
  one node with "the files do not say where it is".
- The documentation of a project is not read for this (Boris was asked; not answered, so the rule of the X-Ray stays:
  code and build or deployment declarations).

## Steps to reproduce

1. Open a project whose application reaches a managed database by a connection string and whose deploy scripts name
   the provider.
2. X-Ray, Living, Deployment.

## Expected

One database, on the place of its provider.

## Actual

The engine as a store without a place and the provider as an outside service.

## Environment

MarkView 8.10.0.

## Verification

Pending.
