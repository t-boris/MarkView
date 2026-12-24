// Checks UI Studio's Node preload (MarkView/Resources/Editor/js/markview-ui-studio-node.cjs) the way a
// development server runs it: every scenario is a separate node process started with NODE_OPTIONS=--require and
// MARKVIEW_STUDIO_CLOCK, while this driver keeps the real clock. The test clock and locale belong to request handlers
// only, so most scenarios serve requests (often to themselves) and compare what a handler sees with what code outside
// any request sees. Run with tools/tests/ui-studio-node-tests.sh.
//   node tools/tests/ui-studio-node.test.js <preload.cjs> <temporary folder>
// The driver only orders the checks: ui-studio-node.harness.js (clock, processes, clients),
// ui-studio-node.scenarios.js (what the node processes run), ui-studio-node.clock-checks.js and
// ui-studio-node.server-checks.js.
'use strict';
const { preload, failureCount } = require('./ui-studio-node.harness.js');
const {
  checkActive, checkInactive, checkLive, checkWorker, checkFork, checkDevEndpoints
} = require('./ui-studio-node.clock-checks.js');
const { checkConvert, checkServer, checkSecure } = require('./ui-studio-node.server-checks.js');

async function main() {
  checkActive();
  checkInactive();
  checkDevEndpoints();
  await checkLive();
  checkWorker();
  checkConvert(require(preload).convertSetCookie);
  await checkServer();
  await checkSecure();
  await checkFork();
  const failures = failureCount();
  console.log(failures === 0 ? 'All UI Studio Node checks passed.' : failures + ' UI Studio Node check(s) failed.');
  process.exit(failures === 0 ? 0 : 1);
}

main().catch(function (error) {
  console.log('FAIL the test driver stopped: ' + (error && error.stack || error));
  process.exit(1);
});
