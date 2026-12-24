import Foundation

// The Playwright config and the interactive local runner (`run-local.mjs`), which asks for production approval in the terminal.

extension QARegressionExporter {
    // MARK: - Playwright Config (playwright.config.mjs)

    static func renderConfig() -> String {
        """
        import { defineConfig } from '@playwright/test';

        export default defineConfig({
          testDir: '.',
          testMatch: /.*\\.spec\\.mjs$/,
          retries: 0,
          reporter: [['list']],
          use: {
            browserName: 'chromium',
            headless: true,
          },
        });
        """
    }

    // MARK: - Interactive Local Runner (run-local.mjs)

    static func renderLocalRunner(draft: QARegressionDraft, cleanTargetURL: String) -> String {
        let changes = draft.canonicalProductionChanges
        let changesLiteral: String
        if changes.isEmpty {
            changesLiteral = "[]"
        } else {
            let items = changes.map { "  \(jsString($0))," }.joined(separator: "\n")
            changesLiteral = "[\n\(items)\n]"
        }

        let header = """
        #!/usr/bin/env node
        import crypto from 'node:crypto';
        import { spawnSync } from 'node:child_process';
        import fs from 'node:fs';
        import os from 'node:os';
        import path from 'node:path';
        import readline from 'node:readline';
        import { fileURLToPath } from 'node:url';
        import { computeChangesHash, normalizeTarget } from './\(runtimeFileName)';

        const __dirname = path.dirname(fileURLToPath(import.meta.url));
        const configPath = path.join(__dirname, \(jsString(configFileName)));

        const defaultBaseURL = \(jsString(cleanTargetURL));
        const defaultTargetKind = \(jsString(draft.targetKind.rawValue));
        const intendedChanges = \(changesLiteral);

        const baseURL = process.env.QA_BASE_URL || defaultBaseURL;
        const targetKind = (process.env.QA_TARGET_ENV || defaultTargetKind).toLowerCase();
        const extraArgs = process.argv.slice(2);
        """

        return [header, localRunnerProcess, localRunnerMain].joined(separator: "\n\n")
    }

    private static let localRunnerProcess = """
        function runPlaywright(extraEnv) {
          const result = spawnSync(
            'npx',
            ['playwright', 'test', `--config=${configPath}`, ...extraArgs],
            {
              cwd: process.cwd(),
              stdio: 'inherit',
              env: {
                ...process.env,
                QA_BASE_URL: baseURL,
                QA_TARGET_ENV: targetKind,
                ...extraEnv,
              },
            }
          );
          if (result.error) {
            console.error(`Failed to launch Playwright: ${result.error.message}`);
            return 1;
          }
          return result.status ?? 1;
        }

        function askLine(promptText) {
          return new Promise((resolve) => {
            const rl = readline.createInterface({
              input: process.stdin,
              output: process.stdout,
            });
            rl.question(promptText, (answer) => {
              rl.close();
              resolve(answer);
            });
          });
        }
        """

    private static let localRunnerMain = """
        async function main() {
          if (targetKind !== 'production' || intendedChanges.length === 0) {
            process.exit(runPlaywright({}));
          }

          const normalizedTarget = normalizeTarget(baseURL);
          const runId = `local-${Date.now()}-${crypto.randomBytes(4).toString('hex')}`;
          const changesHash = computeChangesHash(normalizedTarget, intendedChanges);
          const shortHash = changesHash.slice(0, 8);
          const requiredConfirmation = `APPROVE ${shortHash}`;

          console.log('');
          console.log('=== Production Change Approval Required ===');
          console.log(`Run ID:            ${runId}`);
          console.log(`Production Target: ${normalizedTarget}`);
          console.log(`Changes Hash:      ${changesHash}`);
          console.log('Intended Changes:');
          intendedChanges.forEach((change, index) => {
            console.log(`  ${index + 1}. ${change}`);
          });
          console.log('');

          if (!process.stdin.isTTY) {
            console.error(
              '[QA_PRODUCTION_APPROVAL_BLOCKED] Local production runs with data-changing actions require interactive terminal confirmation.'
            );
            process.exit(2);
          }

          const answer = (await askLine(`Type "${requiredConfirmation}" to approve this single run: `)).trim();
          if (answer !== requiredConfirmation) {
            console.error('Production run cancelled before executing setup or browser actions.');
            process.exit(1);
          }

          const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'qa-approval-'));
          const approvalFile = path.join(tmpDir, 'approval.json');
          const approvalRecord = {
            mode: 'local',
            runId,
            target: normalizedTarget,
            intendedChanges,
            changesHash,
            confirmed: true,
            approvedAt: new Date().toISOString(),
          };

          let exitCode = 1;
          try {
            fs.writeFileSync(approvalFile, JSON.stringify(approvalRecord, null, 2), { mode: 0o600 });
            exitCode = runPlaywright({
              QA_RUN_ID: runId,
              QA_APPROVAL_FILE: approvalFile,
            });
          } finally {
            fs.rmSync(tmpDir, { recursive: true, force: true });
          }

          process.exit(exitCode);
        }

        main().catch((error) => {
          console.error(error);
          process.exit(1);
        });
        """
}
