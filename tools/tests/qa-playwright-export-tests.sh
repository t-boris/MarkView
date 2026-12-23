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
BASE_TMP="${TMPDIR:-/tmp}"
BASE_TMP="${BASE_TMP%/}"
TMP_DIR=$(mktemp -d "${BASE_TMP}/mv-qa-pw-export-tests.XXXXXX")
trap 'rm -rf "$TMP_DIR"' EXIT

# --- Extract JS runtime, Playwright config, and local runner directly from QARegressionExporter.swift
python3 - "$REPO_ROOT/MarkView/Models/QA/QARegressionExporter+Runner.swift" "$TMP_DIR" <<'PY'
import re
import sys
from pathlib import Path

swift_path = Path(sys.argv[1])
out_dir = Path(sys.argv[2])
text = swift_path.read_text(encoding="utf-8")
runtime_paths = [swift_path.parent / name for name in ("QARegressionRuntime.swift", "QARegressionRuntime+PNG.swift")]

def extract_raw_multiline(constant: str) -> str:
    anchor = f"static let {constant} = "
    for source in runtime_paths:
        runtime_text = source.read_text(encoding="utf-8")
        start = runtime_text.find(anchor)
        if start == -1:
            continue
        open_marker = '#"""\n'
        open_idx = runtime_text.find(open_marker, start)
        assert open_idx != -1, f"Could not find raw multiline opening of {constant}"
        body_start = open_idx + len(open_marker)
        close_idx = runtime_text.find('\n"""#', body_start)
        assert close_idx != -1, f"Could not find raw multiline closing of {constant}"
        return runtime_text[body_start:close_idx]
    raise AssertionError(f"Could not find {constant} in the runtime sources")

def extract_indented_multiline(func_name: str, declaration: str = "static func {}(") -> str:
    anchor = declaration.format(func_name)
    start = text.find(anchor)
    assert start != -1, f"Could not find {func_name} in {swift_path}"
    open_marker = '"""\n'
    open_idx = text.find(open_marker, start)
    assert open_idx != -1, f"Could not find multiline opening in {func_name}"
    body_start = open_idx + len(open_marker)
    m = re.search(r'\n([ \t]*)"""', text[body_start:])
    assert m is not None, f"Could not find multiline closing in {func_name}"
    indent = m.group(1)
    raw = text[body_start:body_start + m.start()]
    lines = []
    for line in raw.split("\n"):
        if line.startswith(indent):
            lines.append(line[len(indent):])
        elif line.strip() == "":
            lines.append("")
        else:
            lines.append(line)
    return "\n".join(lines)

runtime_js = "\n\n".join(extract_raw_multiline(name) for name in (
    "approvalSource", "setupSource", "pngDecodingSource", "visualComparisonSource"
))
config_js = extract_indented_multiline("renderConfig").replace("\\\\", "\\")
runner_template = "\n\n".join([extract_indented_multiline("renderLocalRunner")] + [
    extract_indented_multiline(name, "static let {} = ") for name in ("localRunnerProcess", "localRunnerMain")
])

runner_js = (
    runner_template
    .replace(r"\(runtimeFileName)", "regression-runtime.mjs")
    .replace(r"\(jsString(configFileName))", '"playwright.config.mjs"')
    .replace(r"\(jsString(cleanTargetURL))", '"https://prod.example.com/checkout"')
    .replace(r"\(jsString(draft.targetKind.rawValue))", '"production"')
    .replace(r"\(changesLiteral)", '[\n  "setup:Seed production verification record",\n  "browserStep:Step 4: Submit checkout",\n]')
    .replace("\\\\", "\\")
)

(out_dir / "regression-runtime.mjs").write_text(runtime_js, encoding="utf-8")
(out_dir / "playwright.config.mjs").write_text(config_js, encoding="utf-8")
(out_dir / "run-local.mjs").write_text(runner_js, encoding="utf-8")
PY

# --- Part 1: Node runtime & local-runner tests (runs on BOTH macOS and Linux CI)
cat > "$TMP_DIR/node-runtime-tests.mjs" <<'EOF'
import assert from 'node:assert/strict';
import crypto from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import { spawnSync } from 'node:child_process';
import zlib from 'node:zlib';

const tmpDir = process.argv[2];
const repoRoot = process.argv[3];

const runtime = await import(path.join(tmpDir, 'regression-runtime.mjs'));
const {
  assertProductionApproval,
  comparePNGs,
  computeChangesHash,
  decodePNG,
  normalizeTarget,
  requiredEnv,
  runRequiredSetup,
} = runtime;

let passed = 0;
function check(name, fn) {
  try {
    fn();
    console.log(`ok   [node] ${name}`);
    passed += 1;
  } catch (error) {
    console.error(`FAIL [node] ${name}: ${error?.stack || error}`);
    process.exit(1);
  }
}

function withEnv(overrides, fn) {
  const managed = [
    'CI',
    'GITHUB_ACTIONS',
    'GITHUB_RUN_ID',
    'GITHUB_RUN_ATTEMPT',
    'GITHUB_JOB',
    'QA_APPROVAL_MODE',
    'QA_RUN_ID',
    'QA_CI_RUN_ID',
    'QA_APPROVAL_FILE',
    'QA_APPROVAL_JSON',
    'QA_LOCAL_APPROVAL_FILE',
    'QA_LOCAL_APPROVAL_JSON',
    'QA_CI_APPROVAL_FILE',
    'QA_CI_APPROVAL_JSON',
    'QA_AUTHORIZED_APPROVERS',
    'QA_APPROVAL_HMAC_KEY',
    'QA_TEST_SECRET_VAR',
  ];
  const saved = new Map();
  for (const key of new Set([...managed, ...Object.keys(overrides)])) {
    saved.set(key, process.env[key]);
    delete process.env[key];
  }
  for (const [k, v] of Object.entries(overrides)) {
    if (v !== undefined && v !== null) {
      process.env[k] = String(v);
    }
  }
  try {
    return fn();
  } finally {
    for (const [k, v] of saved.entries()) {
      if (v === undefined) delete process.env[k];
      else process.env[k] = v;
    }
  }
}

// --- Minimal PNG encoder for testing decodePNG & comparePNGs across color types and filters
const crcTable = new Uint32Array(256);
for (let n = 0; n < 256; n += 1) {
  let c = n;
  for (let k = 0; k < 8; k += 1) {
    c = (c & 1) ? (0xedb88320 ^ (c >>> 1)) : (c >>> 1);
  }
  crcTable[n] = c >>> 0;
}
function crc32(buf) {
  let c = 0xffffffff;
  for (let i = 0; i < buf.length; i += 1) {
    c = crcTable[(c ^ buf[i]) & 0xff] ^ (c >>> 8);
  }
  return (c ^ 0xffffffff) >>> 0;
}
function pngChunk(type, data) {
  const len = Buffer.alloc(4);
  len.writeUInt32BE(data.length, 0);
  const t = Buffer.from(type, 'ascii');
  const crcBuf = Buffer.alloc(4);
  crcBuf.writeUInt32BE(crc32(Buffer.concat([t, data])), 0);
  return Buffer.concat([len, t, data, crcBuf]);
}
function paeth(a, b, c) {
  const p = a + b - c;
  const pa = Math.abs(p - a);
  const pb = Math.abs(p - b);
  const pc = Math.abs(p - c);
  if (pa <= pb && pa <= pc) return a;
  if (pb <= pc) return b;
  return c;
}
function encodePNG({ width, height, colorType = 6, rawRows, filterTypes = null, palette = null, trns = null }) {
  const bpp = { 0: 1, 2: 3, 3: 1, 4: 2, 6: 4 }[colorType];
  const stride = width * bpp;
  const scanlines = [];
  let prev = new Uint8Array(stride);
  for (let y = 0; y < height; y += 1) {
    const f = filterTypes ? filterTypes[y % filterTypes.length] : 0;
    const curr = rawRows[y];
    const row = Buffer.alloc(1 + stride);
    row[0] = f;
    for (let x = 0; x < stride; x += 1) {
      const left = x >= bpp ? curr[x - bpp] : 0;
      const up = y > 0 ? prev[x] : 0;
      const upLeft = x >= bpp && y > 0 ? prev[x - bpp] : 0;
      let val;
      if (f === 0) val = curr[x];
      else if (f === 1) val = (curr[x] - left) & 0xff;
      else if (f === 2) val = (curr[x] - up) & 0xff;
      else if (f === 3) val = (curr[x] - ((left + up) >> 1)) & 0xff;
      else if (f === 4) val = (curr[x] - paeth(left, up, upLeft)) & 0xff;
      row[1 + x] = val;
    }
    scanlines.push(row);
    prev = curr;
  }
  const ihdr = Buffer.alloc(13);
  ihdr.writeUInt32BE(width, 0);
  ihdr.writeUInt32BE(height, 4);
  ihdr[8] = 8; // bitDepth
  ihdr[9] = colorType;
  ihdr[10] = 0;
  ihdr[11] = 0;
  ihdr[12] = 0;
  const sig = Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]);
  const chunks = [pngChunk('IHDR', ihdr)];
  if (palette) chunks.push(pngChunk('PLTE', Buffer.from(palette)));
  if (trns) chunks.push(pngChunk('tRNS', Buffer.from(trns)));
  chunks.push(pngChunk('IDAT', zlib.deflateSync(Buffer.concat(scanlines))));
  chunks.push(pngChunk('IEND', Buffer.alloc(0)));
  return Buffer.concat([sig, ...chunks]);
}
function solidRGBA(width, height, r, g, b, a = 255, filterTypes = [0]) {
  const rows = [];
  for (let y = 0; y < height; y += 1) {
    const row = new Uint8Array(width * 4);
    for (let x = 0; x < width; x += 1) {
      row[x * 4] = r;
      row[x * 4 + 1] = g;
      row[x * 4 + 2] = b;
      row[x * 4 + 3] = a;
    }
    rows.push(row);
  }
  return encodePNG({ width, height, colorType: 6, rawRows: rows, filterTypes });
}

