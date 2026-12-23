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
cat > "$WORK_DIR/demo-server.mjs" <<'EOF'
import fs from 'node:fs';
import http from 'node:http';

const portFile = process.argv[2];
const editorMarker = process.argv[3];
const prodMarker = process.argv[4];

let browserRequests = 0;
let prodWrites = 0;

function editorPage(isFixed) {
  const seeded = fs.existsSync(editorMarker);
  if (!seeded) {
    return `<!doctype html><html><body><div data-testid="setup-error">Database not seeded</div></body></html>`;
  }
  const labelText = isFixed ? 'Save draft' : 'Save darft';
  return `<!doctype html>
<html lang="en">
<head><meta charset="utf-8" /><title>Editor</title></head>
<body>
  <main>
    <h1>Document Editor</h1>
    <label for="tok">Editor token</label>
    <input id="tok" data-testid="editor-token" type="password" />
    <label for="title">Draft title</label>
    <input id="title" data-testid="draft-title" type="text" />
    <button id="apply" type="button">Apply changes</button>
    <span data-testid="save-label">Idle</span>
  </main>
  <script>
    document.getElementById('apply').addEventListener('click', () => {
      const tok = document.getElementById('tok').value;
      const title = document.getElementById('title').value;
      const out = document.querySelector('[data-testid="save-label"]');
      if (tok !== 'super-secret-e2e-token-999') {
        out.textContent = 'Unauthorized';
        return;
      }
      if (title !== 'Release notes') {
        out.textContent = 'Missing title';
        return;
      }
      out.textContent = ${JSON.stringify(labelText)};
    });
  </script>
</body>
</html>`;
}

function visualPage(isFixed) {
  const wrapCSS = isFixed
    ? 'width: 320px; height: 80px; overflow: visible;'
    : 'width: 140px; height: 80px; overflow: hidden;';
  return `<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8" />
<title>QA Visual Fixture</title>
<style>
  html, body { margin: 0; padding: 0; width: 1280px; height: 800px; background: #ffffff; overflow: hidden; }
  #banner-region { position: absolute; left: 20px; top: 20px; width: 320px; height: 80px; background: #ffffff; overflow: hidden; }
  .banner-wrap { ${wrapCSS} }
  svg { display: block; width: 320px; height: 80px; }
</style>
</head>
<body>
  <div id="banner-region" data-testid="heading-banner">
    <div class="banner-wrap">
      <svg width="320" height="80" viewBox="0 0 320 80" shape-rendering="crispEdges" xmlns="http://www.w3.org/2000/svg">
        <rect x="0" y="0" width="320" height="80" fill="#f1f5f9" />
        <rect x="0" y="0" width="320" height="2" fill="#0f172a" />
        <rect x="0" y="78" width="320" height="2" fill="#0f172a" />
        <rect x="0" y="0" width="2" height="80" fill="#0f172a" />
        <rect x="318" y="0" width="2" height="80" fill="#0f172a" />
        <rect x="12" y="16" width="48" height="48" fill="#2563eb" />
        <rect x="24" y="28" width="24" height="24" fill="#ffffff" />
        <rect x="76" y="20" width="96" height="16" fill="#0f172a" />
        <rect x="180" y="20" width="72" height="16" fill="#0f172a" />
        <rect x="76" y="46" width="140" height="10" fill="#475569" />
        <rect x="264" y="20" width="44" height="40" fill="#16a34a" />
        <rect x="274" y="34" width="24" height="12" fill="#ffffff" />
      </svg>
    </div>
  </div>
</body>
</html>`;
}

function prodSetupPage() {
  const seeded = fs.existsSync(prodMarker);
  return `<!doctype html>
<html lang="en">
<head><meta charset="utf-8" /><title>Prod Setup Write</title></head>
<body>
  <button data-testid="prod-submit" type="button">Submit production change</button>
  <span data-testid="prod-status">${seeded ? 'Seeded' : 'Not seeded'}</span>
  <script>
    document.querySelector('[data-testid="prod-submit"]').addEventListener('click', async () => {
      const resp = await fetch('/prod-setup/write', { method: 'POST' });
      const data = await resp.json();
      document.querySelector('[data-testid="prod-status"]').textContent = data.status;
    });
  </script>
</body>
</html>`;
}

function prodBrowserPage() {
  return `<!doctype html>
<html lang="en">
<head><meta charset="utf-8" /><title>Prod Browser Write</title></head>
<body>
  <button data-testid="prod-write-btn" type="button">Save production setting</button>
  <span data-testid="write-result">Unchanged</span>
  <script>
    document.querySelector('[data-testid="prod-write-btn"]').addEventListener('click', async () => {
      const resp = await fetch('/prod-browser/write', { method: 'POST' });
      const data = await resp.json();
      document.querySelector('[data-testid="write-result"]').textContent = data.status;
    });
  </script>
</body>
</html>`;
}

const server = http.createServer((req, res) => {
  const url = new URL(req.url, 'http://127.0.0.1');
  if (url.pathname === '/__metrics') {
    res.writeHead(200, { 'content-type': 'application/json', connection: 'close' });
    res.end(JSON.stringify({ browserRequests, prodWrites }));
    return;
  }
  if (url.pathname === '/__reset' && req.method === 'POST') {
    browserRequests = 0;
    prodWrites = 0;
    res.writeHead(200, { 'content-type': 'application/json', connection: 'close' });
    res.end(JSON.stringify({ ok: true }));
    return;
  }

  browserRequests += 1;

  if (url.pathname === '/buggy/editor') {
    res.writeHead(200, { 'content-type': 'text/html; charset=utf-8' });
    res.end(editorPage(false));
    return;
  }
  if (url.pathname === '/fixed/editor') {
    res.writeHead(200, { 'content-type': 'text/html; charset=utf-8' });
    res.end(editorPage(true));
    return;
  }
  if (url.pathname === '/buggy/visual') {
    res.writeHead(200, { 'content-type': 'text/html; charset=utf-8' });
    res.end(visualPage(false));
    return;
  }
  if (url.pathname === '/fixed/visual') {
    res.writeHead(200, { 'content-type': 'text/html; charset=utf-8' });
    res.end(visualPage(true));
    return;
  }
  if (url.pathname === '/prod-setup') {
    res.writeHead(200, { 'content-type': 'text/html; charset=utf-8' });
    res.end(prodSetupPage());
    return;
  }
  if (url.pathname === '/prod-setup/write' && req.method === 'POST') {
    prodWrites += 1;
    const seeded = fs.existsSync(prodMarker);
    res.writeHead(200, { 'content-type': 'application/json' });
    res.end(JSON.stringify({ status: seeded ? 'Written (setup+browser)' : 'Written without setup' }));
    return;
  }
  if (url.pathname === '/prod-browser') {
    res.writeHead(200, { 'content-type': 'text/html; charset=utf-8' });
    res.end(prodBrowserPage());
    return;
  }
  if (url.pathname === '/prod-browser/write' && req.method === 'POST') {
    prodWrites += 1;
    res.writeHead(200, { 'content-type': 'application/json' });
    res.end(JSON.stringify({ status: 'Saved in production' }));
    return;
  }

  res.writeHead(404, { 'content-type': 'text/plain' });
  res.end('Not found');
});

