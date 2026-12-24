// The scenarios of UI Studio's Node preload checks (tools/tests/ui-studio-node.test.js). Each exported function runs
// in its own node process, which requires this module with the preload already active; nothing here may depend on the
// driver.
'use strict';

function formatNow() {
  return { now: Date.now(), number: (1234.5).toLocaleString() };
}

function collectDates(out) {
  const fs = require('fs');
    out.now = Date.now();
    out.newDate = new Date().getTime();
    out.year = new Date().getFullYear();
    out.dateCall = Date();
    out.dateCallType = typeof Date('ignored');
    out.epoch = new Date(0).toISOString();
    out.parts = new Date(2020, 0, 1, 8).getHours() + '/' + new Date(2020, 0, 1).getFullYear();
    out.isoString = new Date('2020-01-01T00:00:00Z').getTime();
    out.utc = Date.UTC(2020, 0, 1);
    out.parse = Date.parse('2020-01-01T00:00:00Z');
    out.instance = new Date() instanceof Date;
    out.tag = Object.prototype.toString.call(new Date());
    out.ctor = new Date().constructor === Date;
    out.shape = Date.name + '/' + Date.length + '/' + (Object.getPrototypeOf(new Date()) === Date.prototype);
    out.nodeDate = fs.statSync(process.execPath).mtime instanceof Date;
    class Later extends Date {}
    const later = new Later();
    out.subclass = later instanceof Later && later instanceof Date && Math.abs(later.getTime() - Date.now()) < 5000;
    out.performance = performance.timeOrigin + performance.now();
}

function collectZoneAndLocale(out) {
    out.tz = process.env.TZ;
    out.hours = new Date(Date.UTC(2026, 0, 15, 12)).getHours();
    out.intlZone = Intl.DateTimeFormat().resolvedOptions().timeZone;
    out.number = (1234.5).toLocaleString();
    out.numberExplicit = (1234.5).toLocaleString('en-US');
    out.numberFormat = new Intl.NumberFormat().format(1234.5) + ' ' + Intl.NumberFormat().format(1234.5);
    out.numberFormatExplicit = new Intl.NumberFormat('en-US').format(1234.5);
    out.intlLocale = Intl.DateTimeFormat().resolvedOptions().locale;
    out.intlLocaleExplicit = new Intl.DateTimeFormat('en-US').resolvedOptions().locale;
    out.dateLocale = new Date(Date.UTC(2026, 0, 15, 12)).toLocaleDateString();
    out.dateLocaleExplicit = new Date(Date.UTC(2026, 0, 15, 12)).toLocaleDateString('en-US');
    out.timeLocale = new Date(Date.UTC(2026, 0, 15, 12)).toLocaleTimeString();
}

function collectIntlServices(out) {
    out.compare = 'ä'.localeCompare('z') + '/' + 'ä'.localeCompare('z', 'sv');
    // ICU resolves some services to the language alone ("de"): compare with an explicit de-DE.
    out.collator = new Intl.Collator().resolvedOptions().locale === new Intl.Collator('de-DE').resolvedOptions().locale;
    out.list = new Intl.ListFormat().format(['a', 'b']);
    out.relative = new Intl.RelativeTimeFormat().format(1, 'day');
    out.plural = new Intl.PluralRules().resolvedOptions().locale === new Intl.PluralRules('de-DE').resolvedOptions().locale &&
      new Intl.PluralRules().resolvedOptions().locale !== new Intl.PluralRules('en-US').resolvedOptions().locale;
    out.intlShape = (new Intl.NumberFormat() instanceof Intl.NumberFormat) + '/' + Intl.NumberFormat.name + '/' +
      Intl.NumberFormat.supportedLocalesOf(['de-DE']).length;
    out.navigator = typeof navigator === 'undefined' ? null : navigator.language + ',' + navigator.languages.join(',');
}

// Everything the preload can change, as the calling code sees it.
function collect() {
  const out = {};
  collectDates(out);
  collectZoneAndLocale(out);
  collectIntlServices(out);
  return out;
}

// A second copy under another path, as a child process may load it through both NODE_OPTIONS and execArgv.
function requireSecondCopy(inside) {
  const first = require(process.env.TEST_PRELOAD);
  const second = require(process.env.TEST_COPY);
  inside.sameApi = first === second && typeof second.convertSetCookie === 'function';
  inside.nowAfterSecond = Date.now();
}

// A streamed response large enough to wait for the socket to drain: later reads run from its callbacks.
function streamResponse(inside, res) {
  const { Readable } = require('stream');
  inside.streamed = [];
  let chunks = 0;
  const big = 'x'.repeat(65536);
  new Readable({
    read: function () {
      inside.streamed.push(Date.now());
      this.push(chunks++ < 64 ? big : null);
    }
  }).pipe(res);
}

function formatNowLater(delayMs) {
  return new Promise(function (resolve) {
    setTimeout(function () { resolve(formatNow()); }, delayMs);
  });
}