// 1. normalizeTarget & computeChangesHash
check('normalizeTarget strips userinfo, fragment, trailing slashes, and lowercases scheme/host', () => {
  assert.equal(normalizeTarget('HTTPS://user:pass@App.Example.COM/path/to/app///#section'), 'https://app.example.com/path/to/app');
  assert.equal(normalizeTarget('https://Example.COM/'), 'https://example.com');
  assert.equal(normalizeTarget('http://127.0.0.1:4123/editor?page=2'), 'http://127.0.0.1:4123/editor?page=2');
  assert.equal(normalizeTarget('  not-a-url/Path  '), 'not-a-url/path');
  assert.equal(normalizeTarget('   '), '');
});

check('computeChangesHash is deterministic and sensitive to target and intended changes', () => {
  const h1 = computeChangesHash('https://Prod.Example.com/app/', ['setup:Seed row', 'browserStep:Click save']);
  const h2 = computeChangesHash('https://prod.example.com/app', ['  setup:Seed row  ', 'browserStep:Click save']);
  assert.equal(h1.length, 64);
  assert.match(h1, /^[0-9a-f]{64}$/);
  assert.equal(h1, h2);

  const diffTarget = computeChangesHash('https://staging.example.com/app', ['setup:Seed row', 'browserStep:Click save']);
  const diffChange = computeChangesHash('https://prod.example.com/app', ['setup:Seed row', 'browserStep:Click delete']);
  const reordered = computeChangesHash('https://prod.example.com/app', ['browserStep:Click save', 'setup:Seed row']);
  assert.notEqual(h1, diffTarget);
  assert.notEqual(h1, diffChange);
  assert.notEqual(h1, reordered);
});

// 2. requiredEnv
check('requiredEnv returns value when set and throws QA_MISSING_ENV when missing or empty', () => {
  withEnv({ QA_TEST_SECRET_VAR: 's3cr3t-value' }, () => {
    assert.equal(requiredEnv('QA_TEST_SECRET_VAR'), 's3cr3t-value');
  });
  withEnv({}, () => {
    assert.throws(() => requiredEnv('QA_TEST_SECRET_VAR'), /\[QA_MISSING_ENV\].*QA_TEST_SECRET_VAR/);
  });
  withEnv({ QA_TEST_SECRET_VAR: '' }, () => {
    assert.throws(() => requiredEnv('QA_TEST_SECRET_VAR'), /\[QA_MISSING_ENV\].*QA_TEST_SECRET_VAR/);
  });
});

// 3. Local production approval
const prodTarget = 'https://prod.example.com/orders';
const prodChanges = ['setup:Seed order fixture', 'browserStep:Step 2: Submit order'];
const prodHash = computeChangesHash(prodTarget, prodChanges);

check('assertProductionApproval skips non-production targets and empty change lists', () => {
  withEnv({}, () => {
    assert.equal(assertProductionApproval({ target: prodTarget, targetKind: 'local', intendedChanges: prodChanges }), null);
    assert.equal(assertProductionApproval({ target: prodTarget, targetKind: 'development', intendedChanges: prodChanges }), null);
    assert.equal(assertProductionApproval({ target: prodTarget, targetKind: 'production', intendedChanges: [] }), null);
  });
});

check('local production approval succeeds on matching JSON and matching file (with runID alias)', () => {
  const validLocal = {
    mode: 'local',
    runId: 'local-run-001',
    target: 'HTTPS://PROD.EXAMPLE.COM/orders/',
    intendedChanges: prodChanges,
    changesHash: prodHash,
    confirmed: true,
  };
  withEnv({ QA_RUN_ID: 'local-run-001', QA_APPROVAL_JSON: JSON.stringify(validLocal) }, () => {
    const approved = assertProductionApproval({ target: prodTarget, targetKind: 'production', intendedChanges: prodChanges, phase: 'setup' });
    assert.equal(approved.runId, 'local-run-001');
  });

  const filePath = path.join(tmpDir, 'local-approval.json');
  fs.writeFileSync(
    filePath,
    JSON.stringify({
      mode: 'local',
      runID: 'local-run-002',
      target: prodTarget,
      intendedChanges: prodChanges,
      changesHash: prodHash,
      confirmed: true,
    })
  );
  withEnv({ QA_RUN_ID: 'local-run-002', QA_APPROVAL_FILE: filePath }, () => {
    const approved = assertProductionApproval({ target: prodTarget, targetKind: 'production', intendedChanges: prodChanges, phase: 'browser-write' });
    assert.equal(approved.runID, 'local-run-002');
  });
});

check('local production approval blocks missing, unconfirmed, wrong mode, wrong runId, wrong target, wrong changes, and tampered hash', () => {
  const base = {
    mode: 'local',
    runId: 'local-run-block',
    target: prodTarget,
    intendedChanges: prodChanges,
    changesHash: prodHash,
    confirmed: true,
  };

  // Missing approval
  withEnv({ QA_RUN_ID: 'local-run-block' }, () => {
    assert.throws(
      () => assertProductionApproval({ target: prodTarget, targetKind: 'production', intendedChanges: prodChanges }),
      /\[QA_PRODUCTION_APPROVAL_BLOCKED\].*No per-run production approval/
    );
  });
  // Missing run ID
  withEnv({ QA_APPROVAL_JSON: JSON.stringify(base) }, () => {
    assert.throws(
      () => assertProductionApproval({ target: prodTarget, targetKind: 'production', intendedChanges: prodChanges }),
      /\[QA_PRODUCTION_APPROVAL_BLOCKED\].*Missing current local run ID/
    );
  });
  // Wrong runId
  withEnv({ QA_RUN_ID: 'local-run-other', QA_APPROVAL_JSON: JSON.stringify(base) }, () => {
    assert.throws(
      () => assertProductionApproval({ target: prodTarget, targetKind: 'production', intendedChanges: prodChanges }),
      /\[QA_PRODUCTION_APPROVAL_BLOCKED\].*belongs to run/
    );
  });
  // Wrong target
  withEnv({ QA_RUN_ID: 'local-run-block', QA_APPROVAL_JSON: JSON.stringify({ ...base, target: 'https://other.example.com/orders' }) }, () => {
    assert.throws(
      () => assertProductionApproval({ target: prodTarget, targetKind: 'production', intendedChanges: prodChanges }),
      /\[QA_PRODUCTION_APPROVAL_BLOCKED\].*targets/
    );
  });
  // Wrong intendedChanges
  withEnv({ QA_RUN_ID: 'local-run-block', QA_APPROVAL_JSON: JSON.stringify({ ...base, intendedChanges: ['setup:Different'] }) }, () => {
    assert.throws(
      () => assertProductionApproval({ target: prodTarget, targetKind: 'production', intendedChanges: prodChanges }),
      /\[QA_PRODUCTION_APPROVAL_BLOCKED\].*intended changes/
    );
  });
  // Tampered hash
  withEnv({ QA_RUN_ID: 'local-run-block', QA_APPROVAL_JSON: JSON.stringify({ ...base, changesHash: '0'.repeat(64) }) }, () => {
    assert.throws(
      () => assertProductionApproval({ target: prodTarget, targetKind: 'production', intendedChanges: prodChanges }),
      /\[QA_PRODUCTION_APPROVAL_BLOCKED\].*changesHash/
    );
  });
  // Wrong mode (ci in local)
  withEnv({ QA_RUN_ID: 'local-run-block', QA_APPROVAL_JSON: JSON.stringify({ ...base, mode: 'ci' }) }, () => {
    assert.throws(
      () => assertProductionApproval({ target: prodTarget, targetKind: 'production', intendedChanges: prodChanges }),
      /\[QA_PRODUCTION_APPROVAL_BLOCKED\].*does not match required mode/
    );
  });
  // confirmed: false
  withEnv({ QA_RUN_ID: 'local-run-block', QA_APPROVAL_JSON: JSON.stringify({ ...base, confirmed: false }) }, () => {
    assert.throws(
      () => assertProductionApproval({ target: prodTarget, targetKind: 'production', intendedChanges: prodChanges }),
      /\[QA_PRODUCTION_APPROVAL_BLOCKED\].*confirmed/
    );
  });
  // Bad JSON / missing file
  withEnv({ QA_RUN_ID: 'local-run-block', QA_APPROVAL_JSON: '{not-json' }, () => {
    assert.throws(
      () => assertProductionApproval({ target: prodTarget, targetKind: 'production', intendedChanges: prodChanges }),
      /\[QA_PRODUCTION_APPROVAL_BLOCKED\].*invalid JSON/
    );
  });
  withEnv({ QA_RUN_ID: 'local-run-block', QA_APPROVAL_FILE: path.join(tmpDir, 'does-not-exist.json') }, () => {
    assert.throws(
      () => assertProductionApproval({ target: prodTarget, targetKind: 'production', intendedChanges: prodChanges }),
      /\[QA_PRODUCTION_APPROVAL_BLOCKED\].*Could not read approval file/
    );
  });
});