server.keepAliveTimeout = 60_000;
server.headersTimeout = 65_000;
server.listen(0, '127.0.0.1', () => {
  const { port } = server.address();
  fs.writeFileSync(portFile, String(port));
});
EOF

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
cat > "$WORK_DIR/fallback-exporter.py" <<'PY'
import json
import re
import shutil
import sys
from pathlib import Path

repo_root = Path(sys.argv[1])
out_root = Path(sys.argv[2])
port = sys.argv[3]
work_dir = Path(sys.argv[4])

swift_src = (repo_root / "MarkView/Models/QA/QARegressionExporter+Runner.swift").read_text(encoding="utf-8")

def extract_raw_multiline(constant: str) -> str:
    anchor = f"static let {constant} = "
    for name in ("QARegressionRuntime.swift", "QARegressionRuntime+PNG.swift"):
        runtime_text = (repo_root / "MarkView/Models/QA" / name).read_text(encoding="utf-8")
        start = runtime_text.find(anchor)
        if start == -1:
            continue
        open_marker = '#"""\n'
        open_idx = runtime_text.find(open_marker, start)
        assert open_idx != -1, f"missing raw open in {constant}"
        body_start = open_idx + len(open_marker)
        close_idx = runtime_text.find('\n"""#', body_start)
        assert close_idx != -1, f"missing raw close in {constant}"
        return runtime_text[body_start:close_idx]
    raise AssertionError(f"missing {constant}")

def extract_indented_multiline(func_name: str, declaration: str = "static func {}(") -> str:
    anchor = declaration.format(func_name)
    start = swift_src.find(anchor)
    assert start != -1, f"missing {func_name}"
    open_marker = '"""\n'
    open_idx = swift_src.find(open_marker, start)
    assert open_idx != -1, f"missing open in {func_name}"
    body_start = open_idx + len(open_marker)
    m = re.search(r'\n([ \t]*)"""', swift_src[body_start:])
    assert m is not None, f"missing close in {func_name}"
    indent = m.group(1)
    raw = swift_src[body_start:body_start + m.start()]
    lines = []
    for line in raw.split("\n"):
        if line.startswith(indent):
            lines.append(line[len(indent):])
        elif line.strip() == "":
            lines.append("")
        else:
            lines.append(line)
    return "\n".join(lines)

def js_str(s: str) -> str:
    return json.dumps(s, ensure_ascii=False)

runtime_js = "\n\n".join(extract_raw_multiline(name) for name in (
    "approvalSource", "setupSource", "pngDecodingSource", "visualComparisonSource"
))
config_js = extract_indented_multiline("renderConfig").replace("\\\\", "\\")
runner_tpl = "\n\n".join([extract_indented_multiline("renderLocalRunner")] + [
    extract_indented_multiline(name, "static let {} = ") for name in ("localRunnerProcess", "localRunnerMain")
])

def render_runner(base_url: str, target_kind: str, changes: list[str]) -> str:
    if not changes:
        changes_lit = "[]"
    else:
        items = "\n".join(f"  {js_str(c)}," for c in changes)
        changes_lit = f"[\n{items}\n]"
    return (
        runner_tpl
        .replace(r"\(runtimeFileName)", "regression-runtime.mjs")
        .replace(r"\(jsString(configFileName))", '"playwright.config.mjs"')
        .replace(r"\(jsString(cleanTargetURL))", js_str(base_url))
        .replace(r"\(jsString(draft.targetKind.rawValue))", js_str(target_kind))
        .replace(r"\(changesLiteral)", changes_lit)
        .replace("\\\\", "\\")
    )

def write_bundle(subdir: str, spec_name: str, spec_src: str, base_url: str, target_kind: str, changes: list[str], readme: str, ref_png: Path | None = None):
    d = out_root / subdir
    d.mkdir(parents=True, exist_ok=True)
    (d / spec_name).write_text(spec_src, encoding="utf-8")
    (d / "regression-runtime.mjs").write_text(runtime_js, encoding="utf-8")
    (d / "playwright.config.mjs").write_text(config_js, encoding="utf-8")
    (d / "run-local.mjs").write_text(render_runner(base_url, target_kind, changes), encoding="utf-8")
    (d / "README.md").write_text(readme, encoding="utf-8")
    if ref_png is not None:
        shutil.copyfile(ref_png, d / "reference.png")

seed_editor_cmd = f"node {work_dir}/seed-editor.mjs"
seed_prod_cmd = f"node {work_dir}/seed-prod.mjs"

# Bundle 1: Behavioral + external setup + env-var secret + linked bug
b1_url = f"http://127.0.0.1:{port}/buggy/editor"
b1_spec = f"""// MarkView QA Regression Test
// Finding: F-BEH-01 — Save button displays typo Save darft (defect, severity: high)
// Scenario: Editor save flow (editor-save)
// Branch: open>submit>verify
// QA Run: run-e2e-beh
// Linked Bug: BUG-496 (docs/bugs/BUG-496.md)
// Target Environment: Local (local)
// Required Setup: Maintained by: project team

import {{ test, expect }} from '@playwright/test';
import {{ assertProductionApproval, computeChangesHash, expectVisualRegionMatch, requiredEnv, runRequiredSetup }} from './regression-runtime.mjs';

test.use({{
  viewport: {{ width: 1280, height: 800 }},
  deviceScaleFactor: 1,
  colorScheme: "light",
  reducedMotion: "reduce",
  locale: "en-US",
  timezoneId: "UTC",
}});

test("F-BEH-01: Save button displays typo Save darft", async ({{ page }}, testInfo) => {{
  testInfo.annotations.push(
    {{ type: 'qa-finding', description: "F-BEH-01" }},
    {{ type: 'qa-run', description: "run-e2e-beh" }},
    {{ type: 'qa-scenario', description: "editor-save" }},
    {{ type: 'qa-branch', description: "open>submit>verify" }},
    {{ type: 'bug', description: "BUG-496" }},
    {{ type: 'bug-path', description: "docs/bugs/BUG-496.md" }}
  );

  const baseURL = process.env.QA_BASE_URL || {js_str(b1_url)};
  const targetKind = (process.env.QA_TARGET_ENV || "local").toLowerCase();
  const intendedChanges = [];
  const intendedChangesHash = computeChangesHash(baseURL, intendedChanges);
  testInfo.annotations.push({{ type: 'qa-changes-hash', description: intendedChangesHash }});

  await test.step("Required setup (Maintained by: project team)", async () => {{
    runRequiredSetup({{
      command: {js_str(seed_editor_cmd)},
      workingDirectory: ".",
      maintainer: "Project team",
      baseURL,
    }});
  }});

  await test.step("Step 1: Open editor", async () => {{
    await page.goto(new URL('', baseURL).toString());
  }});

  await test.step("Step 2: Enter editor token", async () => {{
    await page.getByTestId("editor-token").fill(requiredEnv("QA_EDITOR_TOKEN"));
  }});

  await test.step("Step 3: Enter draft title", async () => {{
    await page.getByTestId("draft-title").fill("Release notes");
  }});

  await test.step("Step 4: Click Apply changes", async () => {{
    await page.getByRole("button", {{ name: "Apply changes", exact: true }}).click();
  }});

  await test.step("Expected result: testId \\"save-label\\" (unique) has text \\"Save draft\\"", async () => {{
    await expect(page.getByTestId("save-label")).toHaveText("Save draft");
  }});
}});
"""
b1_readme = f"""# Regression Test: Save button displays typo Save darft

- **Finding:** `F-BEH-01`
- **Linked Bug:** `BUG-496` ([`docs/bugs/BUG-496.md`](docs/bugs/BUG-496.md))
- **Maintained by:** Project team
- **Run Locally:** `npx playwright test --config=playwright.config.mjs`
- **Run in CI:** `CI=true npx playwright test --config=playwright.config.mjs`
"""
write_bundle("behavioral-setup", "save-label-typo.spec.mjs", b1_spec, b1_url, "local", [], b1_readme)

