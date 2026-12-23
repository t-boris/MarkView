// Checks of the Set-Cookie Expires conversion: the exported converter and real HTTP, HTTPS and HTTP/2 servers.
'use strict';
const fs = require('fs');
const path = require('path');
const http = require('http');
const { spawnSync } = require('child_process');
const {
  preload, work, DAY, TEST_NUMBER, check, startClock, testRange, within, studioEnv, runLive, get, getSecure, getHttp2,
  expiresTomorrow
} = require('./ui-studio-node.harness.js');
const { serverScenario, secureScenario } = require('./ui-studio-node.scenarios.js');

function checkConvert(convertSetCookie) {
  const cases = [
    ['test clock a day ahead', 'a=1; Path=/; Expires=Thu, 02 Jan 2031 00:00:00 GMT; Max-Age=3600; HttpOnly', DAY,
      'a=1; Path=/; Expires=Wed, 01 Jan 2031 00:00:00 GMT; Max-Age=3600; HttpOnly'],
    ['test clock a day behind, lower-case attribute', 'a=1; expires=Wed, 01 Jan 2031 00:00:00 GMT', -DAY,
      'a=1; expires=Thu, 02 Jan 2031 00:00:00 GMT'],
    ['spaces around the attribute are kept', 'a=1;expires = Thu, 02 Jan 2031 00:00:00 GMT ;Secure', DAY,
      'a=1;expires = Wed, 01 Jan 2031 00:00:00 GMT ;Secure'],
    ['a cookie named expires is not an attribute', 'expires=Thu, 02 Jan 2031 00:00:00 GMT; Path=/', DAY,
      'expires=Thu, 02 Jan 2031 00:00:00 GMT; Path=/'],
    ['an unreadable date is left alone', 'a=1; Expires=someday', DAY, 'a=1; Expires=someday'],
    ['Max-Age alone is left alone', 'a=1; Max-Age=60', DAY, 'a=1; Max-Age=60'],
    ['a deleting cookie stays in the past', 'a=; Expires=Thu, 01 Jan 1970 00:00:00 GMT', DAY,
      'a=; Expires=Thu, 01 Jan 1970 00:00:00 GMT'],
    ['no offset, no change', 'a=1; Expires=Thu, 02 Jan 2031 00:00:00 GMT', 0, 'a=1; Expires=Thu, 02 Jan 2031 00:00:00 GMT']
  ];
  cases.forEach(function (c) {
    const result = convertSetCookie(c[1], c[2]);
    check('convertSetCookie: ' + c[0], result === c[3], result);
  });
  const input = ['a=1; Expires=Thu, 02 Jan 2031 00:00:00 GMT', 'b=2; Path=/'];
  const output = convertSetCookie(input, DAY);
  check('convertSetCookie: an array is converted into a copy', Array.isArray(output) && output !== input &&
    output[0] === 'a=1; Expires=Wed, 01 Jan 2031 00:00:00 GMT' && output[1] === 'b=2; Path=/' &&
    input[0] === 'a=1; Expires=Thu, 02 Jan 2031 00:00:00 GMT', output);
  check('convertSetCookie: other values pass through', convertSetCookie(5, DAY) === 5 && convertSetCookie(undefined, DAY) === undefined &&
    convertSetCookie(input, NaN) === input);
}

// What a route's response shows besides the converted Expires.
function checkRouteExtras(route, response) {
  if (route === '/set') {
    check('server /set: Max-Age and a cookie without Expires are untouched', /; Max-Age=86400; Path=\/$/.test(response.cookies[0] || '') &&
      response.cookies[1] === 'b=2; Path=/', response.cookies);
  }
  if (route === '/head') check('server /head: Max-Age is untouched', /; Max-Age=60$/.test(response.cookies[0] || ''), response.cookies);
  if (route === '/append') check('server /append: both appended cookies arrive', response.cookies.length === 2, response.cookies);
  if (['/head', '/pairs', '/raw', '/mixed'].indexOf(route) >= 0) check('server ' + route + ': other headers pass', response.test === 'y', response.test);
}

async function checkServer() {
  startClock({});
  const server = runLive(serverScenario, studioEnv(preload));
  try {
    const ready = await server.waitFor(function (line) { return typeof line.port === 'number'; }, 5000);
    if (!ready) return check('the cookie server started', false, server.stderr());
    const routes = ['/set', '/head', '/pairs', '/raw', '/mixed', '/later'];
    if (typeof http.ServerResponse.prototype.appendHeader === 'function') routes.push('/append');
    for (const route of routes) {
      const response = await get(ready.port, route);
      check('server ' + route + ': Expires of Set-Cookie is on the real clock', expiresTomorrow(response.cookies), response.cookies);
      checkRouteExtras(route, response);
    }
    const outside = await get(ready.port, '/outside');
    check('server /outside: a Set-Cookie set outside any request is left alone', expiresTomorrow(outside.cookies), outside.cookies);
  } finally {
    server.stop();
  }
}

function makeCertificate() {
  const key = path.join(work, 'key.pem');
  const cert = path.join(work, 'cert.pem');
  // -noenc is the OpenSSL 3+ spelling of -nodes; LibreSSL only knows -nodes.
  for (const flag of ['-noenc', '-nodes']) {
    const result = spawnSync('openssl', ['req', '-x509', '-newkey', 'rsa:2048', flag, '-keyout', key, '-out', cert, '-days', '2',
      '-subj', '/CN=localhost'], { encoding: 'utf8', timeout: 30000 });
    if (result.status === 0 && fs.existsSync(key) && fs.existsSync(cert)) return { key: key, cert: cert };
  }
  return null;
}

async function checkSecure() {
  const certificate = makeCertificate();
  if (!certificate) {
    console.log('skip https and http2: openssl could not make a self-signed certificate.');
    return;
  }
  startClock({ locale: 'de-DE' });
  const t0 = Date.now();
  const server = runLive(secureScenario, studioEnv(preload, { TEST_KEY: certificate.key, TEST_CERT: certificate.cert }));
  try {
    const ready = await server.waitFor(function (line) { return typeof line.https === 'number'; }, 5000);
    if (!ready) return check('the https and http2 servers started', false, server.stderr());
    const secure = await getSecure(ready.https);
    check('https: a handler sees the test clock and locale', secure.json && within(secure.json.now, testRange(t0, Date.now())) &&
      secure.json.number === TEST_NUMBER, secure);
    check('https: Expires of Set-Cookie is on the real clock', expiresTomorrow(secure.cookies), secure.cookies);
    const compat = await getHttp2(ready.http2);
    check('http2 compatibility API: a handler sees the test clock and locale', compat.json && within(compat.json.now, testRange(t0, Date.now())) &&
      compat.json.number === TEST_NUMBER, compat);
    check('http2 compatibility API: Expires of Set-Cookie is on the real clock', expiresTomorrow(compat.cookies), compat.cookies);
  } finally {
    server.stop();
  }
}

module.exports = { checkConvert, checkServer, checkSecure };
