// The exported runtime under test and what each Node check of it is written with.
import path from 'node:path';

export const tmpDir = process.argv[2];
export const repoRoot = process.argv[3];

const runtime = await import(path.join(tmpDir, 'regression-runtime.mjs'));
export const {
  assertProductionApproval,
  comparePNGs,
  computeChangesHash,
  decodePNG,
  normalizeTarget,
  requiredEnv,
  runRequiredSetup,
} = runtime;

export let passed = 0;
export function check(name, fn) {
  try {
    fn();
    console.log(`ok   [node] ${name}`);
    passed += 1;
  } catch (error) {
    console.error(`FAIL [node] ${name}: ${error?.stack || error}`);
    process.exit(1);
  }
}

export function withEnv(overrides, fn) {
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