# Bundle 2: Visual regional screenshot match
b2_url = f"http://127.0.0.1:{port}/buggy/visual"
b2_spec = f"""// MarkView QA Regression Test
// Finding: F-VIS-01 — Heading banner clips on right edge (layout, severity: high)
// Scenario: Heading visual check (heading-visual)
// Branch: open>verify
// QA Run: run-e2e-vis
// Linked Bug: BUG-497 (docs/bugs/BUG-497.md)
// Target Environment: Local (local)

import {{ test, expect }} from '@playwright/test';
import {{ assertProductionApproval, computeChangesHash, expectVisualRegionMatch, requiredEnv, runRequiredSetup }} from './regression-runtime.mjs';

test.use({{
  viewport: {{ width: 1280, height: 800 }},
  deviceScaleFactor: 1,
  colorScheme: "light",
  reducedMotion: "reduce",
  locale: "en-US",
  timezoneId: "UTC",
}});

test("F-VIS-01: Heading banner clips on right edge", async ({{ page }}, testInfo) => {{
  testInfo.annotations.push(
    {{ type: 'qa-finding', description: "F-VIS-01" }},
    {{ type: 'qa-run', description: "run-e2e-vis" }},
    {{ type: 'qa-scenario', description: "heading-visual" }},
    {{ type: 'qa-branch', description: "open>verify" }},
    {{ type: 'bug', description: "BUG-497" }},
    {{ type: 'bug-path', description: "docs/bugs/BUG-497.md" }}
  );

  const baseURL = process.env.QA_BASE_URL || {js_str(b2_url)};
  const targetKind = (process.env.QA_TARGET_ENV || "local").toLowerCase();
  const intendedChanges = [];
  const intendedChangesHash = computeChangesHash(baseURL, intendedChanges);
  testInfo.annotations.push({{ type: 'qa-changes-hash', description: intendedChangesHash }});

  await test.step("Step 1: Open visual fixture", async () => {{
    await page.goto(new URL('', baseURL).toString());
  }});

  await test.step("Expected result: Visual match against reference.png (Element: testId \\"heading-banner\\" (unique), max diff ratio 0.020)", async () => {{
    await expectVisualRegionMatch(page, testInfo, {{
      referencePath: new URL("./reference.png", import.meta.url),
      region: {{ kind: 'element', locator: page.getByTestId("heading-banner") }},
      rendering: {{
        viewport: {{ width: 1280, height: 800 }},
        deviceScaleFactor: 1,
        colorScheme: "light",
        reducedMotion: "reduce",
        animations: "disabled",
        locale: "en-US",
        timezoneId: "UTC",
      }},
      tolerance: {{
        maxDiffPixelRatio: 0.02,
        maxDiffPixels: null,
        threshold: 0.2,
      }},
    }});
  }});
}});
"""
b2_readme = "# Visual Regression Test (F-VIS-01 / BUG-497)\n"
write_bundle(
    "visual-heading",
    "heading-banner-visual.spec.mjs",
    b2_spec,
    b2_url,
    "local",
    [],
    b2_readme,
    ref_png=repo_root / "Tests/Fixtures/qa-regression/expected-heading.png",
)

# Bundle 3: Production replay — mutating setup + browser write
b3_url = f"http://127.0.0.1:{port}/prod-setup"
b3_changes = [
    "setup:Seed production verification record",
    "browserStep:Step 2: Submit production change",
]
b3_spec = f"""// MarkView QA Regression Test
// Finding: F-PROD-SETUP — Production setup and submit flow (defect, severity: high)
// Scenario: Production setup flow (prod-setup)
// Branch: open>submit>verify
// QA Run: run-e2e-prod-setup
// Linked Bug: BUG-498 (docs/bugs/BUG-498.md)
// Target Environment: Production (production)
// Required Setup: Maintained by: project team

import {{ test, expect }} from '@playwright/test';
import {{ assertProductionApproval, computeChangesHash, expectVisualRegionMatch, requiredEnv, runRequiredSetup }} from './regression-runtime.mjs';

test.use({{
  viewport: {{ width: 1280, height: 800 }},
  deviceScaleFactor: 1,
  colorScheme: "light",
  reducedMotion: "reduce",
  locale: "en-US",
  timezoneId: "UTC",
}});

test("F-PROD-SETUP: Production setup and submit flow", async ({{ page }}, testInfo) => {{
  testInfo.annotations.push(
    {{ type: 'qa-finding', description: "F-PROD-SETUP" }},
    {{ type: 'qa-run', description: "run-e2e-prod-setup" }},
    {{ type: 'qa-scenario', description: "prod-setup" }},
    {{ type: 'qa-branch', description: "open>submit>verify" }},
    {{ type: 'bug', description: "BUG-498" }},
    {{ type: 'bug-path', description: "docs/bugs/BUG-498.md" }}
  );

  const baseURL = process.env.QA_BASE_URL || {js_str(b3_url)};
  const targetKind = (process.env.QA_TARGET_ENV || "production").toLowerCase();
  const intendedChanges = [
    "setup:Seed production verification record",
    "browserStep:Step 2: Submit production change",
  ];
  const intendedChangesHash = computeChangesHash(baseURL, intendedChanges);
  testInfo.annotations.push({{ type: 'qa-changes-hash', description: intendedChangesHash }});

  await test.step("Required setup (Maintained by: project team)", async () => {{
    assertProductionApproval({{ target: baseURL, targetKind, intendedChanges, phase: 'setup' }});
    runRequiredSetup({{
      command: {js_str(seed_prod_cmd)},
      workingDirectory: ".",
      maintainer: "Project team",
      baseURL,
    }});
  }});

  await test.step("Step 1: Open production page", async () => {{
    await page.goto(new URL('', baseURL).toString());
  }});

  await test.step("Step 2: Submit production change", async () => {{
    assertProductionApproval({{ target: baseURL, targetKind, intendedChanges, phase: 'browser-write' }});
    await page.getByTestId("prod-submit").click();
  }});

  await test.step("Expected result: testId \\"prod-status\\" (unique) has text \\"Written (setup+browser)\\"", async () => {{
    await expect(page.getByTestId("prod-status")).toHaveText("Written (setup+browser)");
  }});
}});
"""
write_bundle("prod-setup-write", "prod-setup-change.spec.mjs", b3_spec, b3_url, "production", b3_changes, "# Prod Setup (F-PROD-SETUP)\n")

