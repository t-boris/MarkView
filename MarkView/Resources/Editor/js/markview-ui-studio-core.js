// MarkView UI Studio page runtime. Injected at document start into the page world of a UI Studio session, before the
// application's own scripts, with the session's configuration in place of the placeholder at the end of this file.
//
// What it does in the page:
// - Every fetch and XMLHttpRequest is asked of MarkView first (`markviewStudio` message handler with reply). MarkView
//   answers from the simulated environment or lets a local or explicitly allowed request through; nothing falls through
//   to a real service on its own (REQ-002, REQ-006).
// - WebSocket and EventSource talk to MarkView's simulated channels (REQ-015): open, messages and close travel over the
//   bridge, and MarkView pushes its own messages with `deliver`. The dev server's own sockets (hot reload, and anything on
//   its origin that is not a known API path) stay real. sendBeacon is reported as unsupported and not sent.
// - Math.random is seeded, the clock starts at the scenario's test time, and the locale (and the time zone of formatted
//   dates) follow the scenario, so captures are reproducible.
// - Location, permissions, the clipboard, camera and microphone, and notifications answer from the scenario's browser
//   settings, never from the Mac; the localStorage entries the person kept are written once per generation (REQ-008).
// - An Electron renderer's preload bridge (the globals its preload exposes) is simulated like any other API (REQ-016): a
//   call is a request to the logical address `http://electron.ipc/<global>/<path>`, a callback listens to the simulated
//   channel there.
// - An SDK script of another origin that the connection policy blocks (Stripe.js, reCAPTCHA, Google Maps, analytics) gets a
//   stand-in: its global is defined, nothing leaves the page, what it draws is labelled as simulated, and a payment succeeds
//   or is declined as the scenario says (BUG-103).
// - Uncaught errors, the dev server's build error overlay, blocked resources, route changes, synchronous IPC and "the page
//   is idle" are reported.
// - Select mode: hover highlights, a click selects without running the element's action, parent navigation; the selection
//   carries what the framework's development metadata says about its source and its repeated instances.
// - Restoration steps are recorded and replayed; a capture freezes animations and hides the overlay.
//
// The API for MarkView is `window.__markviewStudio`. The project is trusted local code (REQ-006): this runtime is a
// test harness in the page, not a security boundary, and every message it sends is validated again natively.