// 4. CI production approval (including HMAC-SHA256)
function signApproval(record, hmacKey) {
  const sigPayload = `${record.mode}\n${record.runId}\n${normalizeTarget(record.target)}\n${record.changesHash}\n${record.approver}\n${record.approvedAt || ''}`;
  return crypto.createHmac('sha256', hmacKey).update(sigPayload, 'utf8').digest('hex');
}

check('CI production approval succeeds with authorized approver (QA_CI_RUN_ID and GITHUB_RUN_ID fallback)', () => {
  const ciApproval = {
    mode: 'ci',
    runId: 'ci-run-42',
    target: prodTarget,
    intendedChanges: prodChanges,
    changesHash: prodHash,
    approver: 'Alice',
    confirmed: true,
    approvedAt: '2026-12-07T20:00:00Z',
  };
  withEnv(
    {
      CI: 'true',
      QA_CI_RUN_ID: 'ci-run-42',
      QA_AUTHORIZED_APPROVERS: 'bob, alice , release-bot',
      QA_CI_APPROVAL_JSON: JSON.stringify(ciApproval),
    },
    () => {
      const approved = assertProductionApproval({ target: prodTarget, targetKind: 'production', intendedChanges: prodChanges });
      assert.equal(approved.approver, 'Alice');
    }
  );

  const ghApproval = { ...ciApproval, runId: '987654-2-prod-qa' };
  withEnv(
    {
      CI: 'true',
      GITHUB_RUN_ID: '987654',
      GITHUB_RUN_ATTEMPT: '2',
      GITHUB_JOB: 'prod-qa',
      QA_AUTHORIZED_APPROVERS: 'alice',
      QA_CI_APPROVAL_JSON: JSON.stringify(ghApproval),
    },
    () => {
      const approved = assertProductionApproval({ target: prodTarget, targetKind: 'production', intendedChanges: prodChanges });
      assert.equal(approved.runId, '987654-2-prod-qa');
    }
  );
});

check('CI production approval blocks missing, wrong runId, wrong target, wrong changes, unauthorized approver, missing approvers list, and local mode', () => {
  const base = {
    mode: 'ci',
    runId: 'ci-run-99',
    target: prodTarget,
    intendedChanges: prodChanges,
    changesHash: prodHash,
    approver: 'alice',
    confirmed: true,
  };
  // Missing approval
  withEnv({ CI: 'true', QA_CI_RUN_ID: 'ci-run-99', QA_AUTHORIZED_APPROVERS: 'alice' }, () => {
    assert.throws(
      () => assertProductionApproval({ target: prodTarget, targetKind: 'production', intendedChanges: prodChanges }),
      /\[QA_PRODUCTION_APPROVAL_BLOCKED\]/
    );
  });
  // Missing CI run ID
  withEnv({ CI: 'true', QA_AUTHORIZED_APPROVERS: 'alice', QA_CI_APPROVAL_JSON: JSON.stringify(base) }, () => {
    assert.throws(
      () => assertProductionApproval({ target: prodTarget, targetKind: 'production', intendedChanges: prodChanges }),
      /\[QA_PRODUCTION_APPROVAL_BLOCKED\].*Missing current CI run ID/
    );
  });
  // Wrong CI runId
  withEnv({ CI: 'true', QA_CI_RUN_ID: 'ci-run-100', QA_AUTHORIZED_APPROVERS: 'alice', QA_CI_APPROVAL_JSON: JSON.stringify(base) }, () => {
    assert.throws(
      () => assertProductionApproval({ target: prodTarget, targetKind: 'production', intendedChanges: prodChanges }),
      /\[QA_PRODUCTION_APPROVAL_BLOCKED\].*belongs to run/
    );
  });
  // Wrong target
  withEnv({ CI: 'true', QA_CI_RUN_ID: 'ci-run-99', QA_AUTHORIZED_APPROVERS: 'alice', QA_CI_APPROVAL_JSON: JSON.stringify({ ...base, target: 'https://evil.example.com/orders' }) }, () => {
    assert.throws(
      () => assertProductionApproval({ target: prodTarget, targetKind: 'production', intendedChanges: prodChanges }),
      /\[QA_PRODUCTION_APPROVAL_BLOCKED\].*targets/
    );
  });
  // Wrong intendedChanges
  withEnv({ CI: 'true', QA_CI_RUN_ID: 'ci-run-99', QA_AUTHORIZED_APPROVERS: 'alice', QA_CI_APPROVAL_JSON: JSON.stringify({ ...base, intendedChanges: ['setup:Other'] }) }, () => {
    assert.throws(
      () => assertProductionApproval({ target: prodTarget, targetKind: 'production', intendedChanges: prodChanges }),
      /\[QA_PRODUCTION_APPROVAL_BLOCKED\].*intended changes/
    );
  });
  // Unauthorized participant
  withEnv({ CI: 'true', QA_CI_RUN_ID: 'ci-run-99', QA_AUTHORIZED_APPROVERS: 'bob,carol', QA_CI_APPROVAL_JSON: JSON.stringify(base) }, () => {
    assert.throws(
      () => assertProductionApproval({ target: prodTarget, targetKind: 'production', intendedChanges: prodChanges }),
      /\[QA_PRODUCTION_APPROVAL_BLOCKED\].*not authorized/
    );
  });
  // Missing QA_AUTHORIZED_APPROVERS
  withEnv({ CI: 'true', QA_CI_RUN_ID: 'ci-run-99', QA_CI_APPROVAL_JSON: JSON.stringify(base) }, () => {
    assert.throws(
      () => assertProductionApproval({ target: prodTarget, targetKind: 'production', intendedChanges: prodChanges }),
      /\[QA_PRODUCTION_APPROVAL_BLOCKED\].*QA_AUTHORIZED_APPROVERS/
    );
  });
  // Local approval rejected in CI
  withEnv({ CI: 'true', QA_CI_RUN_ID: 'ci-run-99', QA_AUTHORIZED_APPROVERS: 'alice', QA_CI_APPROVAL_JSON: JSON.stringify({ ...base, mode: 'local' }) }, () => {
    assert.throws(
      () => assertProductionApproval({ target: prodTarget, targetKind: 'production', intendedChanges: prodChanges }),
      /\[QA_PRODUCTION_APPROVAL_BLOCKED\].*does not match required mode/
    );
  });
});

check('CI production approval HMAC-SHA256 verification accepts valid signature and blocks missing, forged, or malformed signature', () => {
  const key = 'hmac-test-signing-key-2026';
  const base = {
    mode: 'ci',
    runId: 'ci-hmac-1',
    target: prodTarget,
    intendedChanges: prodChanges,
    changesHash: prodHash,
    approver: 'release-lead',
    confirmed: true,
    approvedAt: '2026-12-07T21:00:00Z',
  };
  const validSig = signApproval(base, key);

  withEnv(
    {
      CI: 'true',
      QA_CI_RUN_ID: 'ci-hmac-1',
      QA_AUTHORIZED_APPROVERS: 'release-lead',
      QA_APPROVAL_HMAC_KEY: key,
      QA_CI_APPROVAL_JSON: JSON.stringify({ ...base, signature: validSig }),
    },
    () => {
      const approved = assertProductionApproval({ target: prodTarget, targetKind: 'production', intendedChanges: prodChanges });
      assert.equal(approved.signature, validSig);
    }
  );

  // Missing signature
  withEnv(
    {
      CI: 'true',
      QA_CI_RUN_ID: 'ci-hmac-2',
      QA_AUTHORIZED_APPROVERS: 'release-lead',
      QA_APPROVAL_HMAC_KEY: key,
      QA_CI_APPROVAL_JSON: JSON.stringify({ ...base, runId: 'ci-hmac-2' }),
    },
    () => {
      assert.throws(
        () => assertProductionApproval({ target: prodTarget, targetKind: 'production', intendedChanges: prodChanges }),
        /\[QA_PRODUCTION_APPROVAL_BLOCKED\].*signature is required/
      );
    }
  );

  // Forged signature (same length)
  const forged = (validSig[0] === 'a' ? 'b' : 'a') + validSig.slice(1);
  withEnv(
    {
      CI: 'true',
      QA_CI_RUN_ID: 'ci-hmac-3',
      QA_AUTHORIZED_APPROVERS: 'release-lead',
      QA_APPROVAL_HMAC_KEY: key,
      QA_CI_APPROVAL_JSON: JSON.stringify({ ...base, runId: 'ci-hmac-3', signature: forged }),
    },
    () => {
      assert.throws(
        () => assertProductionApproval({ target: prodTarget, targetKind: 'production', intendedChanges: prodChanges }),
        /\[QA_PRODUCTION_APPROVAL_BLOCKED\].*HMAC signature is invalid/
      );
    }
  );

  // Short/malformed signature
  withEnv(
    {
      CI: 'true',
      QA_CI_RUN_ID: 'ci-hmac-4',
      QA_AUTHORIZED_APPROVERS: 'release-lead',
      QA_APPROVAL_HMAC_KEY: key,
      QA_CI_APPROVAL_JSON: JSON.stringify({ ...base, runId: 'ci-hmac-4', signature: 'deadbeef' }),
    },
    () => {
      assert.throws(
        () => assertProductionApproval({ target: prodTarget, targetKind: 'production', intendedChanges: prodChanges }),
        /\[QA_PRODUCTION_APPROVAL_BLOCKED\].*HMAC signature is invalid/
      );
    }
  );
});