# Bundle 4: Production replay — browser-only write
b4_url = f"http://127.0.0.1:{port}/prod-browser"
b4_changes = ["browserStep:Step 2: Save production setting"]
b4_spec = f"""// MarkView QA Regression Test
// Finding: F-PROD-BROWSER — Production browser-only write flow (defect, severity: high)
// Scenario: Production browser flow (prod-browser)
// Branch: open>submit>verify
// QA Run: run-e2e-prod-browser
// Linked Bug: BUG-499 (docs/bugs/BUG-499.md)
// Target Environment: Production (production)

import {{ test, expect }} from '@playwright/test';
import {{ assertProductionApproval, computeChangesHash, expectVisualRegionMatch, requiredEnv, runRequiredSetup }} from './regression-runtime.mjs';

test.use({{
  viewport: {{ width: 1280, height: 800 }},
  deviceScaleFactor: 1,
  colorScheme: "light",
  reducedMotion: "reduce",
  locale: "en-US",
  timezoneId: "UTC",
}});

test("F-PROD-BROWSER: Production browser-only write flow", async ({{ page }}, testInfo) => {{
  testInfo.annotations.push(
    {{ type: 'qa-finding', description: "F-PROD-BROWSER" }},
    {{ type: 'qa-run', description: "run-e2e-prod-browser" }},
    {{ type: 'qa-scenario', description: "prod-browser" }},
    {{ type: 'qa-branch', description: "open>submit>verify" }},
    {{ type: 'bug', description: "BUG-499" }},
    {{ type: 'bug-path', description: "docs/bugs/BUG-499.md" }}
  );

  const baseURL = process.env.QA_BASE_URL || {js_str(b4_url)};
  const targetKind = (process.env.QA_TARGET_ENV || "production").toLowerCase();
  const intendedChanges = [
    "browserStep:Step 2: Save production setting",
  ];
  const intendedChangesHash = computeChangesHash(baseURL, intendedChanges);
  testInfo.annotations.push({{ type: 'qa-changes-hash', description: intendedChangesHash }});

  await test.step("Step 1: Open production settings", async () => {{
    await page.goto(new URL('', baseURL).toString());
  }});

  await test.step("Step 2: Save production setting", async () => {{
    assertProductionApproval({{ target: baseURL, targetKind, intendedChanges, phase: 'browser-write' }});
    await page.getByTestId("prod-write-btn").click();
  }});

  await test.step("Expected result: testId \\"write-result\\" (unique) has text \\"Saved in production\\"", async () => {{
    await expect(page.getByTestId("write-result")).toHaveText("Saved in production");
  }});
}});
"""
write_bundle("prod-browser-write", "prod-browser-change.spec.mjs", b4_spec, b4_url, "production", b4_changes, "# Prod Browser (F-PROD-BROWSER)\n")
PY

BUNDLES_DIR="$WORK_DIR/bundles"
mkdir -p "$BUNDLES_DIR"

if [ "${MARKVIEW_QA_EXPORT_E2E_FORCE_FALLBACK:-0}" != "1" ] && [ "$(uname -s)" = "Darwin" ] && command -v swiftc >/dev/null 2>&1; then
  cat > "$WORK_DIR/main.swift" <<'EOF'
import Foundation

let repoRoot = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let outRoot = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
let port = CommandLine.arguments[3]
let workDir = CommandLine.arguments[4]
let now = Date(timeIntervalSince1970: 1_765_000_000)

func exportBundle(_ draft: QARegressionDraft, subdir: String) throws {
    let bundle = try QARegressionExporter.generate(from: draft, requireVerified: true)
    let dir = outRoot.appendingPathComponent(subdir, isDirectory: true)
    _ = try QARegressionExporter.write(bundle, to: dir, allowedRoot: outRoot)
}

// Bundle 1: Behavioral + external setup + env-var credential + finding/bug link
do {
    let url = "http://127.0.0.1:\(port)/buggy/editor"
    var draft = QARegressionDraft(
        finding: QAFinding(id: "F-BEH-01", node: "verify", branch: "open>submit>verify", app: "web", kind: .defect, severity: .high, title: "Save button displays typo Save darft", detail: "Typo", proposal: "Fix typo", isDefect: true),
        runID: "run-e2e-beh",
        scenarioID: "editor-save",
        scenarioTitle: "Editor save flow",
        branchID: "open>submit>verify",
        linkedBugID: "BUG-496",
        linkedBugPath: "docs/bugs/BUG-496.md",
        targetName: "Local",
        targetKind: .local,
        targetURL: url,
        steps: [
            QARecordedStep(id: "s1", kind: .navigate, description: "Open editor", value: url, changesData: .no),
            QARecordedStep(id: "s2", kind: .fill, description: "Enter editor token", locator: QALocatorSpec(strategy: .testId, value: "editor-token", matchCount: 1, ambiguityResolved: true), value: "", valueKind: .envVar, envVarName: "QA_EDITOR_TOKEN", secretRedacted: true, changesData: .no),
            QARecordedStep(id: "s3", kind: .fill, description: "Enter draft title", locator: QALocatorSpec(strategy: .testId, value: "draft-title", matchCount: 1, ambiguityResolved: true), value: "Release notes", valueKind: .plain, changesData: .no),
            QARecordedStep(id: "s4", kind: .click, description: "Click Apply changes", locator: QALocatorSpec(strategy: .role, value: "Apply changes", role: "button", matchCount: 1, ambiguityResolved: true), changesData: .no)
        ],
        faults: [],
        setup: QAExternalSetup(required: true, reason: "Seed editor snapshot", command: "node \(workDir)/seed-editor.mjs", workingDirectory: ".", changesProductionData: false, productionChangeSummary: "", maintainer: "Project team"),
        expectation: .behavioral(QABehavioralAssertion(kind: .hasText, locator: QALocatorSpec(strategy: .testId, value: "save-label", matchCount: 1, ambiguityResolved: true), expectedValue: "Save draft")),
        rendering: QARenderingSettings(),
        verification: nil,
        testSlug: "save-label-typo",
        exportRelativeDirectory: "tests/qa-regression/save-label-typo",
        scopeProblem: nil
    )
    draft.verification = QARegressionVerification(fingerprint: draft.fingerprint, outcome: .reproducedFailure(detail: "Received Save darft"), verifiedAt: now, backendName: "playwright")
    try exportBundle(draft, subdir: "behavioral-setup")
}