async function answerActiveRequest(result, res) {
  const inside = collect();
  result.inside = inside;
  await new Promise(function (resolve) { setTimeout(resolve, 60); });
  inside.afterAwait = formatNow();
  inside.inTimeout = await formatNowLater(5);
  requireSecondCopy(inside);
  streamResponse(inside, res);
}

function requestSelfOnce(server, finished) {
  const http = require('http');
  http.get({ host: '127.0.0.1', port: server.address().port }, function (response) {
    response.resume();
    response.on('end', finished);
  });
}

function activeScenario() {
  const http = require('http');
  const result = { outside: collect(), ticks: [], inside: null };
  // A timer started before the server keeps running while a request is handled.
  const ticker = setInterval(function () {
    result.ticks.push({ now: Date.now(), number: (1234.5).toLocaleString(), year: new Date().getFullYear() });
  }, 10);
  const server = http.createServer(function (req, res) { return answerActiveRequest(result, res); });
  const report = function () {
    clearInterval(ticker);
    server.close();
    result.after = formatNow();
    console.log(JSON.stringify(result));
  };
  server.listen(0, '127.0.0.1', function () { requestSelfOnce(server, report); });
}

function inactiveScenario() {
  const native = function (fn) { return /\[native code\]/.test(Function.prototype.toString.call(fn)); };
  const own = function (object, key) { return Object.prototype.hasOwnProperty.call(object, key); };
  console.log(JSON.stringify({
    now: Date.now(),
    nativeDate: native(Date) && native(Intl.NumberFormat) && native(Number.prototype.toLocaleString),
    hooked: own(require('http').ServerResponse.prototype, 'setHeader') || own(require('net').Server.prototype, 'emit'),
    number: (1234.5).toLocaleString(),
    tz: process.env.TZ,
    hours: new Date(Date.UTC(2026, 0, 15, 12)).getHours()
  }));
}
function clockSample() {
  return {
    now: Date.now(), year: new Date().getFullYear(), tz: process.env.TZ === undefined ? null : process.env.TZ,
    hours: new Date(Date.UTC(2026, 0, 15, 12)).getHours(), number: (1234.5).toLocaleString()
  };
}

function getText(options, finished) {
  const http = require('http');
  http.get(options, function (response) {
    let body = '';
    response.on('data', function (chunk) { body += chunk; });
    response.on('end', function () { finished(body); });
  });
}

// Requests to itself over a kept-alive connection, every 50 ms.
function pollSelf(port) {
  getText({ host: '127.0.0.1', port: port }, function (body) {
    console.log(JSON.stringify({ inside: JSON.parse(body), outside: clockSample() }));
    setTimeout(function () { pollSelf(port); }, 50);
  });
}

function liveScenario() {
  const http = require('http');
  const server = http.createServer(function (req, res) { res.end(JSON.stringify(clockSample())); });
  server.listen(0, '127.0.0.1', function () { pollSelf(server.address().port); });
}

// Requests the paths one after another and prints what each handler saw.
function requestEach(server, paths, result) {
  const index = Object.keys(result).length;
  if (index === paths.length) {
    server.close();
    return console.log(JSON.stringify(result));
  }
  getText({ host: '127.0.0.1', port: server.address().port, path: paths[index] }, function (body) {
    result[paths[index]] = JSON.parse(body);
    requestEach(server, paths, result);
  });
}

// BUG-081: the development server's own endpoints, and work they start, keep the real clock; a page request does not.
function devEndpointScenario() {
  const http = require('http');
  const server = http.createServer(function (req, res) {
    const now = Date.now();
    // What a compilation started by this request reads a moment later (a file watcher's start time).
    setTimeout(function () { res.end(JSON.stringify({ now: now, later: Date.now() })); }, 20);
  });
  server.listen(0, '127.0.0.1', function () {
    const paths = ['/', '/lazy-compilation-using-abc%2Fdef', '/main.0a1b.hot-update.json', '/__webpack_hmr', '/rsbuild-hmr?x=1',
      '/orders?view=lazy-compilation-using-'];
    const result = {};
    requestEach(server, paths, {});
  });
}

function workerScenario() {
  const { Worker } = require('worker_threads');
  const code = [
    'const http = require("http");',
    'const { parentPort } = require("worker_threads");',
    'const outside = { now: Date.now(), number: (1234.5).toLocaleString() };',
    'const server = http.createServer((req, res) => res.end(JSON.stringify({ now: Date.now(), number: (1234.5).toLocaleString() })));',
    'server.listen(0, "127.0.0.1", () => http.get({ host: "127.0.0.1", port: server.address().port }, (response) => {',
    '  let body = ""; response.on("data", (chunk) => { body += chunk; });',
    '  response.on("end", () => { server.close(); parentPort.postMessage({ outside, inside: JSON.parse(body) }); });',
    '}));'
  ].join('\n');
  const worker = new Worker(code, { eval: true });
  worker.on('message', function (message) { console.log(JSON.stringify(message)); worker.terminate(); });
}

function cookieExpiry() { return new Date(Date.now() + 86400000).toUTCString(); }

