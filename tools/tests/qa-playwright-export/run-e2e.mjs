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

// Reads a whole response and resolves with its JSON body; anything but HTTP 200 with JSON rejects.
function readJSON(res, request, { resolve, reject }) {
  let body = '';
  res.setEncoding('utf8');
  res.on('data', (chunk) => { body += chunk; });
  res.on('end', () => {
    try {
      assert.equal(res.statusCode, 200, `Expected HTTP 200 for ${request}, got ${res.statusCode}: ${body}`);
      resolve(JSON.parse(body));
    } catch (error) {
      reject(error);
    }
  });
}

function httpJSON(method, pathname) {
  // Avoid undici's keep-alive connection pool across synchronous spawnSync calls:
  // a blocking Playwright run can exceed http.Server's keepAliveTimeout and leave a stale half-closed socket.
  return new Promise((resolve, reject) => {
    const options = {
      host: '127.0.0.1',
      port: Number(port),
      path: pathname,
      method,
      agent: false,
      headers: { connection: 'close' },
    };
    const req = http.request(options, (res) => readJSON(res, `${method} ${pathname}`, { resolve, reject }));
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