// Bundle 2: Visual regional screenshot match (AC 15 & AC 21)
do {
    let url = "http://127.0.0.1:\(port)/buggy/visual"
    let fixturePNG = try Data(contentsOf: repoRoot.appendingPathComponent("Tests/Fixtures/qa-regression/expected-heading.png"))
    var draft = QARegressionDraft(
        finding: QAFinding(id: "F-VIS-01", node: "verify", branch: "open>verify", app: "web", kind: .layout, severity: .high, title: "Heading banner clips on right edge", detail: "Clipped", proposal: "Fix width", isDefect: true),
        runID: "run-e2e-vis",
        scenarioID: "heading-visual",
        scenarioTitle: "Heading visual check",
        branchID: "open>verify",
        linkedBugID: "BUG-497",
        linkedBugPath: "docs/bugs/BUG-497.md",
        targetName: "Local",
        targetKind: .local,
        targetURL: url,
        steps: [
            QARecordedStep(id: "v1", kind: .navigate, description: "Open visual fixture", value: url, changesData: .no)
        ],
        faults: [],
        setup: QAExternalSetup(),
        expectation: .visual(QAVisualExpectation(
            referenceFileName: "reference.png",
            referenceImagePNG: fixturePNG,
            approved: true,
            approvedAt: now,
            region: .element(QALocatorSpec(strategy: .testId, value: "heading-banner", matchCount: 1, ambiguityResolved: true)),
            rendering: QARenderingSettings(),
            tolerance: QAVisualTolerance(maxDiffPixelRatio: 0.02, maxDiffPixels: nil, threshold: 0.2)
        )),
        rendering: QARenderingSettings(),
        verification: nil,
        testSlug: "heading-banner-visual",
        exportRelativeDirectory: "tests/qa-regression/heading-banner-visual",
        scopeProblem: nil
    )
    draft.verification = QARegressionVerification(fingerprint: draft.fingerprint, outcome: .reproducedFailure(detail: "Banner clipped"), verifiedAt: now, backendName: "playwright")
    try exportBundle(draft, subdir: "visual-heading")
}

// Bundle 3: Production replay — mutating setup + browser write
do {
    let url = "http://127.0.0.1:\(port)/prod-setup"
    var draft = QARegressionDraft(
        finding: QAFinding(id: "F-PROD-SETUP", node: "verify", branch: "open>submit>verify", app: "web", kind: .defect, severity: .high, title: "Production setup and submit flow", detail: "Prod setup", proposal: "Verify", isDefect: true),
        runID: "run-e2e-prod-setup",
        scenarioID: "prod-setup",
        scenarioTitle: "Production setup flow",
        branchID: "open>submit>verify",
        linkedBugID: "BUG-498",
        linkedBugPath: "docs/bugs/BUG-498.md",
        targetName: "Production",
        targetKind: .production,
        targetURL: url,
        steps: [
            QARecordedStep(id: "p1", kind: .navigate, description: "Open production page", value: url, changesData: .no),
            QARecordedStep(id: "p2", kind: .click, description: "Submit production change", locator: QALocatorSpec(strategy: .testId, value: "prod-submit", matchCount: 1, ambiguityResolved: true), changesData: .yes)
        ],
        faults: [],
        setup: QAExternalSetup(required: true, reason: "Seed production data", command: "node \(workDir)/seed-prod.mjs", workingDirectory: ".", changesProductionData: true, productionChangeSummary: "Seed production verification record", maintainer: "Project team"),
        expectation: .behavioral(QABehavioralAssertion(kind: .hasText, locator: QALocatorSpec(strategy: .testId, value: "prod-status", matchCount: 1, ambiguityResolved: true), expectedValue: "Written (setup+browser)")),
        rendering: QARenderingSettings(),
        verification: nil,
        testSlug: "prod-setup-change",
        exportRelativeDirectory: "tests/qa-regression/prod-setup-change",
        scopeProblem: nil
    )
    draft.verification = QARegressionVerification(fingerprint: draft.fingerprint, outcome: .reproducedFailure(detail: "Mismatch"), verifiedAt: now, backendName: "playwright")
    try exportBundle(draft, subdir: "prod-setup-write")
}

// Bundle 4: Production replay — browser-only write
do {
    let url = "http://127.0.0.1:\(port)/prod-browser"
    var draft = QARegressionDraft(
        finding: QAFinding(id: "F-PROD-BROWSER", node: "verify", branch: "open>submit>verify", app: "web", kind: .defect, severity: .high, title: "Production browser-only write flow", detail: "Prod write", proposal: "Verify", isDefect: true),
        runID: "run-e2e-prod-browser",
        scenarioID: "prod-browser",
        scenarioTitle: "Production browser flow",
        branchID: "open>submit>verify",
        linkedBugID: "BUG-499",
        linkedBugPath: "docs/bugs/BUG-499.md",
        targetName: "Production",
        targetKind: .production,
        targetURL: url,
        steps: [
            QARecordedStep(id: "b1", kind: .navigate, description: "Open production settings", value: url, changesData: .no),
            QARecordedStep(id: "b2", kind: .click, description: "Save production setting", locator: QALocatorSpec(strategy: .testId, value: "prod-write-btn", matchCount: 1, ambiguityResolved: true), changesData: .yes)
        ],
        faults: [],
        setup: QAExternalSetup(),
        expectation: .behavioral(QABehavioralAssertion(kind: .hasText, locator: QALocatorSpec(strategy: .testId, value: "write-result", matchCount: 1, ambiguityResolved: true), expectedValue: "Saved in production")),
        rendering: QARenderingSettings(),
        verification: nil,
        testSlug: "prod-browser-change",
        exportRelativeDirectory: "tests/qa-regression/prod-browser-change",
        scopeProblem: nil
    )
    draft.verification = QARegressionVerification(fingerprint: draft.fingerprint, outcome: .reproducedFailure(detail: "Mismatch"), verifiedAt: now, backendName: "playwright")
    try exportBundle(draft, subdir: "prod-browser-write")
}
EOF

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
cat > "$WORK_DIR/run-e2e.mjs" <<'EOF'
import assert from 'node:assert/strict';
import crypto from 'node:crypto';
import fs from 'node:fs';
import http from 'node:http';
import path from 'node:path';
import { spawnSync } from 'node:child_process';

