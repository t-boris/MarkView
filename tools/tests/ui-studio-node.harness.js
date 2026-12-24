// What UI Studio's Node preload checks share (tools/tests/ui-studio-node.test.js): the paths given to the driver,
// the check counter, the test clock file, the environment of a scenario process, the processes themselves and the
// HTTP clients.
'use strict';
const fs = require('fs');
const path = require('path');
const http = require('http');
const https = require('https');
const http2 = require('http2');
const readline = require('readline');
const { spawn, spawnSync } = require('child_process');

const preload = path.resolve(process.argv[2]);
const work = path.resolve(process.argv[3]);
// A second copy under a folder with a space: NODE_OPTIONS must quote it, and loading both copies must be harmless.
const copyDir = path.join(work, 'Mark View');
fs.mkdirSync(copyDir, { recursive: true });
const copy = path.join(copyDir, path.basename(preload));
fs.copyFileSync(preload, copy);
// The preload requires its cookie module from its own folder.
const cookieModule = 'markview-ui-studio-node-cookies.cjs';
fs.copyFileSync(path.join(path.dirname(preload), cookieModule), path.join(copyDir, cookieModule));
const clock = path.join(work, 'clock.json');
const childScript = path.join(work, 'child.js');

const DAY = 86400000;
const TEST_TIME = Date.UTC(2024, 1, 29, 12); // a leap day, in another year than the real clock
const SLACK = 50;
const REAL_NUMBER = '1,234.5'; // the scenario processes run with LC_ALL=en_US.UTF-8
const TEST_NUMBER = '1.234,5'; // de-DE

const scenariosPath = path.join(__dirname, 'ui-studio-node.scenarios.js');

let failures = 0;
function check(name, ok, detail) {
  if (ok) {
    console.log('ok   ' + name);
  } else {
    failures++;
    console.log('FAIL ' + name + (detail === undefined ? '' : ' got ' + JSON.stringify(detail)));
  }
}

let anchor = 0;
function writeClock(config) {
  fs.writeFileSync(clock, typeof config === 'string' ? config : JSON.stringify(config));
}
function startClock(config) {
  anchor = Date.now();
  writeClock(Object.assign({ testTime: TEST_TIME, anchor: anchor }, config));
}
// Rewrites the clock of a running process: the test time now continues from the configuration's own anchor.
function moveClock(config) {
  anchor = config.anchor;
  writeClock(config);
}
function currentAnchor() { return anchor; }
// The test clock of a request handled between the real times t0 and t1.
function testRange(t0, t1, testTime) {
  const start = testTime === undefined ? TEST_TIME : testTime;
  return [start + (t0 - anchor) - SLACK, start + (t1 - anchor) + SLACK];
}
function realRange(t0, t1) {
  return [t0 - SLACK, t1 + SLACK];
}
function within(value, range) {
  return typeof value === 'number' && value >= range[0] && value <= range[1];
}

// The scenario processes run in a server's surroundings: another time zone than the scenario's and a known locale.
function baseEnv(extra) {
  const env = Object.assign({}, process.env);
  delete env.NODE_OPTIONS;
  delete env.MARKVIEW_STUDIO_CLOCK;
  delete env.MARKVIEW_STUDIO_ORIGINAL_TZ;
  env.TZ = 'Asia/Tokyo';
  env.LC_ALL = 'en_US.UTF-8';
  env.LANG = 'en_US.UTF-8';
  env.TEST_PRELOAD = preload;
  env.TEST_COPY = copy;
  env.TEST_CHILD = childScript;
  return Object.assign(env, extra);
}
function studioEnv(preloadPath, extra) {
  return baseEnv(Object.assign({ NODE_OPTIONS: '--require "' + preloadPath + '"', MARKVIEW_STUDIO_CLOCK: clock }, extra));
}

// The code a scenario process runs: one exported function of ui-studio-node.scenarios.js.
function scenarioCode(scenario) {
  return 'require(' + JSON.stringify(scenariosPath) + ').' + scenario.name + '()';
}

function runSync(scenario, env) {
  const result = spawnSync(process.execPath, ['-e', scenarioCode(scenario)], { env: env, encoding: 'utf8', timeout: 20000 });
  const lines = String(result.stdout || '').trim().split('\n');
  try {
    return JSON.parse(lines[lines.length - 1]);
  } catch (error) {
    return { error: String(result.stdout) + String(result.stderr) };
  }
}

