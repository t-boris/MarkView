// UI Studio page runtime: stand-ins for blocked SDK scripts. This part holds the registry and what every stand-in is built
// from, and the reCAPTCHA and analytics stand-ins; Stripe.js and Google Maps have parts of their own, which follow it.
(function (A, config) {
  'use strict';
  if (!A.ready) return;   // no configuration, already installed, or no bridge to MarkView (the first part returned early)
  const { realSetTimeout, report, sameServer, surface } = A;
  Object.assign(A, { activateStandIn });

  // The connection policy blocks every script of another origin that the person did not allow (REQ-006), so an SDK loaded from
  // its vendor's CDN never arrives. Stripe.js's loader rejects ("Failed to load Stripe.js"), the page waiting for it does not
  // render, and neither the simulation (fetch, XHR, sockets) nor Fix data has anything to repair. For the SDKs registered below
  // the runtime stands in. A script tag of a registered address that the policy blocks gets its SDK's global as soon as the tag
  // is in the document (a mutation observer runs before the inline script that follows a parsed tag), and when the policy's
  // `error` event arrives the runtime swallows it, calls the callback the address names (`callback=`, `onload=`) and gives
  // the element its `load` event. Nothing leaves the page: no request, no frame. What the SDK would draw is a labelled
  // placeholder, and MarkView lists the SDK as a simulated dependency. An address the person allowed loads for real and is
  // never replaced, even when it fails; an SDK that is not registered stays blocked and is reported as before. Whether the
  // policy blocks an address is decided with the regular expressions the rule list is built from (`allowedFilters`).
  var sdkStandIns = [];
  var sdkInstalled = Object.create(null);
  var sdkAllowed = (config.allowedFilters || []).map(function (filter) {
    try { return new RegExp(filter, 'i'); } catch (error) { return null; }
  }).filter(Boolean);
  // Without the connection policy nothing is blocked, so the real SDK loads and there is nothing to stand in for.
  var sdkEnabled = !(config.standIns && config.standIns.enabled === false);

  function sdkRegister(id, label, matches, install) {
    sdkStandIns.push({ id: id, label: label, matches: matches, install: install });
  }

  function sdkLater(fn, delay) {
    realSetTimeout(function () { try { fn(); } catch (error) { surface(error); } }, delay || 0);
  }

  // A promise that settles a moment later, like a request would.
  function sdkAnswer(value, delay) {
    return new Promise(function (resolve) { realSetTimeout(function () { resolve(value); }, delay === undefined ? 120 : delay); });
  }

  function sdkCall(fn, args) {
    if (typeof fn === 'function') sdkLater(function () { fn.apply(null, args || []); });
  }

  // An object that accepts any call and answers undefined; `known` holds the members that answer something else. A member that
  // would make the object look like a promise or a React element is never invented, so awaiting or rendering one stays harmless.
  var SDK_NOT_INVENTED = { then: 1, toJSON: 1, $$typeof: 1, nodeType: 1, asymmetricMatch: 1 };
  // Calls that register a listener or middleware keep their function, they do not report; every other call that was given a
  // function as its last argument is a reporting call whose completion callback the page waits for.
  var SDK_LISTENS = /^(on|once|off|add|use|subscribe|listen|set_config)/;
  // Analytics SDKs finish a report by calling `hitCallback` (analytics.js), `event_callback` (gtag) or `eventCallback`
  // (Tag Manager) from the object they were given; pages use them for "track, then navigate".
  function sdkDone(value) {
    if (!value || typeof value !== 'object') return;
    ['hitCallback', 'event_callback', 'eventCallback'].forEach(function (name) { sdkCall(value[name]); });
    if (typeof value.length === 'number' && !Array.isArray(value)) Array.prototype.forEach.call(value, function (part) {
      if (part && typeof part === 'object') ['hitCallback', 'event_callback', 'eventCallback'].forEach(function (name) { sdkCall(part[name]); });
    });
  }
  function sdkFinish(args) {
    var list = Array.prototype.slice.call(args);
    if (typeof list[list.length - 1] === 'function') sdkCall(list[list.length - 1]);
    list.forEach(sdkDone);
  }
  // `result` makes what a call answers (analytics-next answers a promise); the default is undefined.
  function sdkQuiet(known, result) {
    return new Proxy(known || {}, {
      get: function (target, key) {
        if (key in target) return target[key];
        if (typeof key !== 'string' || SDK_NOT_INVENTED[key]) return undefined;
        return SDK_LISTENS.test(key) ? function () {} : function () { sdkFinish(arguments); return result ? result() : undefined; };
      }
    });
  }

  function sdkNode(tag, props, children) {
    var node = document.createElement(tag);
    Object.keys(props || {}).forEach(function (key) {
      if (key === 'text') node.textContent = props[key];
      else if (key === 'style') node.style.cssText = props[key];
      else node.setAttribute(key, props[key]);
    });
    (children || []).forEach(function (child) { node.appendChild(child); });
    return node;
  }

  var SDK_STYLE = ':host{display:block;font:13px/1.4 -apple-system,system-ui,sans-serif;color:inherit}'
    + '.box{border:1px dashed #8a8f98;border-radius:8px;padding:10px 12px;background:rgba(127,127,127,.08);box-sizing:border-box;height:100%}'
    + '.badge{display:inline-block;font-size:11px;font-weight:600;padding:1px 6px;border-radius:4px;background:#fde68a;color:#78350f;margin-bottom:6px}'
    + 'label{display:flex;align-items:center;gap:6px;padding:3px 0;cursor:pointer}.note{font-size:12px;opacity:.75;margin-top:6px}';
  // A placeholder in a shadow root, so the page's styles cannot reach it and its own cannot leak out.
  function sdkBox(host, badge, children) {
    var root = host.attachShadow({ mode: 'open' });
    root.appendChild(sdkNode('style', { text: SDK_STYLE }));
    root.appendChild(sdkNode('div', { 'class': 'box' }, [sdkNode('div', { 'class': 'badge', text: badge })].concat(children || [])));
    return root;
  }

  function sdkTarget(target) {
    var node = typeof target === 'string' ? document.querySelector(target) : target;
    if (!node || typeof node.appendChild !== 'function') throw new Error('The selector you specified (' + target + ') applies to no DOM elements that are currently on the page.');
    return node;
  }

  // `callback=initMap` (Google Maps) and `onload=onRecaptcha` (reCAPTCHA) name a function of the page, possibly a dotted path
  // such as `google.maps.__ib__` (Google's inline loader).
  function sdkCallbacks(url) {
    ['callback', 'onload'].forEach(function (name) {
      var path = url.searchParams.get(name);
      if (!path || !/^[A-Za-z_$][\w$]*(\.[A-Za-z_$][\w$]*)*$/.test(path)) return;
      var target = window;
      path.split('.').forEach(function (part) { target = target == null ? undefined : target[part]; });
      if (typeof target === 'function') target();
    });
  }

  // Whether the connection policy blocks this address: another origin that the person did not allow.
  function sdkBlocked(url) {
    return !sameServer(url.href) && !sdkAllowed.some(function (allowed) { return allowed.test(url.href); });
  }

  // The registered SDK a script address belongs to when the policy blocks it, else null. The SDK's global is defined on the way.
  function sdkStandInFor(address) {
    var url;
    if (!sdkEnabled) return null;
    try { url = new URL(address, location.href); } catch (error) { return null; }
    if (!sdkBlocked(url)) return null;
    var entry = sdkStandIns.find(function (standIn) { return standIn.matches(url); });
    if (!entry) return null;
    if (!sdkInstalled[entry.id]) {
      try { entry.install(url); } catch (error) { return null; }
      sdkInstalled[entry.id] = true;
      report('standIn', entry.id + ': ' + entry.label, address);
    }
    return url;
  }

  // The policy blocked `script`: false when the address is not a registered SDK, else the page gets its `load` event.
  function activateStandIn(script, address) {
    var url = sdkStandInFor(address);
    if (!url) return false;
    sdkLater(function () {
      try { sdkCallbacks(url); } catch (error) { surface(error); }
      script.dispatchEvent(new Event('load'));
    });
    return true;
  }

  // A script tag of a registered SDK has its global the moment it is in the document, before the script that follows it runs.
  function sdkScan(node) {
    if (node.nodeType !== 1) return;
    var scripts = node.tagName === 'SCRIPT' ? [node] : node.querySelectorAll ? Array.prototype.slice.call(node.querySelectorAll('script[src]')) : [];
    scripts.forEach(function (script) {
      var address = script.getAttribute('src');
      // A tag with `nomodule` is skipped by every browser that runs this page.
      if (address && !script.hasAttribute('nomodule') && /^(|module|(text|application)\/(x-)?(java|ecma)script)$/i.test((script.getAttribute('type') || '').trim())) sdkStandInFor(address);
    });
  }
  if (typeof MutationObserver === 'function') {
    new MutationObserver(function (records) {
      records.forEach(function (record) { Array.prototype.forEach.call(record.addedNodes, sdkScan); });
    }).observe(document, { childList: true, subtree: true });
  }

  A.sdk = {
    register: sdkRegister, at: sdkAt, later: sdkLater, answer: sdkAnswer, call: sdkCall, node: sdkNode, box: sdkBox,
    target: sdkTarget, quiet: sdkQuiet
  };

  // MARK: reCAPTCHA stand-in

  var RECAPTCHA_TOKEN = 'markview-simulated-recaptcha-token';
  // A checkbox widget is solved the moment it is drawn. An invisible one (size: 'invisible') calls its callback only when the
  // page asks for the challenge: grecaptcha.execute(), or a click on the button that carries the widget.
  function recaptchaInvisible(params) { return String(params.size || '').toLowerCase() === 'invisible'; }

  function recaptchaSolve(widget) { sdkCall(widget.callback, [RECAPTCHA_TOKEN]); }

  function recaptchaSolveOnClick(node, params) {
    if (node && (node.tagName === 'BUTTON' || node.tagName === 'INPUT')) {
      node.addEventListener('click', function (event) { event.preventDefault(); recaptchaSolve(params); });
    }
  }

  function recaptchaDrawCheckbox(node) {
    var host = sdkNode('div', { 'data-markview-standin': 'recaptcha' });
    sdkBox(host, 'Simulated reCAPTCHA', [sdkNode('div', { text: '☑ I’m not a robot — solved automatically' })]);
    node.appendChild(host);
  }

  function recaptchaRender(widgets, container, params) {
    params = params || {};
    var id = widgets.length;
    widgets.push(params);
    var node = typeof container === 'string' ? document.getElementById(container) || document.querySelector(container) : container;
    if (recaptchaInvisible(params)) {
      recaptchaSolveOnClick(node, params);
      return id;
    }
    if (node) recaptchaDrawCheckbox(node);
    recaptchaSolve(params);
    return id;
  }

  function recaptchaApi(widgets) {
    var api = {
      ready: function (fn) { sdkCall(fn); },
      // v3: execute(siteKey, { action }) answers a token; v2 invisible: execute(widgetId) calls the widget's callback, and
      // execute() without an id is the first widget.
      execute: function (first) {
        var widget = typeof first === 'number' ? widgets[first] : first === undefined ? widgets[0] : null;
        if (widget) recaptchaSolve(widget);
        return sdkAnswer(RECAPTCHA_TOKEN, 60);
      },
      render: function (container, params) { return recaptchaRender(widgets, container, params); },
      getResponse: function () { return RECAPTCHA_TOKEN; },
      reset: function () {}
    };
    api.enterprise = api;
    return api;
  }

  function recaptchaDrawAll(widgets) {
    Array.prototype.slice.call(document.querySelectorAll('.g-recaptcha')).forEach(function (node) {
      var name = node.getAttribute('data-callback');
      recaptchaRender(widgets, node,
        { callback: name && typeof window[name] === 'function' ? window[name] : undefined, size: node.getAttribute('data-size') || undefined });
    });
  }

  function installRecaptcha(url) {
    var widgets = [];
    var api = recaptchaApi(widgets);
    var target = window.grecaptcha || (window.grecaptcha = {});
    Object.keys(api).forEach(function (name) { target[name] = api[name]; });
    // Callbacks queued by the page's inline snippet before the API arrived.
    var queued = window.___grecaptcha_cfg && window.___grecaptcha_cfg.fns;
    if (Array.isArray(queued)) queued.splice(0).forEach(function (fn) { sdkCall(fn); });
    // The API draws every <div class="g-recaptcha"> of the document once it is parsed, unless the page renders explicitly.
    if (url.searchParams.get('render') === 'explicit') return;
    var drawAll = function () { recaptchaDrawAll(widgets); };
    if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', function () { sdkLater(drawAll); });
    else sdkLater(drawAll);
  }

  // MARK: Analytics stand-ins

  // Analytics SDKs only report. Their globals accept every call, nothing is sent, and the callbacks pages wait for (`ready`,
  // feature flags, Google's `ga(function () {})`) run.
  // gtag.js and Tag Manager: `dataLayer`, `gtag` and the callbacks of the events pushed to it.
  function installGoogleTag() {
    window.dataLayer = window.dataLayer || [];
    // Tag Manager and gtag.js call `eventCallback` / `event_callback` once an event is handled.
    if (!window.dataLayer.__markview) {
      var push = window.dataLayer.push;
      Object.defineProperty(window.dataLayer, '__markview', { value: true });
      window.dataLayer.push = function () {
        var result = push.apply(this, arguments);
        Array.prototype.forEach.call(arguments, sdkDone);
        return result;
      };
      window.dataLayer.forEach(sdkDone);
    }
    if (typeof window.gtag !== 'function') window.gtag = function () { window.dataLayer.push(arguments); };
    window.google_tag_manager = window.google_tag_manager || {};
  }
  // The classic analytics.js (and ga.js): the `ga` command queue.
  function installGoogleAnalytics() {
    var queued = window.ga && window.ga.q;
    var tracker = sdkQuiet();
    var ga = function (first) {
      if (typeof first === 'function') sdkCall(first, [tracker]);
      else sdkFinish(arguments);
    };
    ga.loaded = true;
    ga.create = function () { return tracker; };
    ga.getAll = function () { return [tracker]; };
    ga.getByName = function () { return tracker; };
    window.ga = ga;
    window.GoogleAnalyticsObject = 'ga';
    if (Array.isArray(queued)) queued.forEach(function (args) { ga.apply(null, args); });
  }
  function installSegment() {
    if (window.analytics && !Array.isArray(window.analytics)) return;
    var user = sdkQuiet({ id: function () { return null; }, anonymousId: function () { return 'markview-simulated'; }, traits: function () { return {}; } });
    // analytics-next answers a promise from track(), identify() and the others.
    window.analytics = sdkQuiet({ initialized: true, ready: function (fn) { sdkCall(fn); }, user: function () { return user; } },
      function () { return Promise.resolve({}); });
  }
  function installMixpanel() {
    if (window.mixpanel && !Array.isArray(window.mixpanel)) return;
    window.mixpanel = sdkQuiet({ __loaded: true, get_distinct_id: function () { return 'markview-simulated'; }, init: function () {},
      people: sdkQuiet(), loaded: true });
  }
  function installPostHog() {
    if (window.posthog && !Array.isArray(window.posthog)) return;
    window.posthog = sdkQuiet({ __loaded: true, onFeatureFlags: function (fn) { sdkCall(fn, [[], {}]); }, isFeatureEnabled: function () { return false; },
      getFeatureFlag: function () { return undefined; }, get_distinct_id: function () { return 'markview-simulated'; }, init: function () {} });
  }
  function installPlausible() {
    if (typeof window.plausible !== 'function') window.plausible = function () {};
  }

  function sdkAt(url, hosts, path) { return hosts.indexOf(url.hostname) >= 0 && path.test(url.pathname); }
  sdkRegister('recaptcha', 'reCAPTCHA — solved automatically, no token is verified',
    function (url) { return sdkAt(url, ['www.google.com', 'www.recaptcha.net'], /^\/recaptcha\/(api|enterprise)\.js$/); }, installRecaptcha);
  sdkRegister('google-tag', 'Google Tag Manager and gtag.js — nothing is sent',
    function (url) { return sdkAt(url, ['www.googletagmanager.com'], /^\/(gtag\/js|gtm\.js)$/); }, installGoogleTag);
  sdkRegister('google-analytics', 'Google Analytics (analytics.js) — nothing is sent',
    function (url) { return sdkAt(url, ['www.google-analytics.com', 'ssl.google-analytics.com'], /^\/(analytics|ga)\.js$/); }, installGoogleAnalytics);
  sdkRegister('segment', 'Segment — nothing is sent',
    function (url) { return sdkAt(url, ['cdn.segment.com'], /^\/(analytics\.js|analytics-next)\//); }, installSegment);
  sdkRegister('mixpanel', 'Mixpanel — nothing is sent',
    function (url) { return sdkAt(url, ['cdn.mxpnl.com', 'cdn.mixpanel.com'], /^\/libs\/mixpanel[\w.-]*\.js$/); }, installMixpanel);
  sdkRegister('posthog', 'PostHog — nothing is sent, no feature flag is on',
    function (url) { return /(^|\.)posthog\.com$/.test(url.hostname) && /^\/static\/[\w.-]+\.js$/.test(url.pathname); }, installPostHog);
  sdkRegister('plausible', 'Plausible — nothing is sent',
    function (url) { return sdkAt(url, ['plausible.io'], /^\/js\/[\w.-]+\.js$/); }, installPlausible);

  // MARK: Errors, build overlays, blocked resources, routes
})(window.__markviewStudioParts, __MARKVIEW_STUDIO_CONFIG__);