const bundlesRoot = process.argv[2];
const pwBin = process.argv[3];
const port = process.argv[4];
const editorMarker = process.argv[5];
const prodMarker = process.argv[6];

const baseOrigin = `http://127.0.0.1:${port}`;
const runtime = await import(path.join(bundlesRoot, 'behavioral-setup', 'regression-runtime.mjs'));
const { computeChangesHash, normalizeTarget } = runtime;

let passed = 0;
async function check(name, fn) {
  try {
    await fn();
    console.log(`ok   [e2e] ${name}`);
    passed += 1;
  } catch (error) {
    console.error(`FAIL [e2e] ${name}: ${error?.stack || error}`);
    process.exit(1);
  }
}

function httpJSON(method, pathname) {
  // Avoid undici's keep-alive connection pool across synchronous spawnSync calls:
  // a blocking Playwright run can exceed http.Server's keepAliveTimeout and leave a stale half-closed socket.
  return new Promise((resolve, reject) => {
    const req = http.request(
      {
        host: '127.0.0.1',
        port: Number(port),
        path: pathname,
        method,
        agent: false,
        headers: { connection: 'close' },
      },
      (res) => {
        let body = '';
        res.setEncoding('utf8');
        res.on('data', (chunk) => { body += chunk; });
        res.on('end', () => {
          try {
            assert.equal(res.statusCode, 200, `Expected HTTP 200 for ${method} ${pathname}, got ${res.statusCode}: ${body}`);
            resolve(JSON.parse(body));
          } catch (error) {
            reject(error);
          }
        });
      }
    );
    req.on('error', reject);
    req.end();
  });
}

async function resetMetrics() {
  await httpJSON('POST', '/__reset');
}
async function getMetrics() {
  return httpJSON('GET', '/__metrics');
}
function removeFileIfExists(filePath) {
  try {
    fs.unlinkSync(filePath);
  } catch {}
}

function cleanBaseEnv() {
  const env = { ...process.env };
  const stripPrefixes = ['QA_', 'GITHUB_'];
  for (const key of Object.keys(env)) {
    if (key === 'CI' || stripPrefixes.some((p) => key.startsWith(p))) {
      delete env[key];
    }
  }
  return env;
}

function runPlaywright(bundleSubdir, envOverrides = {}) {
  const bundleDir = path.join(bundlesRoot, bundleSubdir);
  const configPath = path.join(bundleDir, 'playwright.config.mjs');
  const env = { ...cleanBaseEnv(), ...envOverrides };
  const result = spawnSync(pwBin, ['test', `--config=${configPath}`], {
    cwd: bundleDir,
    stdio: ['ignore', 'pipe', 'pipe'],
    encoding: 'utf8',
    env,
    timeout: 90_000,
  });
  return {
    status: result.status ?? 1,
    stdout: result.stdout || '',
    stderr: result.stderr || '',
    output: `${result.stdout || ''}\n${result.stderr || ''}`,
  };
}

function makeApproval({ mode, runId, target, intendedChanges, approver = undefined, hmacKey = undefined, approvedAt = '2026-12-07T22:00:00Z' }) {
  const normalizedTarget = normalizeTarget(target);
  const changesHash = computeChangesHash(normalizedTarget, intendedChanges);
  const record = {
    mode,
    runId,
    target: normalizedTarget,
    intendedChanges,
    changesHash,
    confirmed: true,
    approvedAt,
  };
  if (approver !== undefined) record.approver = approver;
  if (hmacKey) {
    const sigPayload = `${record.mode}\n${record.runId}\n${record.target}\n${record.changesHash}\n${record.approver}\n${record.approvedAt}`;
    record.signature = crypto.createHmac('sha256', hmacKey).update(sigPayload, 'utf8').digest('hex');
  }
  return record;
}

// === Scenario 1: Behavioral/DOM assertion + external setup + env-var secret + finding/bug link ===
await check('Scenario 1 (buggy): runs setup + stable locators + env-var secret and fails at intended Save draft assertion', async () => {
  await resetMetrics();
  removeFileIfExists(editorMarker);
  const res = runPlaywright('behavioral-setup', {
    QA_BASE_URL: `${baseOrigin}/buggy/editor`,
    QA_SETUP_MARKER: editorMarker,
    QA_EDITOR_TOKEN: 'super-secret-e2e-token-999',
  });
  assert.notEqual(res.status, 0, `expected buggy revision to fail:\n${res.output}`);
  assert.equal(fs.existsSync(editorMarker), true, 'setup marker should have been written before browser steps');
  assert.match(res.output, /Save draft/, `expected Save draft assertion in failure output:\n${res.output}`);
  assert.match(res.output, /Save darft/, `expected Save darft actual text in failure output:\n${res.output}`);
});

await check('Scenario 1 (fixed): exact same exported test passes on fixed revision', async () => {
  await resetMetrics();
  removeFileIfExists(editorMarker);
  const res = runPlaywright('behavioral-setup', {
    QA_BASE_URL: `${baseOrigin}/fixed/editor`,
    QA_SETUP_MARKER: editorMarker,
    QA_EDITOR_TOKEN: 'super-secret-e2e-token-999',
  });
  assert.equal(res.status, 0, `expected fixed revision to pass:\n${res.output}`);
  assert.equal(fs.existsSync(editorMarker), true);
  assert.match(fs.readFileSync(editorMarker, 'utf8'), /\/fixed\/editor/);
});

await check('Scenario 1 (setup failure): stops with QA_SETUP_FAILED before any browser request (0 requests)', async () => {
  await resetMetrics();
  removeFileIfExists(editorMarker);
  const res = runPlaywright('behavioral-setup', {
    QA_BASE_URL: `${baseOrigin}/fixed/editor`,
    QA_SETUP_MARKER: editorMarker,
    QA_EDITOR_TOKEN: 'super-secret-e2e-token-999',
    QA_FAIL_SETUP: '1',
  });
  assert.notEqual(res.status, 0);
  assert.match(res.output, /\[QA_SETUP_FAILED\]/, `expected QA_SETUP_FAILED:\n${res.output}`);
  assert.match(res.output, /Project team/, `expected Project team maintainer:\n${res.output}`);
  const metrics = await getMetrics();
  assert.equal(metrics.browserRequests, 0, `expected 0 browser requests when setup fails, saw ${metrics.browserRequests}`);
});