// 5. runRequiredSetup
check('runRequiredSetup executes non-interactively, passes QA_BASE_URL, and throws QA_SETUP_FAILED on failure', () => {
  const workSubdir = path.join(tmpDir, 'setup-cwd');
  fs.mkdirSync(workSubdir, { recursive: true });
  // Reading stdin returns EOF immediately (non-interactive) and QA_BASE_URL is forwarded
  const ok = runRequiredSetup({
    command: 'read line || true; printf "base=%s cwd=%s" "$QA_BASE_URL" "$(basename "$PWD")"',
    workingDirectory: workSubdir,
    maintainer: 'Project team',
    baseURL: 'http://127.0.0.1:4199/app',
  });
  assert.equal(ok.status, 0);
  assert.equal(ok.stdout, 'base=http://127.0.0.1:4199/app cwd=setup-cwd');

  assert.throws(
    () => runRequiredSetup({ command: '', maintainer: 'Project team' }),
    /\[QA_SETUP_FAILED\].*empty.*Project team/
  );
  assert.throws(
    () => runRequiredSetup({ command: 'echo "seed boom" >&2; exit 17', maintainer: 'Platform team' }),
    /\[QA_SETUP_FAILED\].*exit code 17.*Platform team.*seed boom/
  );
});

// 6. decodePNG & comparePNGs
check('decodePNG handles color types 0/2/3/4/6, filters 0..4, invalid PNGs, and committed expected-heading.png', () => {
  // Committed fixture PNG
  const fixturePath = path.join(repoRoot, 'Tests/Fixtures/qa-regression/expected-heading.png');
  const fixtureBuf = fs.readFileSync(fixturePath);
  const decodedFixture = decodePNG(fixtureBuf);
  assert.equal(decodedFixture.width, 320);
  assert.equal(decodedFixture.height, 80);
  const selfCompare = comparePNGs(fixtureBuf, fixtureBuf, { maxDiffPixelRatio: 0, maxDiffPixels: 0, threshold: 0 });
  assert.equal(selfCompare.matched, true);
  assert.equal(selfCompare.diffPixels, 0);
  assert.equal(selfCompare.diffRatio, 0);

  // RGBA with all 5 filters (None, Sub, Up, Average, Paeth)
  const gradientRows = [];
  for (let y = 0; y < 5; y += 1) {
    const row = new Uint8Array(4 * 4);
    for (let x = 0; x < 4; x += 1) {
      row[x * 4] = (x * 40 + y * 15) & 0xff;
      row[x * 4 + 1] = (x * 20 + y * 30) & 0xff;
      row[x * 4 + 2] = (200 - x * 10 - y * 5) & 0xff;
      row[x * 4 + 3] = 255;
    }
    gradientRows.push(row);
  }
  const filteredPNG = encodePNG({ width: 4, height: 5, colorType: 6, rawRows: gradientRows, filterTypes: [0, 1, 2, 3, 4] });
  const decGrad = decodePNG(filteredPNG);
  assert.equal(decGrad.width, 4);
  assert.equal(decGrad.height, 5);
  assert.equal(decGrad.rgba[0], 0);
  assert.equal(decGrad.rgba[2], 200);
  assert.equal(decGrad.rgba[(4 * 4 + 3) * 4], (3 * 40 + 4 * 15) & 0xff);

  // RGB (colorType 2)
  const rgbPNG = encodePNG({ width: 2, height: 1, colorType: 2, rawRows: [new Uint8Array([10, 20, 30, 40, 50, 60])] });
  const decRGB = decodePNG(rgbPNG);
  assert.deepEqual(Array.from(decRGB.rgba), [10, 20, 30, 255, 40, 50, 60, 255]);

  // Grayscale (colorType 0) & Gray+Alpha (colorType 4) & Indexed (colorType 3)
  const grayPNG = encodePNG({ width: 1, height: 1, colorType: 0, rawRows: [new Uint8Array([128])] });
  assert.deepEqual(Array.from(decodePNG(grayPNG).rgba), [128, 128, 128, 255]);
  const gaPNG = encodePNG({ width: 1, height: 1, colorType: 4, rawRows: [new Uint8Array([90, 180])] });
  assert.deepEqual(Array.from(decodePNG(gaPNG).rgba), [90, 90, 90, 180]);
  const idxPNG = encodePNG({
    width: 2,
    height: 1,
    colorType: 3,
    rawRows: [new Uint8Array([0, 1])],
    palette: [255, 0, 0, 0, 255, 0],
    trns: [255, 128],
  });
  assert.deepEqual(Array.from(decodePNG(idxPNG).rgba), [255, 0, 0, 255, 0, 255, 0, 128]);

  // Bad signature
  assert.throws(() => decodePNG(Buffer.from('not a png file')), /Invalid PNG/);
});

check('comparePNGs enforces diffRatio, dimension mismatch, threshold, maxDiffPixelRatio, and maxDiffPixels boundaries', () => {
  const ref = solidRGBA(10, 10, 100, 100, 100, 255); // 100 pixels
  const same = solidRGBA(10, 10, 100, 100, 100, 255);
  const resSame = comparePNGs(same, ref, { maxDiffPixelRatio: 0, maxDiffPixels: 0, threshold: 0 });
  assert.equal(resSame.matched, true);
  assert.equal(resSame.diffPixels, 0);

  // Dimension mismatch
  const smaller = solidRGBA(8, 10, 100, 100, 100, 255);
  const resDim = comparePNGs(smaller, ref, { maxDiffPixelRatio: 0.5, threshold: 0.5 });
  assert.equal(resDim.matched, false);
  assert.equal(resDim.dimensionMismatch, true);
  assert.equal(resDim.diffRatio, 1);

  // Build 10x10 PNG with 5 pixels changed by +60 in red channel (60/255 ~= 0.2353)
  const rows = [];
  for (let y = 0; y < 10; y += 1) {
    const row = new Uint8Array(10 * 4);
    for (let x = 0; x < 10; x += 1) {
      const changed = y === 0 && x < 5;
      row[x * 4] = changed ? 160 : 100;
      row[x * 4 + 1] = 100;
      row[x * 4 + 2] = 100;
      row[x * 4 + 3] = 255;
    }
    rows.push(row);
  }
  const fiveDiff = encodePNG({ width: 10, height: 10, colorType: 6, rawRows: rows });

  // threshold 0.2 -> 5/100 pixels differ (0.05)
  const failRatio = comparePNGs(fiveDiff, ref, { maxDiffPixelRatio: 0.04, threshold: 0.2 });
  assert.equal(failRatio.matched, false);
  assert.equal(failRatio.diffPixels, 5);
  assert.equal(failRatio.diffRatio, 0.05);

  const passRatio = comparePNGs(fiveDiff, ref, { maxDiffPixelRatio: 0.05, threshold: 0.2 });
  assert.equal(passRatio.matched, true);
  assert.equal(passRatio.diffPixels, 5);

  // maxDiffPixels boundary (ratio passes at 0.1, but maxDiffPixels=4 fails while 5 passes)
  const failMaxPx = comparePNGs(fiveDiff, ref, { maxDiffPixelRatio: 0.1, maxDiffPixels: 4, threshold: 0.2 });
  assert.equal(failMaxPx.matched, false);
  const passMaxPx = comparePNGs(fiveDiff, ref, { maxDiffPixelRatio: 0.1, maxDiffPixels: 5, threshold: 0.2 });
  assert.equal(passMaxPx.matched, true);

  // Higher channel threshold (0.25 > 60/255) ignores all 5 pixels
  const passThresh = comparePNGs(fiveDiff, ref, { maxDiffPixelRatio: 0.0, maxDiffPixels: 0, threshold: 0.25 });
  assert.equal(passThresh.matched, true);
  assert.equal(passThresh.diffPixels, 0);
});

