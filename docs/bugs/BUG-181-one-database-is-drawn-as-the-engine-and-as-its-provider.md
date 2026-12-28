---
type: bug
id: BUG-181
title: "X-Ray: one database is drawn twice, as its engine and as the product that provides it"
status: in-review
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

## Fix

- `SystemMap.Service` has `product` (what it is, when its name is its own: "PostgreSQL" for "Auth database") and
  `host` with `hostEvidence` (the managed product or platform that provides it in real use). The inventory lists a
  server database, cache, broker or object store once for each separate one the applications connect to.
- The provider is kept only when the cited line is in its file, contains the provider's name and is not a comment
  (`Service.proveProvider`). The first real run showed why: the assistant took the provider from a comment of the
  compose file that was out of date.
- A statement that reaches the provider for the data it keeps, or the engine where the repository has one store of
  that engine, is a statement about the store (`nameStores`). A provider that nothing else reaches is no service.
- `SystemMap.overlay`: a service with a provider stands on a place named after it: a place the Deployment view draws
  under that name, an outside service of that name (it becomes the place), or a place of its own. Such a place is
  tagged `provider`: nothing of the repository is deployed to it, so the scene does not count it among the places the
  program ends up in, and its panel says who provides what stands on it.
- The inventory is given the names of the last reading, and a program or service that is still there keeps its name.
  Without it the same project came back with other application names, and the stored Deployment view no longer found
  them (two applications stood on "Place not stated").
- The stored application map is made again (`SystemMapQuestions.version` is part of its signature).
- Living, Applications: a service says its product and provider, with the line that shows the provider.
- The documentation of a project is not read for this (Boris was asked and did not answer; the rule of the X-Ray stays:
  code and build or deployment declarations).

## Not done

- Two stores of one engine and a statement that names only the engine: the statement stays about the engine, so a
  third node can appear. No rule can tell which store is meant.
- The names of things in the scene overlap more on a project with many test containers. Not part of this bug.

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

- Package tests: `testADatabaseAndTheProductThatProvidesItAreOneStore`, `testTwoDatabasesOfOneProductAreTwoStores`,
  `testAStoreStandsOnThePlaceOfItsProvider` (`SystemMapTests`).
- Hosted: `LivingPageHostTests.testTheDeploymentIsASceneOfPlacesAndAnApplicationOpensToItsParts` has a store with a
  name of its own on the place of its provider, in the scene, in its verdict and inside the application that reads it.
- A real run with the real assistant on a copy of the project of the report: the application database is one store on
  the place of its provider, proven by the line that reads the connection from a secret named after the provider; the
  sign-in database and the sign-in service stand on the place of the identity provider; the three applications keep
  their names and their places. Verdict of the scene: "Data: ... PostgreSQL on <provider>; Auth database on
  <identity provider>".