await check('Scenario 1 (missing secret env var): fails with QA_MISSING_ENV naming QA_EDITOR_TOKEN', async () => {
  await resetMetrics();
  removeFileIfExists(editorMarker);
  const res = runPlaywright('behavioral-setup', {
    QA_BASE_URL: `${baseOrigin}/fixed/editor`,
    QA_SETUP_MARKER: editorMarker,
  });
  assert.notEqual(res.status, 0);
  assert.match(res.output, /\[QA_MISSING_ENV\].*QA_EDITOR_TOKEN/, `expected QA_MISSING_ENV:\n${res.output}`);
});

await check('Scenario 1 (traceability): spec and README link finding, bug, and local/CI commands', async () => {
  const spec = fs.readFileSync(path.join(bundlesRoot, 'behavioral-setup', 'save-label-typo.spec.mjs'), 'utf8');
  const readme = fs.readFileSync(path.join(bundlesRoot, 'behavioral-setup', 'README.md'), 'utf8');
  assert.match(spec, /F-BEH-01/);
  assert.match(spec, /BUG-496/);
  assert.match(spec, /docs\/bugs\/BUG-496\.md/);
  assert.match(readme, /F-BEH-01/);
  assert.match(readme, /BUG-496/);
  assert.match(readme, /playwright test/);
  assert.match(readme, /CI=true/);
});

// === Scenario 2: Visual regional screenshot match (AC 15 & AC 21) ===
await check('Scenario 2 (visual buggy): fails with QA_VISUAL_MISMATCH on clipped heading banner', async () => {
  const res = runPlaywright('visual-heading', {
    QA_BASE_URL: `${baseOrigin}/buggy/visual`,
  });
  assert.notEqual(res.status, 0, `expected clipped banner to fail:\n${res.output}`);
  assert.match(res.output, /\[QA_VISUAL_MISMATCH\]/, `expected QA_VISUAL_MISMATCH:\n${res.output}`);
});

await check('Scenario 2 (visual fixed): passes with exact committed expected-heading.png on fixed revision', async () => {
  const res = runPlaywright('visual-heading', {
    QA_BASE_URL: `${baseOrigin}/fixed/visual`,
  });
  assert.equal(res.status, 0, `expected unclipped banner to pass:\n${res.output}`);
});

// === Scenario 3: Production replay — mutating setup command + browser write ===
const prodSetupURL = `${baseOrigin}/prod-setup`;
const prodSetupChanges = [
  'setup:Seed production verification record',
  'browserStep:Step 2: Submit production change',
];

async function expectProdSetupBlocked(label, envOverrides) {
  await check(`Scenario 3 (blocked — ${label}): stops before setup and performs 0 production writes`, async () => {
    await resetMetrics();
    removeFileIfExists(prodMarker);
    const res = runPlaywright('prod-setup-write', {
      QA_BASE_URL: prodSetupURL,
      QA_TARGET_ENV: 'production',
      QA_PROD_SETUP_MARKER: prodMarker,
      ...envOverrides,
    });
    assert.notEqual(res.status, 0, `expected block (${label}):\n${res.output}`);
    assert.match(res.output, /\[QA_PRODUCTION_APPROVAL_BLOCKED\]/, `expected block code (${label}):\n${res.output}`);
    assert.equal(fs.existsSync(prodMarker), false, 'mutating production setup must NOT run when approval is blocked');
    const metrics = await getMetrics();
    assert.equal(metrics.prodWrites, 0, 'prodWrites must be 0');
    assert.equal(metrics.browserRequests, 0, 'browserRequests must be 0 when blocked at setup');
  });
}

await expectProdSetupBlocked('missing local approval', { QA_RUN_ID: 'local-p3-missing' });
await expectProdSetupBlocked('missing CI approval', { CI: 'true', QA_CI_RUN_ID: 'ci-p3-missing', QA_AUTHORIZED_APPROVERS: 'alice' });
await expectProdSetupBlocked('mismatched run ID', {
  QA_RUN_ID: 'local-p3-current',
  QA_APPROVAL_JSON: JSON.stringify(makeApproval({ mode: 'local', runId: 'local-p3-stale', target: prodSetupURL, intendedChanges: prodSetupChanges })),
});
await expectProdSetupBlocked('mismatched target', {
  QA_RUN_ID: 'local-p3-target',
  QA_APPROVAL_JSON: JSON.stringify(makeApproval({ mode: 'local', runId: 'local-p3-target', target: `${baseOrigin}/other-target`, intendedChanges: prodSetupChanges })),
});
await expectProdSetupBlocked('mismatched intended changes', {
  QA_RUN_ID: 'local-p3-changes',
  QA_APPROVAL_JSON: JSON.stringify(makeApproval({ mode: 'local', runId: 'local-p3-changes', target: prodSetupURL, intendedChanges: ['setup:Other change'] })),
});
await expectProdSetupBlocked('unauthorized CI approver', {
  CI: 'true',
  QA_CI_RUN_ID: 'ci-p3-unauth',
  QA_AUTHORIZED_APPROVERS: 'alice,bob',
  QA_CI_APPROVAL_JSON: JSON.stringify(makeApproval({ mode: 'ci', runId: 'ci-p3-unauth', target: prodSetupURL, intendedChanges: prodSetupChanges, approver: 'mallory' })),
});

await check('Scenario 3 (matching local approval): runs setup, performs production write, and passes', async () => {
  await resetMetrics();
  removeFileIfExists(prodMarker);
  const approval = makeApproval({ mode: 'local', runId: 'local-p3-ok', target: prodSetupURL, intendedChanges: prodSetupChanges });
  const res = runPlaywright('prod-setup-write', {
    QA_BASE_URL: prodSetupURL,
    QA_TARGET_ENV: 'production',
    QA_PROD_SETUP_MARKER: prodMarker,
    QA_RUN_ID: 'local-p3-ok',
    QA_APPROVAL_JSON: JSON.stringify(approval),
  });
  assert.equal(res.status, 0, `expected matching local approval to pass:\n${res.output}`);
  assert.equal(fs.existsSync(prodMarker), true, 'setup marker should exist after approved local run');
  const metrics = await getMetrics();
  assert.equal(metrics.prodWrites, 1);
});

await check('Scenario 3 (matching CI approval + HMAC): runs setup, performs production write, and passes', async () => {
  await resetMetrics();
  removeFileIfExists(prodMarker);
  const hmacKey = 'e2e-ci-hmac-secret';
  const approval = makeApproval({
    mode: 'ci',
    runId: 'ci-p3-ok',
    target: prodSetupURL,
    intendedChanges: prodSetupChanges,
    approver: 'release-lead',
    hmacKey,
  });
  const res = runPlaywright('prod-setup-write', {
    CI: 'true',
    QA_BASE_URL: prodSetupURL,
    QA_TARGET_ENV: 'production',
    QA_PROD_SETUP_MARKER: prodMarker,
    QA_CI_RUN_ID: 'ci-p3-ok',
    QA_AUTHORIZED_APPROVERS: 'alice, release-lead',
    QA_APPROVAL_HMAC_KEY: hmacKey,
    QA_CI_APPROVAL_JSON: JSON.stringify(approval),
  });
  assert.equal(res.status, 0, `expected matching CI approval to pass:\n${res.output}`);
  assert.equal(fs.existsSync(prodMarker), true);
  const metrics = await getMetrics();
  assert.equal(metrics.prodWrites, 1);
});