// What the cookie server does for each route before it ends the response. A handler that returns true keeps the
// response and ends it later. `later` holds the responses a timer finishes outside any request.
const cookieRoutes = {
  '/set': function (res) {
    res.setHeader('Set-Cookie', ['a=1; Expires=' + cookieExpiry() + '; Max-Age=86400; Path=/', 'b=2; Path=/']);
  },
  '/head': function (res) {
    res.writeHead(200, { 'set-cookie': 'c=3; Expires=' + cookieExpiry() + '; Max-Age=60', 'X-Test': 'y' });
  },
  '/pairs': function (res) {
    res.writeHead(200, 'OK', [['Set-Cookie', 'd=4; expires=' + cookieExpiry() + '; HttpOnly'], ['X-Test', 'y']]);
  },
  '/raw': function (res) {
    res.writeHead(200, ['Set-Cookie', 'e=5; Expires=' + cookieExpiry(), 'X-Test', 'y']);
  },
  '/mixed': function (res) {
    // setHeader before writeHead makes Node store writeHead's headers through setHeader: converted once only.
    res.setHeader('X-Test', 'y');
    res.writeHead(200, { 'Set-Cookie': ['f=6; Expires=' + cookieExpiry()] });
  },
  '/append': function (res) {
    // appendHeader calls setHeader for a header that is not set yet: converted once only.
    if (typeof res.appendHeader === 'function') {
      res.appendHeader('set-cookie', 'g=7; Expires=' + cookieExpiry());
      res.appendHeader('Set-Cookie', ['h=8; Expires=' + cookieExpiry()]);
    }
  },
  '/later': function (res) {
    setTimeout(function () {
      res.setHeader('Set-Cookie', 'i=10; Expires=' + cookieExpiry());
      res.end('ok');
    }, 10);
    return true;
  },
  '/outside': function (res, later) {
    later.push(res);
    return true;
  }
};

function serverScenario() {
  const http = require('http');
  // Responses finished by a timer started before the server: outside any request, on the real clock.
  const later = [];
  setInterval(function () {
    const res = later.shift();
    if (!res) return;
    res.setHeader('Set-Cookie', 'z=9; Expires=' + cookieExpiry());
    res.end('ok');
  }, 20);
  const server = http.createServer(function (req, res) {
    const route = cookieRoutes[req.url];
    if (route && route(res, later)) return;
    res.end('ok');
  });
  server.listen(0, '127.0.0.1', function () { console.log(JSON.stringify({ port: server.address().port })); });
}

function secureScenario() {
  const fs = require('fs');
  const https = require('https');
  const http2 = require('http2');
  const options = { key: fs.readFileSync(process.env.TEST_KEY), cert: fs.readFileSync(process.env.TEST_CERT) };
  const handler = function (req, res) {
    res.setHeader('Set-Cookie', 's=1; Expires=' + new Date(Date.now() + 86400000).toUTCString());
    res.end(JSON.stringify({ now: Date.now(), number: (1234.5).toLocaleString() }));
  };
  const secure = https.createServer(options, handler);
  const compat = http2.createSecureServer(options, handler);
  secure.listen(0, '127.0.0.1', function () {
    compat.listen(0, '127.0.0.1', function () {
      console.log(JSON.stringify({ https: secure.address().port, http2: compat.address().port }));
    });
  });
}

function forkScenario() {
  const { fork } = require('child_process');
  const relay = function (who) {
    return function (message) { message.who = who; console.log(JSON.stringify(message)); };
  };
  // Both inherit NODE_OPTIONS. The first serves no requests; the second also gets the copy through execArgv (it loads
  // the preload twice) and serves one request to itself.
  fork(process.env.TEST_CHILD).on('message', relay('plain'));
  fork(process.env.TEST_CHILD, ['serve'], { execArgv: ['--require', process.env.TEST_COPY] }).on('message', relay('twice'));
}

const CHILD_SOURCE = [
  "'use strict';",
  "const http = require('http');",
  'const sample = () => ({',
  '  now: Date.now(), year: new Date().getFullYear(), tz: process.env.TZ === undefined ? null : process.env.TZ,',
  '  hours: new Date(Date.UTC(2026, 0, 15, 12)).getHours(), number: (1234.5).toLocaleString()',
  '});',
  'let inside = null;',
  "if (process.argv[2] === 'serve') {",
  '  const server = http.createServer((req, res) => res.end(JSON.stringify(sample())));',
  "  server.listen(0, '127.0.0.1', () => http.get({ host: '127.0.0.1', port: server.address().port }, (response) => {",
  "    let body = ''; response.on('data', (chunk) => { body += chunk; });",
  "    response.on('end', () => { inside = JSON.parse(body); });",
  '  }));',
  '}',
  'const report = () => process.send({ outside: sample(), inside: inside });',
  'report();',
  'setInterval(report, 50);',
  "process.on('disconnect', () => process.exit(0));",
  ''
].join('\n');

module.exports = {
  CHILD_SOURCE, activeScenario, inactiveScenario, liveScenario, devEndpointScenario, workerScenario, serverScenario,
  secureScenario, forkScenario
};
