#!/bin/bash
# End-to-end Playwright Chromium verification for exported QA regression tests
# (feature qa-turn-a-web-finding-into-a-repeatable, REQ-001, AC 11-27, DEC-016..DEC-019).
#
# Runs completely standalone with headless Chromium and Node built-ins — NO model and NO MarkView session.
# Works identically on local macOS (compiling MarkView's real QARegressionExporter.swift via swiftc and
# verifying byte-for-byte parity with the Linux fallback exporter) AND on Ubuntu Linux CI (`ubuntu-24.04-arm`).
set -euo pipefail
cd "$(dirname "$0")/../.."

REPO_ROOT="$PWD"
PARTS="$REPO_ROOT/tools/tests/qa-playwright-export"
PLAYWRIGHT_VERSION="${QA_PLAYWRIGHT_VERSION:-1.59.1}"
BASE_TMP="${TMPDIR:-/tmp}"
BASE_TMP="${BASE_TMP%/}"
WORK_DIR=$(mktemp -d "${BASE_TMP}/mv-qa-pw-e2e.XXXXXX")
SERVER_PID=""

cleanup() {
  if [ -n "$SERVER_PID" ] && kill -0 "$SERVER_PID" 2>/dev/null; then
    kill "$SERVER_PID" 2>/dev/null || true
    wait "$SERVER_PID" 2>/dev/null || true
  fi
  rm -rf "$WORK_DIR"
}
trap cleanup EXIT

# --- 1. Locate or provision @playwright/test and Chromium
PW_NODE_MODULES=""
if [ -n "${QA_PLAYWRIGHT_DIR:-}" ] && [ -d "${QA_PLAYWRIGHT_DIR}/node_modules/@playwright/test" ]; then
  PW_NODE_MODULES="${QA_PLAYWRIGHT_DIR}/node_modules"
elif [ -n "${PLAYWRIGHT_NODE_PATH:-}" ] && [ -d "${PLAYWRIGHT_NODE_PATH}/@playwright/test" ]; then
  PW_NODE_MODULES="${PLAYWRIGHT_NODE_PATH}"
elif [ -d "$REPO_ROOT/node_modules/@playwright/test" ]; then
  PW_NODE_MODULES="$REPO_ROOT/node_modules"
else
  PW_CACHE_DIR="${QA_PLAYWRIGHT_CACHE_DIR:-${BASE_TMP}/markview-playwright-runner}"
  if [ ! -d "$PW_CACHE_DIR/node_modules/@playwright/test" ]; then
    mkdir -p "$PW_CACHE_DIR"
    cat > "$PW_CACHE_DIR/package.json" <<EOF
{
  "name": "markview-playwright-runner",
  "private": true,
  "dependencies": {
    "@playwright/test": "${PLAYWRIGHT_VERSION}"
  }
}
EOF
    echo "Installing @playwright/test@${PLAYWRIGHT_VERSION} into ${PW_CACHE_DIR}..."
    (cd "$PW_CACHE_DIR" && npm install --no-audit --no-fund)
  fi
  PW_NODE_MODULES="$PW_CACHE_DIR/node_modules"
fi

PW_BIN="$PW_NODE_MODULES/.bin/playwright"
if [ ! -x "$PW_BIN" ]; then
  echo "FAIL Playwright CLI not found at $PW_BIN" >&2
  exit 1
fi

ln -s "$PW_NODE_MODULES" "$WORK_DIR/node_modules"
export PATH="$PW_NODE_MODULES/.bin:$PATH"

# Ensure Chromium binary is installed (no-op when already cached locally or in CI)
if ! node -e "import fs from 'node:fs'; import { chromium } from '$PW_NODE_MODULES/@playwright/test/index.mjs'; process.exit(fs.existsSync(chromium.executablePath()) ? 0 : 1);" 2>/dev/null; then
  echo "Installing Playwright Chromium browser..."
  "$PW_BIN" install chromium
fi

# --- 2. Create non-interactive external setup helper scripts (maintained by Project team)
cat > "$WORK_DIR/seed-editor.mjs" <<'EOF'
import fs from 'node:fs';
if (process.env.QA_FAIL_SETUP === '1') {
  console.error('Seed snapshot failed: database snapshot unavailable');
  process.exit(7);
}
const marker = process.env.QA_SETUP_MARKER;
if (!marker) {
  console.error('QA_SETUP_MARKER is required');
  process.exit(2);
}
fs.writeFileSync(marker, `seeded:${process.env.QA_BASE_URL || ''}`);
EOF

cat > "$WORK_DIR/seed-prod.mjs" <<'EOF'
import fs from 'node:fs';
const marker = process.env.QA_PROD_SETUP_MARKER;
if (!marker) {
  console.error('QA_PROD_SETUP_MARKER is required');
  process.exit(2);
}
fs.writeFileSync(marker, `prod-seeded:${process.env.QA_BASE_URL || ''}`);
EOF

