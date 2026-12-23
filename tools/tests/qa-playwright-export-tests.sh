#!/bin/bash
# Pure regression tests for QA Playwright regression test export
# (feature qa-turn-a-web-finding-into-a-repeatable, REQ-001, DEC-016..DEC-019).
#
# Runs cleanly on BOTH macOS and Ubuntu Linux CI (`pure-tests` shards):
# - Part 1 (macOS + Linux, Node 22): extracts regression-runtime.mjs, playwright.config.mjs,
#   and run-local.mjs verbatim from MarkView/Models/QA/QARegressionExporter+Runner.swift and QARegressionRuntime*.swift and exercises
#   normalizeTarget, computeChangesHash, local & CI production approval (including HMAC-SHA256),
#   runRequiredSetup, decodePNG, comparePNGs, requiredEnv, run-local.mjs non-TTY rejection, and
#   the committed visual fixture Tests/Fixtures/qa-regression/expected-heading.png.
# - Part 2 (macOS, whenever swiftc is available): compiles the real Swift domain models
#   (QARecordedAction, QARegressionTest, QAVisualDiff, QARegressionExporter, and dependencies)
#   and runs synchronous domain tests plus Swift<->Node changesHash and template parity checks.
set -euo pipefail
cd "$(dirname "$0")/../.."

REPO_ROOT="$PWD"
PARTS="$REPO_ROOT/tools/tests/qa-playwright-export"
BASE_TMP="${TMPDIR:-/tmp}"
BASE_TMP="${BASE_TMP%/}"
TMP_DIR=$(mktemp -d "${BASE_TMP}/mv-qa-pw-export-tests.XXXXXX")
trap 'rm -rf "$TMP_DIR"' EXIT

# --- Extract JS runtime, Playwright config, and local runner directly from QARegressionExporter.swift
python3 "$PARTS/extract-runtime.py" "$REPO_ROOT/MarkView/Models/QA/QARegressionExporter+Runner.swift" "$TMP_DIR"

# --- Part 1: Node runtime & local-runner tests (runs on BOTH macOS and Linux CI)
cp "$PARTS"/{node-runtime-tests,node-test-kit,png-encoder,approval-tests}.mjs "$TMP_DIR/"

node "$TMP_DIR/node-runtime-tests.mjs" "$TMP_DIR" "$REPO_ROOT"

# --- Part 2: Swift domain model tests + Swift<->Node parity (macOS with swiftc)
if [ "${MARKVIEW_QA_EXPORT_SKIP_SWIFT:-0}" = "1" ] || [ "$(uname -s)" != "Darwin" ] || ! command -v swiftc >/dev/null 2>&1; then
  echo "skip [swift] macOS swiftc domain checks (os=$(uname -s), swiftc=$(command -v swiftc || echo none))"
  exit 0
fi

cp "$PARTS/domain-tests.swift" "$TMP_DIR/main.swift"
cp "$PARTS/domain-fixtures.swift" "$TMP_DIR/domain-fixtures.swift"

swiftc -o "$TMP_DIR/swift-domain-tests" \
  MarkView/Models/QA/QARecordedAction.swift \
  MarkView/Models/QA/QASecretGuard.swift \
  MarkView/Models/QA/QARegressionTest.swift \
  MarkView/Models/QA/QAVisualDiff.swift \
  MarkView/Models/QA/QARegressionExporter.swift \
  MarkView/Models/QA/QARegressionAssertion.swift \
  MarkView/Models/QA/QARegressionApproval.swift \
  MarkView/Models/QA/QARegressionDraft+Make.swift \
  MarkView/Models/QA/QARegressionDraft+Steps.swift \
  MarkView/Models/QA/QARegressionExporter+Readme.swift \
  MarkView/Models/QA/QARegressionExporter+Runner.swift \
  MarkView/Models/QA/QARegressionExporter+Spec.swift \
  MarkView/Models/QA/QARegressionExporter+Steps.swift \
  MarkView/Models/QA/QARegressionExporter+Text.swift \
  MarkView/Models/QA/QARegressionExporter+Write.swift \
  MarkView/Models/QA/QARegressionRuntime.swift \
  MarkView/Models/QA/QARegressionRuntime+PNG.swift \
  MarkView/Models/QA/QAEffort.swift \
  MarkView/Models/QA/QARun.swift \
  MarkView/Models/QA/QAScenario.swift \
  MarkView/Models/QA/QAScenario+Problems.swift \
  MarkView/Models/QA/QAStore.swift \
  MarkView/Models/QA/QATestImage.swift \
  MarkView/Models/QA/QACredentials.swift \
  MarkView/Models/QA/QAInputMark.swift \
  MarkView/Models/QA/QATriage.swift \
  MarkView/Models/QA/QAActions.swift \
  MarkView/Models/QA/QAAPI.swift \
  MarkView/Models/QA/QAPageEvidence.swift \
  MarkView/Models/QA/QAAttachments.swift \
  MarkView/Models/Shared/SchemaVersionedStore.swift \
  Packages/MarkViewCore/Sources/MarkViewCore/CoreFiles.swift \
  Packages/MarkViewCore/Sources/MarkViewCore/AppLog.swift \
  Packages/MarkViewCore/Sources/MarkViewCore/StoredJSON.swift \
  "$TMP_DIR/domain-fixtures.swift" \
  "$TMP_DIR/main.swift"

"$TMP_DIR/swift-domain-tests" "$TMP_DIR" "$REPO_ROOT"

# --- Cross-check Swift<->Node normalizeTarget & changesHash byte-for-byte parity
node - "$TMP_DIR" < "$PARTS/parity.cjs"
