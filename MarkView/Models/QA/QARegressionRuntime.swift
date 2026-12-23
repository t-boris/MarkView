import Foundation

// The standalone runtime exported next to every test (`regression-runtime.mjs`): environment, production approval and setup here,
// PNG decoding and comparison in QARegressionRuntime+PNG.swift. The pieces are joined with one blank line. The export tests read
// these literals straight from the source files.

enum QARegressionRuntime {
    static var source: String {
        [approvalSource, setupSource, pngDecodingSource, visualComparisonSource].joined(separator: "\n\n")
    }

    private static let approvalSource = #"""
import crypto from 'node:crypto';
import { spawnSync } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import zlib from 'node:zlib';

const validatedApprovals = new Map();

export function requiredEnv(name) {
  const value = process.env[name];
  if (typeof value !== 'string' || value.length === 0) {
    throw new Error(
      `[QA_MISSING_ENV] Required environment variable "${name}" is not set. Supply it via your shell or CI secrets before running this test.`
    );
  }
  return value;
}

export function normalizeTarget(raw) {
  const trimmed = String(raw || '').trim();
  if (!trimmed) return '';
  try {
    const parsed = new URL(trimmed);
    if (!parsed.hostname) return trimmed.toLowerCase();
    parsed.username = '';
    parsed.password = '';
    parsed.hash = '';
    let text = parsed.toString();
    while (text.endsWith('/') && text.length > 1) {
      text = text.slice(0, -1);
    }
    return text;
  } catch {
    return trimmed.toLowerCase();
  }
}

export function computeChangesHash(target, intendedChanges) {
  const normalizedTarget = normalizeTarget(target);
  const cleanedChanges = Array.isArray(intendedChanges)
    ? intendedChanges.map((entry) => String(entry).trim())
    : [];
  const payload = [normalizedTarget, ...cleanedChanges].join('\n');
  return crypto.createHash('sha256').update(payload, 'utf8').digest('hex');
}

function readApprovalPayload(isCI) {
  const sources = isCI
    ? [
        { type: 'file', env: 'QA_CI_APPROVAL_FILE' },
        { type: 'json', env: 'QA_CI_APPROVAL_JSON' },
        { type: 'file', env: 'QA_APPROVAL_FILE' },
        { type: 'json', env: 'QA_APPROVAL_JSON' },
      ]
    : [
        { type: 'file', env: 'QA_APPROVAL_FILE' },
        { type: 'json', env: 'QA_APPROVAL_JSON' },
        { type: 'file', env: 'QA_LOCAL_APPROVAL_FILE' },
        { type: 'json', env: 'QA_LOCAL_APPROVAL_JSON' },
      ];

  for (const source of sources) {
    const raw = process.env[source.env];
    if (typeof raw !== 'string' || raw.trim().length === 0) continue;
    if (source.type === 'file') {
      const filePath = raw.trim();
      let content;
      try {
        content = fs.readFileSync(filePath, 'utf8');
      } catch (error) {
        return { error: `Could not read approval file from ${source.env} ("${filePath}"): ${error.message}` };
      }
      try {
        const parsed = JSON.parse(content);
        if (!parsed || typeof parsed !== 'object' || Array.isArray(parsed)) {
          return { error: `Approval file from ${source.env} must contain a JSON object.` };
        }
        return { approval: parsed };
      } catch (error) {
        return { error: `Approval file from ${source.env} contains invalid JSON: ${error.message}` };
      }
    } else {
      try {
        const parsed = JSON.parse(raw);
        if (!parsed || typeof parsed !== 'object' || Array.isArray(parsed)) {
          return { error: `Approval payload in ${source.env} must be a JSON object.` };
        }
        return { approval: parsed };
      } catch (error) {
        return { error: `Approval payload in ${source.env} contains invalid JSON: ${error.message}` };
      }
    }
  }
  return { error: 'No per-run production approval was supplied.' };
}

function sameStringArray(actual, expected) {
  if (!Array.isArray(actual) || actual.length !== expected.length) return false;
  for (let i = 0; i < expected.length; i += 1) {
    if (String(actual[i]).trim() !== expected[i]) return false;
  }
  return true;
}

export function assertProductionApproval({ target, targetKind, intendedChanges, phase = 'production-write' }) {
  if (String(targetKind || '').toLowerCase() !== 'production') {
    return null;
  }
  if (!Array.isArray(intendedChanges) || intendedChanges.length === 0) {
    return null;
  }

  const normalizedTarget = normalizeTarget(target);
  const cleanedChanges = intendedChanges.map((entry) => String(entry).trim());
  const expectedHash = computeChangesHash(normalizedTarget, cleanedChanges);

  const isCI =
    process.env.CI === 'true' ||
    process.env.GITHUB_ACTIONS === 'true' ||
    String(process.env.QA_APPROVAL_MODE || '').toLowerCase() === 'ci';
  const expectedMode = isCI ? 'ci' : 'local';

  const currentRunId = isCI
    ? String(
        process.env.QA_CI_RUN_ID ||
          (process.env.GITHUB_RUN_ID
            ? [process.env.GITHUB_RUN_ID, process.env.GITHUB_RUN_ATTEMPT || '1', process.env.GITHUB_JOB || 'job'].join('-')
            : '')
      ).trim()
    : String(process.env.QA_RUN_ID || '').trim();

  const block = (reason) => {
    throw new Error(
      `[QA_PRODUCTION_APPROVAL_BLOCKED] Stopped before ${phase} on production target "${normalizedTarget}": ${reason}`
    );
  };

  if (!currentRunId) {
    if (isCI) {
      block('Missing current CI run ID (set QA_CI_RUN_ID or GITHUB_RUN_ID).');
    } else {
      block('Missing current local run ID (set QA_RUN_ID or invoke via "node run-local.mjs").');
    }
  }

  const cacheKey = `${expectedMode}\n${currentRunId}\n${normalizedTarget}\n${expectedHash}`;
  if (validatedApprovals.has(cacheKey)) {
    return validatedApprovals.get(cacheKey);
  }

  const loaded = readApprovalPayload(isCI);
  if (loaded.error) {
    block(loaded.error);
  }
  const approval = loaded.approval;

  if (approval.mode !== expectedMode) {
    block(`Approval mode "${approval.mode || 'missing'}" does not match required mode "${expectedMode}".`);
  }
  if (approval.confirmed !== true) {
    block('Production changes were not explicitly confirmed (confirmed must be true).');
  }

  const approvalRunId =
    typeof approval.runId === 'string'
      ? approval.runId.trim()
      : typeof approval.runID === 'string'
        ? approval.runID.trim()
        : '';
  if (!approvalRunId || approvalRunId !== currentRunId) {
    block(`Approval belongs to run "${approvalRunId || 'none'}", not current run "${currentRunId}".`);
  }

  const approvalTarget = typeof approval.target === 'string' ? normalizeTarget(approval.target) : '';
  if (!approvalTarget || approvalTarget !== normalizedTarget) {
    block(`Approval targets "${approvalTarget || 'none'}", not "${normalizedTarget}".`);
  }

  if (!sameStringArray(approval.intendedChanges, cleanedChanges) || approval.changesHash !== expectedHash) {
    block('Approval intended changes or changesHash do not match this run\'s intended production changes.');
  }

  if (isCI) {
    const approver = typeof approval.approver === 'string' ? approval.approver.trim() : '';
    if (!approver) {
      block('CI production approval requires a non-empty approver identity.');
    }
    const authorized = String(process.env.QA_AUTHORIZED_APPROVERS || '')
      .split(',')
      .map((entry) => entry.trim().toLowerCase())
      .filter((entry) => entry.length > 0);
    if (authorized.length === 0) {
      block('QA_AUTHORIZED_APPROVERS must list at least one authorized CI approver.');
    }
    if (!authorized.includes(approver.toLowerCase())) {
      block(`Approver "${approver}" is not authorized in QA_AUTHORIZED_APPROVERS.`);
    }

    const hmacKey = process.env.QA_APPROVAL_HMAC_KEY;
    if (typeof hmacKey === 'string' && hmacKey.length > 0) {
      const providedSignature = typeof approval.signature === 'string' ? approval.signature.trim().toLowerCase() : '';
      if (!providedSignature) {
        block('CI production approval signature is required when QA_APPROVAL_HMAC_KEY is set.');
      }
      const sigPayload = `${approval.mode}\n${approvalRunId}\n${approvalTarget}\n${approval.changesHash}\n${approval.approver}\n${approval.approvedAt || ''}`;
      const expectedSignature = crypto
        .createHmac('sha256', hmacKey)
        .update(sigPayload, 'utf8')
        .digest('hex')
        .toLowerCase();
      const providedBuf = Buffer.from(providedSignature, 'utf8');
      const expectedBuf = Buffer.from(expectedSignature, 'utf8');
      if (providedBuf.length !== expectedBuf.length || !crypto.timingSafeEqual(providedBuf, expectedBuf)) {
        block('CI production approval HMAC signature is invalid.');
      }
    }
  }

  validatedApprovals.set(cacheKey, approval);
  return approval;
}
"""#

    private static let setupSource = #"""
export function runRequiredSetup({ command, workingDirectory = '.', maintainer = 'Project team', baseURL = '' }) {
  const trimmedCommand = String(command || '').trim();
  const owner = String(maintainer || 'Project team').trim() || 'Project team';
  if (!trimmedCommand) {
    throw new Error(
      `[QA_SETUP_FAILED] Required setup command is empty; stopped before the first recorded browser action. Maintained by: ${owner}.`
    );
  }

  const cwd =
    workingDirectory && workingDirectory !== '.'
      ? path.resolve(process.cwd(), workingDirectory)
      : process.cwd();

  const env = { ...process.env };
  if (baseURL) {
    env.QA_BASE_URL = baseURL;
  }

  const result = spawnSync('/bin/sh', ['-lc', trimmedCommand], {
    cwd,
    stdio: ['ignore', 'pipe', 'pipe'],
    encoding: 'utf8',
    env,
    timeout: 120_000,
  });

  if (result.error) {
    const detail = result.error.code === 'ETIMEDOUT' ? 'timed out after 120s' : result.error.message;
    throw new Error(
      `[QA_SETUP_FAILED] Required setup command failed before the first recorded browser action (${detail}). Maintained by: ${owner}.`
    );
  }

  if (result.status !== 0) {
    const combined = [result.stderr, result.stdout]
      .filter((part) => typeof part === 'string' && part.trim().length > 0)
      .join('\n')
      .trim();
    const excerpt = combined.length > 800 ? `${combined.slice(0, 800)}...` : combined;
    const statusLabel = result.status !== null ? `exit code ${result.status}` : `signal ${result.signal || 'unknown'}`;
    const outputSuffix = excerpt ? ` Output: ${excerpt}` : '';
    throw new Error(
      `[QA_SETUP_FAILED] Required setup command failed (${statusLabel}) before the first recorded browser action. Maintained by: ${owner}.${outputSuffix}`
    );
  }

  return {
    status: result.status,
    stdout: result.stdout || '',
    stderr: result.stderr || '',
  };
}
"""#
}