# --- 3. Start local buggy/fixed HTTP server on an ephemeral localhost port
cp "$PARTS/demo-server.mjs" "$WORK_DIR/demo-server.mjs"

EDITOR_MARKER="$WORK_DIR/editor-seed.marker"
PROD_MARKER="$WORK_DIR/prod-seed.marker"
PORT_FILE="$WORK_DIR/server.port"

node "$WORK_DIR/demo-server.mjs" "$PORT_FILE" "$EDITOR_MARKER" "$PROD_MARKER" &
SERVER_PID=$!

for _ in $(seq 1 50); do
  if [ -s "$PORT_FILE" ]; then
    break
  fi
  sleep 0.1
done
if [ ! -s "$PORT_FILE" ]; then
  echo "FAIL Local demo HTTP server did not start" >&2
  exit 1
fi
PORT=$(cat "$PORT_FILE")
echo "ok   [setup] local buggy/fixed HTTP server listening on http://127.0.0.1:${PORT}"

# --- 4. Export all 4 Playwright regression bundles
# Python extractor matching MarkView/Models/QA/QARegressionExporter.swift byte-for-byte
# (used directly on Linux CI where swiftc is unavailable, and verified byte-for-byte against
# compiled Swift QARegressionExporter on macOS).
cp "$PARTS/fallback-exporter.py" "$WORK_DIR/fallback-exporter.py"

BUNDLES_DIR="$WORK_DIR/bundles"
mkdir -p "$BUNDLES_DIR"

if [ "${MARKVIEW_QA_EXPORT_E2E_FORCE_FALLBACK:-0}" != "1" ] && [ "$(uname -s)" = "Darwin" ] && command -v swiftc >/dev/null 2>&1; then
  cp "$PARTS/export-bundles.swift" "$WORK_DIR/main.swift"

  swiftc -o "$WORK_DIR/swift-exporter" \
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
    "$WORK_DIR/main.swift"

  "$WORK_DIR/swift-exporter" "$REPO_ROOT" "$BUNDLES_DIR" "$PORT" "$WORK_DIR"
  echo "ok   [export] exported 4 bundles directly via MarkView Swift QARegressionExporter"

  # Verify Linux CI fallback exporter produces byte-for-byte identical spec/runtime/config/runner
  FALLBACK_DIR="$WORK_DIR/fallback-bundles"
  python3 "$WORK_DIR/fallback-exporter.py" "$REPO_ROOT" "$FALLBACK_DIR" "$PORT" "$WORK_DIR"
  python3 - "$BUNDLES_DIR" "$FALLBACK_DIR" <<'PY'
import sys
from pathlib import Path

swift_root = Path(sys.argv[1])
fallback_root = Path(sys.argv[2])

pairs = [
    ("behavioral-setup", ["save-label-typo.spec.mjs", "regression-runtime.mjs", "playwright.config.mjs", "run-local.mjs"]),
    ("visual-heading", ["heading-banner-visual.spec.mjs", "regression-runtime.mjs", "playwright.config.mjs", "run-local.mjs"]),
    ("prod-setup-write", ["prod-setup-change.spec.mjs", "regression-runtime.mjs", "playwright.config.mjs", "run-local.mjs"]),
    ("prod-browser-write", ["prod-browser-change.spec.mjs", "regression-runtime.mjs", "playwright.config.mjs", "run-local.mjs"]),
]
for bundle, files in pairs:
    for rel in files:
        a = (swift_root / bundle / rel).read_text(encoding="utf-8")
        b = (fallback_root / bundle / rel).read_text(encoding="utf-8")
        if a != b:
            print(f"FAIL parity mismatch in {bundle}/{rel}", file=sys.stderr)
            import difflib
            sys.stderr.writelines(difflib.unified_diff(a.splitlines(True), b.splitlines(True), fromfile="swift", tofile="fallback"))
            sys.exit(1)
print("ok   [parity] Linux fallback exporter matches Swift QARegressionExporter byte-for-byte across all 4 bundles")
PY
else
  python3 "$WORK_DIR/fallback-exporter.py" "$REPO_ROOT" "$BUNDLES_DIR" "$PORT" "$WORK_DIR"
  echo "ok   [export] exported 4 bundles via QARegressionExporter.swift extractor (non-Darwin / no swiftc)"
fi

# --- 5. Execute all 5 E2E scenarios against real headless Chromium
cp "$PARTS/run-e2e.mjs" "$WORK_DIR/run-e2e.mjs"

node "$WORK_DIR/run-e2e.mjs" "$BUNDLES_DIR" "$PW_BIN" "$PORT" "$EDITOR_MARKER" "$PROD_MARKER"
