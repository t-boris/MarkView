---
type: feature
id: simplify-githubremoteprofilehosttests-swift-12-problems
title: Simplify GitHubRemoteProfileHostTests.swift (12 problems)
status: done
owner: Boris Tsekinovsky
created: 2026-12-23
provenance: Created manually
understanding:
  Problem: unknown
  Target Users: unknown
  Primary Workflow: unknown
  Permissions: unknown
  Failure Scenarios: unknown
  Data Model: unknown
  Notifications: unknown
  Security: unknown
  Analytics: unknown
  Dependencies: unknown
  Acceptance Criteria: unknown
schema: 1
ui_change: no
updated: 2026-12-24
---

# Simplify GitHubRemoteProfileHostTests.swift (12 problems)

## Idea

From the Project Audit.

- MarkViewHostedTests/GitHubRemoteProfileHostTests.swift: file too large, lines 1051, limit 500
- MarkViewHostedTests/GitHubRemoteProfileHostTests.swift:276: function too long, lines 229, limit 50
- MarkViewHostedTests/GitHubRemoteProfileHostTests.swift:541: function too long, lines 216, limit 50
- MarkViewHostedTests/GitHubRemoteProfileHostTests.swift:794: function too long, lines 143, limit 50
- MarkViewHostedTests/GitHubRemoteProfileHostTests.swift:127: function too long, lines 133, limit 50
- MarkViewHostedTests/GitHubRemoteProfileHostTests.swift:276: function too complex, complexity 82, limit 10
- MarkViewHostedTests/GitHubRemoteProfileHostTests.swift:541: function too complex, complexity 51, limit 10
- MarkViewHostedTests/GitHubRemoteProfileHostTests.swift:971: function too long, lines 80, limit 50
- MarkViewHostedTests/GitHubRemoteProfileHostTests.swift:127: function too complex, complexity 18, limit 10
- MarkViewHostedTests/GitHubRemoteProfileHostTests.swift:794: function too complex, complexity 17, limit 10
- MarkViewHostedTests/GitHubRemoteProfileHostTests.swift:276: nesting too deep, levels 6, limit 4
- MarkViewHostedTests/GitHubRemoteProfileHostTests.swift:541: nesting too deep, levels 6, limit 4

Done when a check of the Audit no longer finds these problems.


## Problem

## Scope