// Resolves with the first line that passes `test`, already received or still to come, or with null after the timeout.
function waitForLine(received, test, timeoutMs) {
  const found = received.lines.find(test);
  if (found) return Promise.resolve(found);
  return new Promise(function (resolve) {
    const waiter = { test: test, done: null };
    const timer = setTimeout(function () { finish(null); }, timeoutMs);
    function finish(line) {
      clearTimeout(timer);
      received.waiters.splice(received.waiters.indexOf(waiter), 1);
      resolve(line);
    }
    waiter.done = finish;
    received.waiters.push(waiter);
  });
}

function receiveLine(received, text) {
  let line;
  // Output that is not JSON (a warning a server prints) is not a scenario line.
  try { line = JSON.parse(text); } catch (error) { return; }
  line.receivedAt = Date.now();
  received.lines.push(line);
  received.waiters.slice().forEach(function (waiter) { if (waiter.test(line)) waiter.done(line); });
}

// A long-running scenario process: its JSON lines are collected and awaited.
function runLive(scenario, env) {
  const child = spawn(process.execPath, ['-e', scenarioCode(scenario)], { env: env, stdio: ['ignore', 'pipe', 'pipe'] });
  const received = { lines: [], waiters: [] };
  let stderr = '';
  child.stderr.on('data', function (chunk) { stderr += chunk; });
  readline.createInterface({ input: child.stdout }).on('line', function (text) { receiveLine(received, text); });
  return {
    lines: received.lines,
    stderr: function () { return stderr; },
    waitFor: function (test, timeoutMs) { return waitForLine(received, test, timeoutMs); },
    stop: function () { child.kill('SIGKILL'); }
  };
}

function sleep(ms) { return new Promise(function (resolve) { setTimeout(resolve, ms); }); }

// The body as JSON, or null for a body that is not JSON (the plain "ok" of the cookie server); the checks that need
// the JSON fail on null.
function parseBody(body) {
  try {
    return JSON.parse(body);
  } catch (error) {
    return null;
  }
}

function collectBody(response, resolve) {
  let body = '';
  response.setEncoding('utf8');
  response.on('data', function (chunk) { body += chunk; });
  response.on('end', function () {
    resolve({ cookies: response.headers['set-cookie'] || [], test: response.headers['x-test'], json: parseBody(body) });
  });
}

function get(port, route) {
  return new Promise(function (resolve) {
    http.get({ host: '127.0.0.1', port: port, path: route }, function (response) { collectBody(response, resolve); })
      .on('error', function (error) { resolve({ cookies: [], error: String(error) }); });
  });
}

// Whether every Set-Cookie with an Expires attribute expires one day after the real now.
function expiresTomorrow(cookies) {
  const expiring = cookies.filter(function (cookie) { return /expires=/i.test(cookie); });
  const realExpiry = Date.now() + DAY;
  return expiring.length > 0 && expiring.every(function (cookie) {
    return Math.abs(Date.parse(/expires=([^;]*)/i.exec(cookie)[1]) - realExpiry) < 5000;
  });
}

function getSecure(port) {
  return new Promise(function (resolve) {
    https.get({ host: '127.0.0.1', port: port, rejectUnauthorized: false }, function (response) { collectBody(response, resolve); })
      .on('error', function (error) { resolve({ cookies: [], error: String(error) }); });
  });
}

function getHttp2(port) {
  return new Promise(function (resolve) {
    const session = http2.connect('https://127.0.0.1:' + port, { rejectUnauthorized: false });
    session.on('error', function (error) { resolve({ cookies: [], error: String(error) }); });
    const request = session.request({ ':path': '/' });
    let cookies = [];
    let body = '';
    request.on('response', function (headers) { cookies = headers['set-cookie'] || []; });
    request.setEncoding('utf8');
    request.on('data', function (chunk) { body += chunk; });
    request.on('end', function () {
      session.close();
      resolve({ cookies: cookies, json: parseBody(body) });
    });
    request.end();
  });
}

// Whether every property named in `expected` has that very value in `actual`.
function hasValues(actual, expected) {
  return Object.keys(expected).every(function (key) { return actual[key] === expected[key]; });
}

function failureCount() { return failures; }

module.exports = {
  preload, work, clock, childScript, DAY, TEST_TIME, REAL_NUMBER, TEST_NUMBER,
  check, failureCount, writeClock, startClock, moveClock, currentAnchor, testRange, realRange, within, hasValues,
  baseEnv, studioEnv, runSync, runLive, sleep, get, getSecure, getHttp2, expiresTomorrow
};