// UI Studio page runtime: the bridge to MarkView, captured originals, reporting, idle tracking, and the simulated fetch.
(function (A, config) {
  'use strict';
  Object.assign(A, {
    ask, deliver, idMaker, noteActivity, notify, report, sameServer, send, statusText, surface, whenIdle
  });

  if (!config || window.__markviewStudio) return;
  var handlers = window.webkit && window.webkit.messageHandlers;
  var bridge = handlers && handlers.markviewStudio;
  if (!bridge) return;
  A.ready = true;
  var postToNative = bridge.postMessage.bind(bridge);

  var RealDate = Date;
  A.RealDate = RealDate;
  var realRandom = Math.random;
  var realFetch = window.fetch ? window.fetch.bind(window) : null;
  var realSetTimeout = window.setTimeout.bind(window);
  A.realSetTimeout = realSetTimeout;
  var realClearTimeout = window.clearTimeout.bind(window);
  A.realClearTimeout = realClearTimeout;
  var realRAF = window.requestAnimationFrame ? window.requestAnimationFrame.bind(window) : function (f) { return realSetTimeout(f, 16); };
  A.realRAF = realRAF;
  var realReportError = typeof window.reportError === 'function' ? window.reportError : null;
  A.realReportError = realReportError;
  // A handler of the page threw while a simulated object (XHR, WebSocket, EventSource, Notification) called it. Rethrowing
  // from here made WebKit hide its message: the throw was in this script, which has no URL, so the page and its error overlay
  // only saw "Script error." (BUG-079). reportError hands the page the error itself, as an uncaught error of its own.
  function rethrowLater(error) {
    realSetTimeout(function () { throw error; }, 0);
  }
  function surface(error) {
    if (!realReportError) return rethrowLater(error);
    // A reportError that fails leaves the handler's error to be thrown as before.
    try { realReportError.call(window, error); } catch (failure) { rethrowLater(error); }
  }

  // MARK: Bridge

  // Makes ids that are not guessed from one another and stay unique across the reloads of a session.
  function idMaker(prefix) {
    var counter = 0;
    return function () {
      counter += 1;
      return prefix + config.generation + '-' + counter + '-' + Math.floor(realRandom() * 2176782336).toString(36);
    };
  }
  var nextRequestId = idMaker('g');

  function send(message) {
    message.session = config.session;
    message.generation = config.generation;
    try { return Promise.resolve(postToNative(message)); } catch (error) { return Promise.reject(error); }
  }

  var reported = Object.create(null);
  var reportCount = 0;
  function report(type, detail, url) {
    var text = String(detail == null ? '' : detail).slice(0, 19000);
    var key = type + '\n' + text;
    if (reported[key] || reportCount > 300) return;
    reported[key] = true;
    reportCount += 1;
    send({ kind: 'event', type: type, detail: text, url: url || location.href }).catch(function () {});
  }
  // A route or a recorded step is reported every time.
  function notify(type, detail) {
    send({ kind: 'event', type: type, detail: String(detail).slice(0, 19000), url: location.href }).catch(function () {});
  }

  var loopback = { 'localhost': 1, '127.0.0.1': 1, '[::1]': 1, '::1': 1 };
  A.loopback = loopback;
  function sameServer(href) {
    try {
      var a = new URL(href, location.href);
      var b = location;
      var port = function (u) { return u.port || (u.protocol === 'https:' || u.protocol === 'wss:' ? '443' : '80'); };
      var hosts = a.hostname === b.hostname || (loopback[a.hostname] && loopback[b.hostname]);
      return !!hosts && port(a) === port(b);
    } catch (error) { return false; }
  }

  // MARK: Activity and idle

  A.pending = 0;
  var lastActivity = performance.now();
  A.loaded = document.readyState === 'complete';
  function noteActivity() { lastActivity = performance.now(); }
  window.addEventListener('load', function () { A.loaded = true; noteActivity(); });

  function whenIdle(timeoutMs, quietMs) {
    var deadline = performance.now() + (timeoutMs || 5000);
    var quiet = quietMs || 400;
    return new Promise(function (resolve) {
      (function check() {
        var now = performance.now();
        if (A.loaded && A.pending === 0 && now - lastActivity >= quiet) return resolve({ idle: true, pending: 0 });
        if (now >= deadline) return resolve({ idle: false, pending: A.pending });
        realSetTimeout(check, 50);
      })();
    });
  }
  whenIdle(60000).then(function (state) { if (state.idle) notify('idle', location.href); });

  // MARK: Requests

  function abortError(signal) {
    return signal && signal.reason !== undefined ? signal.reason : new DOMException('The operation was aborted.', 'AbortError');
  }

  function wait(ms, signal) {
    return new Promise(function (resolve, reject) {
      if (signal && signal.aborted) return reject(abortError(signal));
      var timer = realSetTimeout(resolve, ms);
      if (signal) signal.addEventListener('abort', function () { realClearTimeout(timer); reject(abortError(signal)); }, { once: true });
    });
  }

  // The loading state: the answer never comes, unless the request is aborted.
  function never(signal) {
    return new Promise(function (_, reject) {
      if (!signal) return;
      if (signal.aborted) return reject(abortError(signal));
      signal.addEventListener('abort', function () { reject(abortError(signal)); }, { once: true });
    });
  }

  function deliver(reply, signal) {
    if (reply.hang) return never(signal);
    if (reply.delayMs > 0) return wait(Math.min(reply.delayMs, 120000), signal);
    return Promise.resolve();
  }

  function ask(details, signal) {
    if (signal && signal.aborted) return Promise.reject(abortError(signal));
    details.kind = 'request';
    details.requestId = nextRequestId();
    // A Socket.IO long-poll waits for the server's next message by design: it does not keep the page busy.
    var counted = !(/[?&]EIO=\d/.test(details.url) && /[?&]transport=polling/.test(details.url)) ? 1 : 0;
    A.pending += counted;
    noteActivity();
    return send(details).then(function (reply) {
      A.pending -= counted;
      noteActivity();
      if (!reply || (reply.action !== 'pass' && reply.action !== 'respond')) {
        throw new TypeError('MarkView UI Studio did not answer ' + details.method + ' ' + details.url);
      }
      return reply;
    }, function (error) {
      A.pending -= counted;
      noteActivity();
      throw new TypeError('Failed to fetch (MarkView UI Studio: ' + ((error && error.message) || error) + ')');
    });
  }

  function headersObject(headers) {
    var out = {};
    if (!headers) return out;
    // What was read before a header the constructor refuses is what gets sent.
    try { new Headers(headers).forEach(function (value, name) { out[name] = value; }); } catch (error) { return out; }
    return out;
  }

  var statusTexts = { 200: 'OK', 201: 'Created', 202: 'Accepted', 204: 'No Content', 301: 'Moved Permanently', 302: 'Found',
    304: 'Not Modified', 400: 'Bad Request', 401: 'Unauthorized', 403: 'Forbidden', 404: 'Not Found', 405: 'Method Not Allowed',
    409: 'Conflict', 422: 'Unprocessable Entity', 429: 'Too Many Requests', 500: 'Internal Server Error', 501: 'Not Implemented',
    502: 'Bad Gateway', 503: 'Service Unavailable', 504: 'Gateway Timeout' };
  function statusText(status) { return statusTexts[status] || ''; }

  function makeResponse(reply, url) {
    var status = Math.min(599, Math.max(200, reply.status | 0));
    var nullBody = status === 204 || status === 205 || status === 304;
    var body = nullBody ? null : (reply.body == null ? '' : String(reply.body));
    var response = new Response(body, { status: status, statusText: statusText(status), headers: reply.headers || {} });
    try { Object.defineProperty(response, 'url', { value: url }); } catch (error) {
      console.warn('MarkView UI Studio: a simulated response keeps an empty url.');
    }
    return response;
  }


  // A pass-through may add headers on the way to the server (e.g. no-cache for a framework's data request).
  function withHeaders(request, headers) {
    if (!headers || typeof headers !== 'object') return request;
    var merged = new Headers(request.headers);
    Object.keys(headers).forEach(function (name) { merged.set(name, String(headers[name])); });
    return new Request(request, { headers: merged });
  }

  if (realFetch) {
    var studioFetch = function fetch(input, init) {
      var request;
      try { request = new Request(input, init); } catch (error) { return Promise.reject(error); }
      if (!/^https?:/i.test(request.url)) return realFetch(input, init);
      var signal = request.signal;
      var read = request.method === 'GET' || request.method === 'HEAD' ? Promise.resolve(null) : request.clone().text();
      return read.then(function (body) {
        return ask({ method: request.method, url: request.url, headers: headersObject(request.headers), body: body, transport: 'fetch' }, signal);
      }).then(function (reply) {
        if (reply.action === 'pass') return realFetch(withHeaders(request, reply.headers));
        return deliver(reply, signal).then(function () { return makeResponse(reply, request.url); });
      });
    };
    window.fetch = studioFetch;
  }

  // MARK: Reproducible seed, time and locale
})(window.__markviewStudioParts = {}, __MARKVIEW_STUDIO_CONFIG__);
