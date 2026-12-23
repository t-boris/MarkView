// Sections 3 and 4: local and CI approval of a production run.
import assert from 'node:assert/strict';
import crypto from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import {
  tmpDir,
  check,
  withEnv,
  assertProductionApproval,
  computeChangesHash,
  normalizeTarget,
} from './node-test-kit.mjs';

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
