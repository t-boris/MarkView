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
