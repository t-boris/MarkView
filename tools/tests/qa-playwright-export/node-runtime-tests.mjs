import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { spawnSync } from 'node:child_process';
import {
  tmpDir,
  repoRoot,
  check,
  withEnv,
  passed,
  comparePNGs,
  computeChangesHash,
  decodePNG,
  normalizeTarget,
  requiredEnv,
  runRequiredSetup,
} from './node-test-kit.mjs';
import { encodePNG, solidRGBA } from './png-encoder.mjs';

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

await import('./approval-tests.mjs');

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
  const ref = solidRGBA({ width: 10, height: 10 }, [100, 100, 100, 255]); // 100 pixels
  const same = solidRGBA({ width: 10, height: 10 }, [100, 100, 100, 255]);
  const resSame = comparePNGs(same, ref, { maxDiffPixelRatio: 0, maxDiffPixels: 0, threshold: 0 });
  assert.equal(resSame.matched, true);
  assert.equal(resSame.diffPixels, 0);

  // Dimension mismatch
  const smaller = solidRGBA({ width: 8, height: 10 }, [100, 100, 100, 255]);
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