// === Scenario 4: Production replay — browser-only write (no mutating setup) ===
const prodBrowserURL = `${baseOrigin}/prod-browser`;
const prodBrowserChanges = ['browserStep:Step 2: Save production setting'];

async function expectProdBrowserBlocked(label, envOverrides) {
  await check(`Scenario 4 (blocked — ${label}): stops before first production browser write (0 writes)`, async () => {
    await resetMetrics();
    const res = runPlaywright('prod-browser-write', {
      QA_BASE_URL: prodBrowserURL,
      QA_TARGET_ENV: 'production',
      ...envOverrides,
    });
    assert.notEqual(res.status, 0, `expected block (${label}):\n${res.output}`);
    assert.match(res.output, /\[QA_PRODUCTION_APPROVAL_BLOCKED\]/, `expected block code (${label}):\n${res.output}`);
    const metrics = await getMetrics();
    assert.equal(metrics.prodWrites, 0, `prodWrites must be 0 when blocked (${label})`);
  });
}

await expectProdBrowserBlocked('missing local approval', { QA_RUN_ID: 'local-p4-missing' });
await expectProdBrowserBlocked('missing CI approval', { CI: 'true', QA_CI_RUN_ID: 'ci-p4-missing', QA_AUTHORIZED_APPROVERS: 'alice' });
await expectProdBrowserBlocked('mismatched CI run ID', {
  CI: 'true',
  QA_CI_RUN_ID: 'ci-p4-current',
  QA_AUTHORIZED_APPROVERS: 'alice',
  QA_CI_APPROVAL_JSON: JSON.stringify(makeApproval({ mode: 'ci', runId: 'ci-p4-old', target: prodBrowserURL, intendedChanges: prodBrowserChanges, approver: 'alice' })),
});
await expectProdBrowserBlocked('mismatched target', {
  CI: 'true',
  QA_CI_RUN_ID: 'ci-p4-target',
  QA_AUTHORIZED_APPROVERS: 'alice',
  QA_CI_APPROVAL_JSON: JSON.stringify(makeApproval({ mode: 'ci', runId: 'ci-p4-target', target: `${baseOrigin}/wrong-prod`, intendedChanges: prodBrowserChanges, approver: 'alice' })),
});
await expectProdBrowserBlocked('mismatched intended changes', {
  CI: 'true',
  QA_CI_RUN_ID: 'ci-p4-changes',
  QA_AUTHORIZED_APPROVERS: 'alice',
  QA_CI_APPROVAL_JSON: JSON.stringify(makeApproval({ mode: 'ci', runId: 'ci-p4-changes', target: prodBrowserURL, intendedChanges: ['browserStep:Step 2: Delete all'], approver: 'alice' })),
});
await expectProdBrowserBlocked('unauthorized CI approver', {
  CI: 'true',
  QA_CI_RUN_ID: 'ci-p4-unauth',
  QA_AUTHORIZED_APPROVERS: 'alice',
  QA_CI_APPROVAL_JSON: JSON.stringify(makeApproval({ mode: 'ci', runId: 'ci-p4-unauth', target: prodBrowserURL, intendedChanges: prodBrowserChanges, approver: 'eve' })),
});

await check('Scenario 4 (matching local approval): executes production browser write and passes', async () => {
  await resetMetrics();
  const approval = makeApproval({ mode: 'local', runId: 'local-p4-ok', target: prodBrowserURL, intendedChanges: prodBrowserChanges });
  const res = runPlaywright('prod-browser-write', {
    QA_BASE_URL: prodBrowserURL,
    QA_TARGET_ENV: 'production',
    QA_RUN_ID: 'local-p4-ok',
    QA_APPROVAL_JSON: JSON.stringify(approval),
  });
  assert.equal(res.status, 0, `expected matching local approval to pass:\n${res.output}`);
  const metrics = await getMetrics();
  assert.equal(metrics.prodWrites, 1);
});

await check('Scenario 4 (matching CI approval): executes production browser write and passes', async () => {
  await resetMetrics();
  const approval = makeApproval({ mode: 'ci', runId: 'ci-p4-ok', target: prodBrowserURL, intendedChanges: prodBrowserChanges, approver: 'alice' });
  const res = runPlaywright('prod-browser-write', {
    CI: 'true',
    QA_BASE_URL: prodBrowserURL,
    QA_TARGET_ENV: 'production',
    QA_CI_RUN_ID: 'ci-p4-ok',
    QA_AUTHORIZED_APPROVERS: 'alice,bob',
    QA_CI_APPROVAL_JSON: JSON.stringify(approval),
  });
  assert.equal(res.status, 0, `expected matching CI approval to pass:\n${res.output}`);
  const metrics = await getMetrics();
  assert.equal(metrics.prodWrites, 1);
});

// === Scenario 5: Secret-free verification across all exported text files ===
await check('Scenario 5 (secret-free export): zero raw credentials or tokens in any exported bundle file', async () => {
  const forbidden = [
    /super-secret-e2e-token-999/,
    /Bearer\s+[A-Za-z0-9._-]{16,}/i,
    /\bghp_[A-Za-z0-9]{20,}\b/,
    /\{\{(username|password)\}\}/,
    /https?:\/\/[^/\s:@]+:[^/\s@]+@/,
  ];
  let scanned = 0;
  for (const subdir of ['behavioral-setup', 'visual-heading', 'prod-setup-write', 'prod-browser-write']) {
    const dir = path.join(bundlesRoot, subdir);
    for (const entry of fs.readdirSync(dir)) {
      const full = path.join(dir, entry);
      if (!fs.statSync(full).isFile() || entry.endsWith('.png')) continue;
      const content = fs.readFileSync(full, 'utf8');
      scanned += 1;
      for (const rx of forbidden) {
        assert.equal(rx.test(content), false, `Found forbidden secret pattern ${rx} in ${subdir}/${entry}`);
      }
    }
  }
  assert.ok(scanned >= 20, `expected at least 20 exported text files scanned, got ${scanned}`);
});

console.log(`Playwright E2E checks passed: ${passed}`);
EOF

node "$WORK_DIR/run-e2e.mjs" "$BUNDLES_DIR" "$PW_BIN" "$PORT" "$EDITOR_MARKER" "$PROD_MARKER"