// 7. run-local.mjs refuses non-TTY production run
check('run-local.mjs exits non-zero when production run lacks interactive TTY', () => {
  const proc = spawnSync(process.execPath, [path.join(tmpDir, 'run-local.mjs')], {
    cwd: tmpDir,
    stdio: ['ignore', 'pipe', 'pipe'],
    encoding: 'utf8',
    env: { ...process.env, QA_TARGET_ENV: 'production', QA_BASE_URL: 'https://prod.example.com/checkout' },
  });
  assert.equal(proc.status, 2, `expected exit 2, got ${proc.status}; stderr=${proc.stderr}`);
  assert.match(proc.stderr, /\[QA_PRODUCTION_APPROVAL_BLOCKED\]/);
});

console.log(`Node runtime checks passed: ${passed}`);
EOF

node "$TMP_DIR/node-runtime-tests.mjs" "$TMP_DIR" "$REPO_ROOT"

# --- Part 2: Swift domain model tests + Swift<->Node parity (macOS with swiftc)
if [ "${MARKVIEW_QA_EXPORT_SKIP_SWIFT:-0}" = "1" ] || [ "$(uname -s)" != "Darwin" ] || ! command -v swiftc >/dev/null 2>&1; then
  echo "skip [swift] macOS swiftc domain checks (os=$(uname -s), swiftc=$(command -v swiftc || echo none))"
  exit 0
fi

cat > "$TMP_DIR/main.swift" <<'EOF'
import Foundation

var passed = 0
func check(_ condition: @autoclosure () -> Bool, _ name: String) {
    if condition() {
        print("ok   [swift] \(name)")
        passed += 1
    } else {
        fputs("FAIL [swift] \(name)\n", stderr)
        exit(1)
    }
}

let tmpRoot = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let repoRoot = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
let now = Date(timeIntervalSince1970: 1_765_000_000)

func makeWebScenario(
    appKind: QAAppKind = .web,
    actors: [QAActor] = [QAActor(id: "user", name: "Editor", app: "web")],
    apps: [QAApp] = [QAApp(id: "web", name: "Web App")],
    targetKind: QATargetKind = .local,
    targetURL: String = "http://127.0.0.1:4123/editor",
    baseline: QACondition? = nil,
    extraCondition: QACondition? = nil
) -> QAScenario {
    var nodes: [QANode] = [
        QANode(id: "open", kind: .action, title: "Open editor", actor: actors.first?.id, app: apps.first?.id, changesData: .no),
        QANode(id: "submit", kind: .action, title: "Apply changes", actor: actors.last?.id, app: apps.last?.id, changesData: .yes, condition: extraCondition),
        QANode(id: "verify", kind: .check, title: "Verify label", actor: actors.first?.id, app: apps.first?.id, changesData: .no)
    ]
    if actors.count == 1 {
        nodes[1].actor = actors[0].id
    }
    return QAScenario(
        id: "editor-save-scenario",
        title: "Editor save flow",
        goal: "Ensure Save draft label is correct",
        appKind: appKind,
        apps: apps,
        targets: [
            QATarget(
                id: "t1",
                kind: targetKind,
                name: targetKind == .production ? "Production" : "Local",
                locations: ["web": QALocation(url: targetURL)]
            )
        ],
        actors: actors,
        baseline: baseline,
        nodes: nodes,
        edges: [QAEdge(from: "open", to: "submit"), QAEdge(from: "submit", to: "verify")],
        start: "open",
        selected: ["open>submit>verify"],
        created: now,
        updated: now
    )
}

func makeFinding(time: Double? = 4.0) -> QAFinding {
    QAFinding(
        id: "F-001",
        node: "verify",
        branch: "open>submit>verify",
        app: "web",
        kind: .defect,
        severity: .high,
        title: "Save button shows typo Save darft",
        detail: "Clicking Apply changes renders Save darft instead of Save draft.",
        proposal: "Fix label text to Save draft.",
        isDefect: true,
        time: time
    )
}

// 1. Step preservation from recordedSteps & incomplete-step recovery from older text-only timeline
do {
    let scenario = makeWebScenario()
    let finding = makeFinding(time: 5.0)
    let recorded: [QARecordedStep] = [
        QARecordedStep(
            id: "s1", time: 1.0, branch: "open>submit>verify", node: "open", actor: "user", app: "web",
            kind: .fill, description: "Enter password",
            locator: QALocatorSpec(strategy: .testId, value: "editor-token", matchCount: 1, ambiguityResolved: true),
            value: "", valueKind: .envVar, envVarName: "QA_PASSWORD", secretRedacted: true, changesData: .no
        ),
        QARecordedStep(
            id: "s-http", time: 2.0, branch: "open>submit>verify", node: "submit", actor: "user", app: "web",
            kind: .http, description: "Background call"
        ),
        QARecordedStep(
            id: "s2", time: 3.0, branch: "open>submit>verify", node: "submit", actor: "user", app: "web",
            kind: .click, description: "Click Apply changes",
            locator: QALocatorSpec(strategy: .role, value: "Apply changes", role: "button", matchCount: 1, ambiguityResolved: true),
            changesData: .yes
        ),
        QARecordedStep(
            id: "s-other-branch", time: 2.5, branch: "other>branch", node: "open", actor: "user", app: "web",
            kind: .click, description: "Other branch click"
        ),
        QARecordedStep(
            id: "s-after-finding", time: 9.0, branch: "open>submit>verify", node: "verify", actor: "user", app: "web",
            kind: .click, description: "Click after finding"
        )
    ]
    let run = QARunRecord(
        id: "run-recorded-1", scenarioID: scenario.id, targetID: "t1", targetKind: .local,
        selected: ["open>submit>verify"], startedAt: now, recordedSteps: recorded
    )
    let draft = QARegressionDraft.make(finding: finding, run: run, scenario: scenario)
    check(draft.steps.count == 3, "prepends initial navigate and keeps only relevant recorded steps before finding.time")
    check(draft.steps[0].kind == .navigate && draft.steps[0].value == "http://127.0.0.1:4123/editor", "prepended navigate targets scrubbed targetURL")
    check(draft.steps[1].id == "s1" && draft.steps[2].id == "s2", "filters out http/other-branch/post-finding steps while preserving order")
    check(draft.incompleteSteps.isEmpty, "structured recorded steps have no missing fields")

    // Older text-only timeline run (recordedSteps == nil)
    let legacyRun = QARunRecord(
        id: "run-legacy-1", scenarioID: scenario.id, targetID: "t1", targetKind: .local,
        selected: ["open>submit>verify"], startedAt: now,
        timeline: [
            QATimelineEntry(id: 1, time: 1.0, branch: "open>submit>verify", node: "open", actor: "user", kind: .action, text: "Fill the draft title field"),
            QATimelineEntry(id: 2, time: 2.0, branch: "open>submit>verify", node: "submit", actor: "user", kind: .action, text: "Click Apply changes button"),
            QATimelineEntry(id: 3, time: 3.0, branch: "open>submit>verify", node: "verify", actor: "user", kind: .observation, text: "Saw Save darft")
        ],
        recordedSteps: nil
    )
    var legacyDraft = QARegressionDraft.make(finding: finding, run: legacyRun, scenario: scenario)
    check(legacyDraft.steps.count == 3, "recovers navigate + action steps from legacy text-only timeline")
    check(legacyDraft.incompleteSteps.count == 2, "surfaces incomplete recovered steps explicitly")
    check(legacyDraft.steps[1].missingFields == [.locator, .value], "recovered fill step surfaces both missing locator and missing value")
    check(legacyDraft.steps[2].missingFields == [.locator], "recovered click step surfaces missing locator")
    check(!legacyDraft.canReplay && !legacyDraft.canExport, "incomplete steps block replay and export")

    // Repair missing fields + supply expectation -> replay unblocks
    legacyDraft.steps[1].locator = QALocatorSpec(strategy: .testId, value: "draft-title", matchCount: 1, ambiguityResolved: true)
    legacyDraft.steps[1].value = "Release notes"
    legacyDraft.steps[2].locator = QALocatorSpec(strategy: .role, value: "Apply changes", role: "button", matchCount: 1, ambiguityResolved: true)
    legacyDraft.expectation = .behavioral(QABehavioralAssertion(
        kind: .hasText,
        locator: QALocatorSpec(strategy: .testId, value: "save-label", matchCount: 1, ambiguityResolved: true),
        expectedValue: "Save draft"
    ))
    check(legacyDraft.incompleteSteps.isEmpty && legacyDraft.canReplay, "editing recovered steps to supply locator & value unblocks replay")

    // Scope validation: non-web, multi-actor, multi-app
    let nativeDraft = QARegressionDraft.make(finding: finding, run: run, scenario: makeWebScenario(appKind: .nativeMacOS))
    check(nativeDraft.scopeProblem != nil && !nativeDraft.canReplay, "non-web scenario sets scopeProblem and blocks replay")

    let multiActor = makeWebScenario(actors: [QAActor(id: "a1", name: "Alice", app: "web"), QAActor(id: "a2", name: "Bob", app: "web")])
    let multiActorDraft = QARegressionDraft.make(finding: finding, run: run, scenario: multiActor)
    check(multiActorDraft.scopeProblem != nil && !multiActorDraft.canReplay, "multi-actor branch sets scopeProblem and blocks replay")

    let multiApp = makeWebScenario(apps: [QAApp(id: "web", name: "Web"), QAApp(id: "admin", name: "Admin")])
    let multiAppDraft = QARegressionDraft.make(finding: finding, run: run, scenario: multiApp)
    check(multiAppDraft.scopeProblem != nil && !multiAppDraft.canReplay, "multi-app branch sets scopeProblem and blocks replay")
}

