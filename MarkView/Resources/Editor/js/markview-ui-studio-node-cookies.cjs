// Set-Cookie dates of MarkView UI Studio's Node preload (markview-ui-studio-node.cjs, which requires this file): the browser
// expires cookies by the real clock while a request handler computes `Expires` from the test clock.
'use strict';

const RealDate = Date;

// MARK: Cookies

function isSetCookie(name) {
  return typeof name === 'string' && name.length === 10 && name.toLowerCase() === 'set-cookie';
}

function convertCookie(cookie, offsetMs) {
  if (typeof cookie !== 'string') return cookie;
  const parts = cookie.split(';');
  let changed = false;
  // parts[0] is name=value: a cookie called "expires" is not an attribute.
  for (let i = 1; i < parts.length; i++) {
    const match = /^(\s*expires\s*=\s*)(.*?)(\s*)$/i.exec(parts[i]);
    if (!match) continue;
    const testMs = RealDate.parse(match[2]);
    if (!isFinite(testMs)) continue;
    // Before 1970 the cookie is expired by both clocks; the epoch keeps a date every browser parses.
    const realMs = Math.max(0, testMs - offsetMs);
    const text = new RealDate(realMs).toUTCString();
    if (text === 'Invalid Date') continue;
    parts[i] = match[1] + text + match[3];
    changed = true;
  }
  return changed ? parts.join(';') : cookie;
}

// Moves the Expires attribute of a Set-Cookie value (a string or an array of strings) from the test clock to the real
// one: real = expires - offsetMs, where offsetMs = test now - real now. Returns the value itself when nothing changes
// and never modifies the caller's array.
function convertSetCookie(value, offsetMs) {
  try {
    if (typeof offsetMs !== 'number' || !isFinite(offsetMs) || offsetMs === 0) return value;
    if (typeof value === 'string') return convertCookie(value, offsetMs);
    if (!Array.isArray(value)) return value;
    let changed = false;
    const converted = value.map(function (cookie) {
      const result = convertCookie(cookie, offsetMs);
      if (result !== cookie) changed = true;
      return result;
    });
    return changed ? converted : value;
  } catch (error) {
    return value;
  }
}

// An array of [name, value] pairs. The caller's array and its pairs are copied only where a value changes.
function convertHeaderPairs(headers, offsetMs) {
  let copy = null;
  headers.forEach(function (entry, index) {
    if (!Array.isArray(entry) || !isSetCookie(entry[0])) return;
    const value = convertSetCookie(entry[1], offsetMs);
    if (value === entry[1]) return;
    copy = copy || headers.slice();
    copy[index] = entry.slice();
    copy[index][1] = value;
  });
  return copy || headers;
}

// A flat [name, value, name, value…] array.
function convertFlatHeaders(headers, offsetMs) {
  let copy = null;
  for (let i = 0; i + 1 < headers.length; i += 2) {
    if (!isSetCookie(headers[i])) continue;
    const value = convertSetCookie(headers[i + 1], offsetMs);
    if (value === headers[i + 1]) continue;
    copy = copy || headers.slice();
    copy[i + 1] = value;
  }
  return copy || headers;
}

function convertHeaderObject(headers, offsetMs) {
  let copy = null;
  Object.keys(headers).forEach(function (name) {
    if (!isSetCookie(name)) return;
    const value = convertSetCookie(headers[name], offsetMs);
    if (value === headers[name]) return;
    copy = copy || Object.assign(Object.create(Object.getPrototypeOf(headers)), headers);
    copy[name] = value;
  });
  return copy || headers;
}

// writeHead takes a headers object, an array of [name, value] pairs or a flat [name, value, name, value…] array.
function convertHeaders(headers, offsetMs) {
  try {
    if (!headers || typeof headers !== 'object' || !offsetMs) return headers;
    if (!Array.isArray(headers)) return convertHeaderObject(headers, offsetMs);
    const paired = headers.length && Array.isArray(headers[0]);
    return paired ? convertHeaderPairs(headers, offsetMs) : convertFlatHeaders(headers, offsetMs);
  } catch (error) {
    return headers;
  }
}

// Node stores headers through its own methods: writeHead calls setHeader or appendHeader for its headers argument, and
// appendHeader calls setHeader for a header that is not set yet. The value is converted once, by the outermost call.
let hookDepth = 0;
function callReal(real, self, args) {
  hookDepth++;
  try {
    return real.apply(self, args);
  } finally {
    hookDepth--;
  }
}

// Only a header set inside a request carries a test-clock date (`hooks.offset` is 0 elsewhere), and only the outermost
// call converts it.
function outermostOffset(hooks) {
  return hookDepth ? 0 : hooks.offset();
}

// setHeader and appendHeader.
function withConvertedCookie(hooks) {
  return function (real) {
    return function (headerName, value) {
      let args = arguments;
      const offset = outermostOffset(hooks);
      if (offset && isSetCookie(headerName)) {
        args = Array.prototype.slice.call(arguments);
        args[1] = convertSetCookie(value, offset);
      }
      return callReal(real, this, args);
    };
  };
}

// writeHead(status, reasonPhrase, headers) or writeHead(status, headers). Node versions differ on which argument wins when
// both of the last two are objects; converting a copy of an ignored one is harmless.
function convertWriteHeadArguments(given, offset) {
  let args = given;
  for (let index = typeof given[1] === 'string' ? 2 : 1; index <= 2; index++) {
    const converted = convertHeaders(args[index], offset);
    if (converted === args[index]) continue;
    if (args === given) args = Array.prototype.slice.call(given);
    args[index] = converted;
  }
  return args;
}

function withConvertedHeaders(hooks) {
  return function (real) {
    return function (statusCode, reason, headers) {
      const offset = outermostOffset(hooks);
      return callReal(real, this, offset ? convertWriteHeadArguments(arguments, offset) : arguments);
    };
  };
}

function hookResponse(proto, hooks) {
  hooks.replaceMethod(proto, 'setHeader', withConvertedCookie(hooks));
  hooks.replaceMethod(proto, 'appendHeader', withConvertedCookie(hooks));
  hooks.replaceMethod(proto, 'writeHead', withConvertedHeaders(hooks));
}

// `hooks`: `offset()` (test now minus real now inside a request, else 0), `replaceMethod` and `warn` of the preload.
function installCookieHooks(hooks) {
  try { hookResponse(require('http').ServerResponse.prototype, hooks); } catch (error) { hooks.warn('cookie dates of http responses stay on the test clock'); }
  // The http2 compatibility API has a response class of its own (https development servers, Vite among them).
  try { hookResponse(require('http2').Http2ServerResponse.prototype, hooks); } catch (error) { hooks.warn('cookie dates of http2 responses stay on the test clock'); }
}

module.exports = { convertSetCookie: convertSetCookie, installCookieHooks: installCookieHooks };