// 2. Stable locator prioritization & ambiguity resolution
do {
    let candidates: [QALocatorCandidate] = [
        QALocatorCandidate(strategy: .css, value: "div > button.primary", matchCount: 1),
        QALocatorCandidate(strategy: .text, value: "Save", matchCount: 1),
        QALocatorCandidate(strategy: .placeholder, value: "Title", matchCount: 1),
        QALocatorCandidate(strategy: .label, value: "Draft title", matchCount: 1),
        QALocatorCandidate(strategy: .role, value: "Save", role: "button", matchCount: 1),
        QALocatorCandidate(strategy: .testId, value: "save-btn", matchCount: 1)
    ]
    let best = QALocatorSpec.best(from: candidates)
    check(best?.strategy == .testId && best?.value == "save-btn" && best?.isAmbiguous == false, "prioritizes unique testId over role/label/placeholder/text/css")
    check(best?.playwrightExpression() == #"page.getByTestId("save-btn")"#, "renders getByTestId expression")

    // Unique role beats ambiguous testId
    let mixed: [QALocatorCandidate] = [
        QALocatorCandidate(strategy: .testId, value: "dup-id", matchCount: 3),
        QALocatorCandidate(strategy: .role, value: "Apply changes", role: "button", matchCount: 1)
    ]
    let bestMixed = QALocatorSpec.best(from: mixed)
    check(bestMixed?.strategy == .role && bestMixed?.isAmbiguous == false, "prefers unique role locator over ambiguous testId")
    check(bestMixed?.playwrightExpression() == #"page.getByRole("button", { name: "Apply changes", exact: true })"#, "renders getByRole expression")

    // All ambiguous -> surfaces ambiguity and blocks replay until resolved
    let onlyAmbiguous: [QALocatorCandidate] = [
        QALocatorCandidate(strategy: .role, value: "Delete", role: "button", matchCount: 2),
        QALocatorCandidate(strategy: .label, value: "Delete row", matchCount: 3)
    ]
    var ambSpec = QALocatorSpec.best(from: onlyAmbiguous)!
    check(ambSpec.isAmbiguous && ambSpec.matchCount == 2, "surfaces ambiguity when all candidates match multiple elements")
    let scenario = makeWebScenario()
    let finding = makeFinding()
    var draft = QARegressionDraft.make(finding: finding, run: QARunRecord(id: "r-amb", scenarioID: scenario.id, targetID: "t1", targetKind: .local, selected: ["open>submit>verify"], startedAt: now), scenario: scenario)
    draft.steps = [
        QARecordedStep(id: "n1", kind: .navigate, value: "http://127.0.0.1:4123/editor"),
        QARecordedStep(id: "c1", kind: .click, description: "Click Delete", locator: ambSpec)
    ]
    draft.expectation = .behavioral(QABehavioralAssertion(kind: .visible, locator: QALocatorSpec(strategy: .testId, value: "done", matchCount: 1, ambiguityResolved: true)))
    check(draft.ambiguousSteps.count == 1 && !draft.canReplay, "ambiguous step blocks replay")

    // Disambiguate with explicit nth -> unblocks
    ambSpec.select(QALocatorCandidate(strategy: .role, value: "Delete", role: "button", matchCount: 2, nth: 1, frameSelector: "iframe#modal"))
    check(!ambSpec.isAmbiguous, "selecting disambiguated nth candidate resolves ambiguity")
    check(ambSpec.playwrightExpression() == #"page.frameLocator("iframe#modal").getByRole("button", { name: "Delete", exact: true }).nth(1)"#, "renders frameLocator and nth")
    draft.steps[1].locator = ambSpec
    check(draft.ambiguousSteps.isEmpty && draft.canReplay, "resolving ambiguity unblocks replay")
}

// 3. Credential/secret redaction & secret leak blocking
do {
    let u = QASecretGuard.sanitizeInputValue("{{username}}", isSecretField: false, fieldName: "email")
    check(u.kind == .envVar && u.envVarName == "QA_USERNAME" && u.redacted && u.value.isEmpty, "redacts {{username}} to QA_USERNAME envVar")

    let p = QASecretGuard.sanitizeInputValue("{{password}}", isSecretField: false, fieldName: "pass")
    check(p.kind == .envVar && p.envVarName == "QA_PASSWORD" && p.redacted && p.value.isEmpty, "redacts {{password}} to QA_PASSWORD envVar")

    let pwField = QASecretGuard.sanitizeInputValue("my-real-pass", isSecretField: true, fieldName: "user_password")
    check(pwField.kind == .envVar && pwField.envVarName == "QA_PASSWORD" && pwField.redacted, "redacts secret password field to envVar")

    let apiKeyField = QASecretGuard.sanitizeInputValue("plain-1234", isSecretField: false, fieldName: "api_key")
    check(apiKeyField.kind == .envVar && apiKeyField.envVarName == "QA_API_KEY" && apiKeyField.redacted, "redacts sensitive field name to suggested envVar")

    let scrubbed = QASecretGuard.scrubURL("https://alice:hunter2@app.example.com/login?token=abc123&page=2&api_key=xyz&tab=main")
    check(scrubbed.redacted, "scrubURL flags redaction")
    check(!scrubbed.url.contains("hunter2") && !scrubbed.url.contains("token=") && !scrubbed.url.contains("api_key="), "scrubURL strips userinfo and sensitive query params")
    check(scrubbed.url.contains("page=2") && scrubbed.url.contains("tab=main"), "scrubURL retains non-sensitive query params")

    let leakedToken = "ghp_1234567890abcdefghij1234567890"
    check(!QASecretGuard.detectLeakedSecrets(in: leakedToken).isEmpty, "detects GitHub token leak")
    check(!QASecretGuard.detectLeakedSecrets(in: "Bearer abcdefghijklmnop123456").isEmpty, "detects Bearer token leak")

    // Secret in plain step blocks replay; secret in assertion & setup blocks validation
    let scenario = makeWebScenario()
    var secretDraft = QARegressionDraft.make(
        finding: makeFinding(),
        run: QARunRecord(id: "r-sec", scenarioID: scenario.id, targetID: "t1", targetKind: .local, selected: ["open>submit>verify"], startedAt: now),
        scenario: scenario
    )
    secretDraft.steps = [
        QARecordedStep(id: "n", kind: .navigate, value: "http://127.0.0.1:4123/editor"),
        QARecordedStep(id: "f", kind: .fill, locator: QALocatorSpec(strategy: .testId, value: "tok", matchCount: 1, ambiguityResolved: true), value: leakedToken, valueKind: .plain)
    ]
    secretDraft.expectation = .behavioral(QABehavioralAssertion(kind: .hasText, locator: QALocatorSpec(strategy: .testId, value: "out", matchCount: 1, ambiguityResolved: true), expectedValue: "Bearer abcdefghijklmnop123456"))
    secretDraft.setup = QAExternalSetup(required: true, reason: "Seed", command: "curl -H 'Authorization: Bearer abcdefghijklmnop123456' http://127.0.0.1")
    check(secretDraft.replayBlockingReasons.contains { $0.contains("secret") }, "secret in plain step blocks replay")
    check(!secretDraft.expectation.isMeasurable, "secret in behavioral assertion fails expectation validation")
    check(!secretDraft.setup.problems.isEmpty, "secret in setup command fails setup validation")
}

// 4. Expectation gating, External setup gating, Verification gating & fingerprint invalidation
do {
    let baseline = QACondition(kind: .state, establish: "Seed database snapshot", verify: "Row exists", manual: true)
    let scenario = makeWebScenario(baseline: baseline)
    let run = QARunRecord(
        id: "run-gate", scenarioID: scenario.id, targetID: "t1", targetKind: .local,
        selected: ["open>submit>verify"], startedAt: now,
        recordedSteps: [
            QARecordedStep(id: "s1", time: 1.0, branch: "open>submit>verify", node: "submit", kind: .click, description: "Click Apply", locator: QALocatorSpec(strategy: .testId, value: "apply", matchCount: 1, ambiguityResolved: true))
        ]
    )
    var draft = QARegressionDraft.make(finding: makeFinding(), run: run, scenario: scenario)

    // .none expectation blocks
    check(!draft.expectation.isMeasurable && !draft.canReplay && !draft.canExport, "none expectation keeps finding blocked")

    // External setup detected with default Project team maintainer and blocks until command supplied
    check(draft.setup.required && draft.setup.maintainer == "Project team", "baseline automatically requires Project team setup")
    check(draft.setup.problems.contains { $0.lowercased().contains("project team") }, "missing setup command explains project team maintenance")

    // Unapproved visual expectation blocks
    let fixturePNG = try Data(contentsOf: repoRoot.appendingPathComponent("Tests/Fixtures/qa-regression/expected-heading.png"))
    let visualRegion = QACaptureRegion.element(QALocatorSpec(strategy: .testId, value: "heading-banner", matchCount: 1, ambiguityResolved: true))
    draft.expectation = .visual(QAVisualExpectation(referenceImagePNG: fixturePNG, approved: false, region: visualRegion))
    check(!draft.expectation.isMeasurable, "unapproved visual reference blocks expectation")

    draft.expectation = .visual(QAVisualExpectation(referenceImagePNG: fixturePNG, approved: true, approvedAt: now, region: visualRegion))
    check(draft.expectation.isMeasurable, "approved visual reference with valid PNG passes expectation")

    // Still blocked until setup command is provided
    check(!draft.canReplay, "missing setup command still blocks replay even with valid expectation")
    draft.setup.command = "true"
    check(draft.canReplay, "supplying non-interactive setup command unblocks replay")
    check(!draft.canExport, "unverified draft cannot export yet")

    // Non-reproduced verification outcomes keep export blocked
    let nonRepro: [QARegressionVerification.Outcome] = [
        .passedUnexpectedly(detail: "Passed on buggy"),
        .setupFailed(exitCode: 1, output: "failed"),
        .stepFailed(stepIndex: 0, stepDescription: "Click", error: "timeout"),
        .approvalBlocked(reason: "no approval"),
        .error("harness error")
    ]
    for outcome in nonRepro {
        draft.verification = QARegressionVerification(fingerprint: draft.fingerprint, outcome: outcome, verifiedAt: now, backendName: "test")
        check(!draft.canExport, "outcome \(outcome.summary) keeps export blocked")
        do {
            _ = try QARegressionExporter.generate(from: draft, requireVerified: true)
            check(false, "generate(requireVerified: true) must throw for non-reproduced outcome")
        } catch let error as QARegressionExportError {
            if case .blocked = error { /* expected */ } else { check(false, "expected .blocked error") }
        }
    }

    // Matching reproducedFailure unlocks export
    let verifiedFP = draft.fingerprint
    draft.verification = QARegressionVerification(
        fingerprint: verifiedFP,
        outcome: .reproducedFailure(detail: "Visual mismatch 42%"),
        verifiedAt: now,
        backendName: "playwright"
    )
    check(draft.isVerifiedForCurrentDraft && draft.canExport, "reproducedFailure with matching fingerprint unlocks export")

    // Any edit after verification invalidates fingerprint and re-blocks export
    draft.setup.command = "echo updated"
    check(draft.fingerprint != verifiedFP && !draft.isVerifiedForCurrentDraft && !draft.canExport, "editing setup command after verification invalidates verification and blocks export")
    draft.setup.command = "true"
    check(draft.isVerifiedForCurrentDraft && draft.canExport, "restoring exact state matches fingerprint again")

    draft.steps[1].description = "Edited click"
    check(!draft.isVerifiedForCurrentDraft && !draft.canExport, "editing a step after verification blocks export")
}

// 5. Production approval validation in Swift
do {
    let target = "https://Prod.Example.com/api/orders/"
    let changes = ["setup:Seed production fixture", "browserStep:Step 2: Click submit"]
    let localApp = QARegressionApproval.make(for: QARegressionApprovalScope(mode: .local, runID: "run-1", target: target, intendedChanges: changes), at: now)
    check(QARegressionApproval.validate(localApp, for: QARegressionApprovalScope(mode: .local, runID: "run-1", target: "https://prod.example.com/api/orders", intendedChanges: changes)).isApproved, "Swift local approval passes on matching run/target/changes")
    check(!QARegressionApproval.validate(nil, for: QARegressionApprovalScope(mode: .local, runID: "run-1", target: target, intendedChanges: changes)).isApproved, "Swift blocks nil approval")
    check(!QARegressionApproval.validate(localApp, for: QARegressionApprovalScope(mode: .local, runID: "run-2", target: target, intendedChanges: changes)).isApproved, "Swift blocks wrong runID")
    check(!QARegressionApproval.validate(localApp, for: QARegressionApprovalScope(mode: .local, runID: "run-1", target: "https://other.example.com", intendedChanges: changes)).isApproved, "Swift blocks wrong target")
    check(!QARegressionApproval.validate(localApp, for: QARegressionApprovalScope(mode: .local, runID: "run-1", target: target, intendedChanges: ["setup:Other"])).isApproved, "Swift blocks wrong intendedChanges")

    var unconfirmed = localApp
    unconfirmed.confirmed = false
    check(!QARegressionApproval.validate(unconfirmed, for: QARegressionApprovalScope(mode: .local, runID: "run-1", target: target, intendedChanges: changes)).isApproved, "Swift blocks confirmed == false")

    var tampered = localApp
    tampered.changesHash = String(repeating: "0", count: 64)
    check(!QARegressionApproval.validate(tampered, for: QARegressionApprovalScope(mode: .local, runID: "run-1", target: target, intendedChanges: changes)).isApproved, "Swift blocks tampered changesHash")

    let ciApp = QARegressionApproval.make(for: QARegressionApprovalScope(mode: .ci, runID: "ci-77", target: target, intendedChanges: changes), approver: "Alice", at: now)
    check(QARegressionApproval.validate(ciApp, for: QARegressionApprovalScope(mode: .ci, runID: "ci-77", target: target, intendedChanges: changes), authorizedCIApprovers: ["alice", "bob"]).isApproved, "Swift CI approval passes with authorized approver (case-insensitive)")
    check(!QARegressionApproval.validate(ciApp, for: QARegressionApprovalScope(mode: .ci, runID: "ci-77", target: target, intendedChanges: changes), authorizedCIApprovers: ["bob"]).isApproved, "Swift CI approval blocks unauthorized approver")
    check(!QARegressionApproval.validate(ciApp, for: QARegressionApprovalScope(mode: .ci, runID: "ci-77", target: target, intendedChanges: changes), authorizedCIApprovers: []).isApproved, "Swift CI approval blocks empty authorized set")
    check(!QARegressionApproval.validate(localApp, for: QARegressionApprovalScope(mode: .ci, runID: "run-1", target: target, intendedChanges: changes), authorizedCIApprovers: ["alice"]).isApproved, "Swift CI rejects local-mode approval")
}

// 6. Full QARegressionExporter.generate + write + QAVisualDiff + bundle checks
do {
    let scenario = makeWebScenario(targetKind: .production, targetURL: "https://prod.example.com/checkout")
    let finding = makeFinding()
    var draft = QARegressionDraft.make(
        finding: finding,
        run: QARunRecord(id: "run-export-1", scenarioID: scenario.id, targetID: "t1", targetKind: .production, selected: ["open>submit>verify"], startedAt: now),
        scenario: scenario,
        linkedBugID: "BUG-496",
        linkedBugPath: "docs/bugs/BUG-496.md"
    )
    draft.setup = QAExternalSetup(
        required: true,
        reason: "Seed checkout state",
        command: "node scripts/seed.mjs",
        workingDirectory: ".",
        changesProductionData: true,
        productionChangeSummary: "Seed production verification record",
        maintainer: "Project team"
    )
    draft.steps = [
        QARecordedStep(id: "s1", kind: .navigate, description: "Open checkout", value: "https://prod.example.com/checkout", changesData: .no),
        QARecordedStep(id: "s2", kind: .fill, description: "Enter API token", locator: QALocatorSpec(strategy: .testId, value: "api-token", matchCount: 1, ambiguityResolved: true), value: "", valueKind: .envVar, envVarName: "QA_API_TOKEN", secretRedacted: true, changesData: .no),
        QARecordedStep(id: "s3", kind: .click, description: "Upload avatar", locator: QALocatorSpec(strategy: .testId, value: "avatar-input", matchCount: 1, ambiguityResolved: true), value: QATestImage.fileName, valueKind: .fileUpload, changesData: .no),
        QARecordedStep(id: "s4", kind: .click, description: "Submit checkout", locator: QALocatorSpec(strategy: .role, value: "Submit", role: "button", matchCount: 1, ambiguityResolved: true), changesData: .yes)
    ]
    draft.expectation = .behavioral(QABehavioralAssertion(
        kind: .hasText,
        locator: QALocatorSpec(strategy: .testId, value: "order-status", matchCount: 1, ambiguityResolved: true),
        expectedValue: "Confirmed"
    ))
    draft.testSlug = "checkout-confirmation"
    draft.verification = QARegressionVerification(
        fingerprint: draft.fingerprint,
        outcome: .reproducedFailure(detail: "Expected Confirmed, received Draft"),
        verifiedAt: now,
        backendName: "playwright"
    )

    check(draft.requiresProductionApproval && draft.canonicalProductionChanges.count == 2, "production draft tracks both setup and browserStep changes")
    let bundle = try QARegressionExporter.generate(from: draft, requireVerified: true)
    check(bundle.specFileName == "checkout-confirmation.spec.mjs", "generates slugged spec filename")
    check(bundle.requiredEnvVars == ["QA_API_TOKEN"], "collects required env vars")
    let names = Set(bundle.files.map(\.relativePath))
    check(names == Set([
        "checkout-confirmation.spec.mjs",
        "regression-runtime.mjs",
        "playwright.config.mjs",
        "run-local.mjs",
        "qa-test-image.png",
        "README.md"
    ]), "bundle includes spec, runtime, config, local runner, test upload image, and README")

    let spec = bundle.files.first { $0.relativePath == "checkout-confirmation.spec.mjs" }?.text ?? ""
    let readme = bundle.files.first { $0.relativePath == "README.md" }?.text ?? ""
    check(spec.contains("F-001") && spec.contains("BUG-496") && spec.contains("docs/bugs/BUG-496.md"), "spec links finding and bug")
    check(spec.contains(#"requiredEnv("QA_API_TOKEN")"#), "spec reads secret from env var")
    check(spec.contains("assertProductionApproval({ target: baseURL, targetKind, intendedChanges, phase: 'setup' })"), "spec gates mutating setup with production approval")
    check(spec.contains("assertProductionApproval({ target: baseURL, targetKind, intendedChanges, phase: 'browser-write' })"), "spec gates first mutating browser step with production approval")
    check(spec.contains("runRequiredSetup("), "spec invokes non-interactive setup command")
    check(readme.contains("BUG-496") && readme.contains("Project team") && readme.contains("node run-local.mjs") && readme.contains("CI=true"), "README documents bug link, maintainer, local & CI commands")

    // Verify extracted runtime/config/runner from Part 1 match Swift QARegressionExporter byte-for-byte
    let runtimeFromSwift = bundle.files.first { $0.relativePath == "regression-runtime.mjs" }?.text ?? ""
    let configFromSwift = bundle.files.first { $0.relativePath == "playwright.config.mjs" }?.text ?? ""
    let runnerFromSwift = bundle.files.first { $0.relativePath == "run-local.mjs" }?.text ?? ""
    let extractedRuntime = try String(contentsOf: tmpRoot.appendingPathComponent("regression-runtime.mjs"), encoding: .utf8)
    let extractedConfig = try String(contentsOf: tmpRoot.appendingPathComponent("playwright.config.mjs"), encoding: .utf8)
    let extractedRunner = try String(contentsOf: tmpRoot.appendingPathComponent("run-local.mjs"), encoding: .utf8)
    check(runtimeFromSwift == extractedRuntime, "extracted regression-runtime.mjs matches Swift QARegressionExporter byte-for-byte")
    check(configFromSwift == extractedConfig, "extracted playwright.config.mjs matches Swift QARegressionExporter byte-for-byte")
    check(runnerFromSwift == extractedRunner, "extracted run-local.mjs matches Swift QARegressionExporter byte-for-byte")

    // Write bundle inside allowedRoot; reject outside allowedRoot & traversal
    let allowedRoot = tmpRoot.appendingPathComponent("export-root", isDirectory: true)
    let targetDir = allowedRoot.appendingPathComponent("tests/qa-regression/checkout", isDirectory: true)
    let specURL = try QARegressionExporter.write(bundle, to: targetDir, allowedRoot: allowedRoot)
    check(FileManager.default.fileExists(atPath: specURL.path), "writes bundle atomically inside allowedRoot")

    let outsideDir = tmpRoot.appendingPathComponent("outside-root", isDirectory: true)
    do {
        _ = try QARegressionExporter.write(bundle, to: outsideDir, allowedRoot: allowedRoot)
        check(false, "write must reject destination outside allowedRoot")
    } catch let err as QARegressionExportError {
        if case .invalidDestination = err { check(true, "write rejects destination outside allowedRoot") }
        else { check(false, "expected invalidDestination error") }
    }

    var traversalBundle = bundle
    traversalBundle.files.append(QARegressionExportFile(relativePath: "../escape.txt", data: Data("nope".utf8)))
    do {
        _ = try QARegressionExporter.write(traversalBundle, to: targetDir, allowedRoot: allowedRoot)
        check(false, "write must reject path traversal")
    } catch let err as QARegressionExportError {
        if case .invalidDestination = err { check(true, "write rejects path traversal relativePath") }
        else { check(false, "expected invalidDestination for traversal") }
    }

    // Visual bundle & QAVisualDiff
    let fixturePNG = try Data(contentsOf: repoRoot.appendingPathComponent("Tests/Fixtures/qa-regression/expected-heading.png"))
    let sz = QAVisualDiff.imageSize(of: fixturePNG)
    check(sz?.width == 320 && sz?.height == 80, "QAVisualDiff reads expected-heading.png as 320x80")
    let cropped = QAVisualDiff.cropPNG(fixturePNG, x: 0, y: 0, width: 140, height: 80)!
    let dimRes = QAVisualDiff.compare(actualPNG: cropped, referencePNG: fixturePNG, tolerance: QAVisualTolerance(maxDiffPixelRatio: 0.02, threshold: 0.2))
    check(!dimRes.matched && dimRes.diffRatio == 1.0 && dimRes.actualWidth == 140 && dimRes.referenceWidth == 320, "QAVisualDiff detects dimension mismatch cleanly")

    let selfRes = QAVisualDiff.compare(actualPNG: fixturePNG, referencePNG: fixturePNG, tolerance: QAVisualTolerance(maxDiffPixelRatio: 0.0, maxDiffPixels: 0, threshold: 0.0))
    check(selfRes.matched && selfRes.diffPixels == 0, "QAVisualDiff matches identical PNG at zero tolerance")

    var visualDraft = QARegressionDraft.make(
        finding: makeFinding(),
        run: QARunRecord(id: "run-vis-1", scenarioID: scenario.id, targetID: "t1", targetKind: .local, selected: ["open>submit>verify"], startedAt: now),
        scenario: makeWebScenario(targetURL: "http://127.0.0.1:4123/visual")
    )
    visualDraft.steps = [QARecordedStep(id: "v1", kind: .navigate, value: "http://127.0.0.1:4123/visual")]
    visualDraft.expectation = .visual(QAVisualExpectation(
        referenceFileName: "reference.png",
        referenceImagePNG: fixturePNG,
        approved: true,
        approvedAt: now,
        region: .element(QALocatorSpec(strategy: .testId, value: "heading-banner", matchCount: 1, ambiguityResolved: true)),
        rendering: QARenderingSettings(),
        tolerance: QAVisualTolerance(maxDiffPixelRatio: 0.02, threshold: 0.2)
    ))
    visualDraft.verification = QARegressionVerification(
        fingerprint: visualDraft.fingerprint,
        outcome: .reproducedFailure(detail: "Clipped banner"),
        verifiedAt: now,
        backendName: "playwright"
    )
    let visBundle = try QARegressionExporter.generate(from: visualDraft, requireVerified: true)
    let exportedRef = visBundle.files.first { $0.relativePath == "reference.png" }?.data
    check(exportedRef != nil && QAVisualDiff.compare(actualPNG: exportedRef!, referencePNG: fixturePNG, tolerance: QAVisualTolerance(maxDiffPixelRatio: 0, maxDiffPixels: 0, threshold: 0)).matched, "visual bundle writes pixel-identical normalized reference.png")
}

// 7. Emit Swift<->Node parity vectors for Node verification
do {
    struct ParityCase: Encodable {
        var rawTarget: String
        var intendedChanges: [String]
        var normalizedTarget: String
        var changesHash: String
    }
    let inputs: [(String, [String])] = [
        ("HTTPS://Prod.Example.COM/app///#frag", ["setup:Seed record", "browserStep:Step 2: Click save"]),
        ("https://user:pass@App.Example.com:8443/v1/items?sort=asc", ["  browserStep:Submit  "]),
        ("http://127.0.0.1:4123/prod-setup", ["setup:Seed production verification record", "browserStep:Step 2: Submit production change"]),
        ("https://Example.COM/", [])
    ]
    let cases = inputs.map { raw, changes in
        ParityCase(
            rawTarget: raw,
            intendedChanges: changes,
            normalizedTarget: QARegressionApproval.normalizeTarget(raw),
            changesHash: QARegressionApproval.changesHash(target: raw, intendedChanges: changes)
        )
    }
    let data = try JSONEncoder().encode(cases)
    try data.write(to: tmpRoot.appendingPathComponent("parity-vectors.json"))
    check(true, "emitted Swift parity vectors for Node cross-check")
}

print("Swift domain checks passed: \(passed)")
EOF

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
  "$TMP_DIR/main.swift"

"$TMP_DIR/swift-domain-tests" "$TMP_DIR" "$REPO_ROOT"

# --- Cross-check Swift<->Node normalizeTarget & changesHash byte-for-byte parity
node - "$TMP_DIR" <<'EOF'
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';

const tmpDir = process.argv[2];
const { normalizeTarget, computeChangesHash } = await import(path.join(tmpDir, 'regression-runtime.mjs'));
const vectors = JSON.parse(fs.readFileSync(path.join(tmpDir, 'parity-vectors.json'), 'utf8'));

for (const v of vectors) {
  assert.equal(normalizeTarget(v.rawTarget), v.normalizedTarget, `normalizeTarget mismatch for ${v.rawTarget}`);
  assert.equal(computeChangesHash(v.rawTarget, v.intendedChanges), v.changesHash, `changesHash mismatch for ${v.rawTarget}`);
}
console.log(`ok   [parity] Swift<->Node normalizeTarget and changesHash matched across ${vectors.length} vectors`);
EOF
