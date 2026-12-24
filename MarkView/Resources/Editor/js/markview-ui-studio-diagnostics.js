// UI Studio page runtime: errors, the build error overlay, route changes and typing.
(function (A, config) {
  'use strict';
  if (!A.ready) return;   // no configuration, already installed, or no bridge to MarkView (the first part returned early)
  const { activateStandIn, noteActivity, notify, realReportError, realSetTimeout, report, sameServer } = A;
  Object.assign(A, { overlayText });

  // Errors the application hands to console.error or reportError (BUG-079). React and most frameworks pass the Error
  // object itself. WebKit hides the message and stack of an uncaught error thrown by a script of another origin or by a
  // script without an address: the error event only says "Script error.". What the application logged is then the
  // readable account of the crash.
  var lastLogged = null;
  function errorText(value) {
    if (!value || typeof value !== 'object') return null;
    var message = value.message, stack = value.stack;
    if (typeof message !== 'string' || typeof stack !== 'string') return null;
    var name = typeof value.name === 'string' && value.name ? value.name : 'Error';
    var head = name + ': ' + message;
    return (stack.indexOf(head) === 0 ? stack : head + '\n' + stack).slice(0, 4000);
  }
  function noteLogged(value, how) {
    var text = errorText(value);
    if (!text) return;
    lastLogged = { at: performance.now(), text: text };
    report('logged', how + ': ' + text);
  }
  // The first error object among console.error's arguments is noted. Reading it can throw (a getter of the page): then
  // nothing is noted and the call goes through to the console as it was made.
  function noteFirstError(values) {
    try {
      for (var i = 0; i < values.length; i++) {
        if (errorText(values[i])) { noteLogged(values[i], 'console.error'); break; }
      }
    } catch (failure) {
      console.warn('MarkView UI Studio: a logged value could not be read.');
    }
  }
  if (window.console && typeof console.error === 'function') {
    var realConsoleError = console.error;
    console.error = function () {
      noteFirstError(arguments);
      return realConsoleError.apply(this, arguments);
    };
  }

  if (realReportError) {
    window.reportError = function (error) {
      try { noteLogged(error, 'reportError'); } catch (failure) { console.warn('MarkView UI Studio: a reported error could not be read.'); }
      return realReportError.apply(this, arguments);
    };
  }

  window.addEventListener('error', function (event) {
    var target = event.target;
    if (target && target !== window && target.tagName) {
      var source = target.currentSrc || target.src || target.href || '';
      if (source && !sameServer(source)) {
        // A script of a registered SDK gets its stand-in and its `load` event instead of the page's `error` handlers.
        if (target.tagName === 'SCRIPT' && activateStandIn(target, source)) { event.stopImmediatePropagation(); return; }
        report('blocked', target.tagName.toLowerCase() + ' ' + source, source);
      }
      return;
    }
    var where = event.filename ? ' (' + event.filename + ':' + event.lineno + ':' + event.colno + ')' : '';
    var stack = event.error && event.error.stack ? '\n' + String(event.error.stack).slice(0, 4000) : '';
    var hidden = /^Script error\.?$/.test(String(event.message || '')) && !event.filename && !event.error;
    if (!hidden) return report('runtimeError', (event.message || 'Error') + where + stack);
    // React and others log the Error just before or just after it is thrown: wait a moment and attach what was logged.
    var thrownAt = performance.now();
    realSetTimeout(function () {
      var logged = lastLogged && Math.abs(lastLogged.at - thrownAt) < 3000 ? lastLogged.text : '';
      report('runtimeError', 'Script error. WebKit hides the message and stack of this error: it was thrown by a script of '
        + 'another origin or one without an address.' + (logged ? '\nThe application logged just then:\n' + logged
        : ' The application logged no Error object with it.'));
    }, 400);
  }, true);

  window.addEventListener('unhandledrejection', function (event) {
    var reason = event.reason;
    // WebKit's stack has no message line ("@http://host/app.js:7:89"), so an Error is described with its name and message first
    // (REQ-017: Fix data reads the message).
    report('runtimeError', 'Unhandled rejection: ' + (errorText(reason) || String((reason && (reason.stack || reason.message)) || reason).slice(0, 4000)));
  });

  var buildError = '';
  function viteOverlayText(vite) {
    var root = vite.shadowRoot;
    var message = root && (root.querySelector('.message') || root.querySelector('.window'));
    return 'Vite: ' + ((message || root || vite).textContent || 'build error').trim();
  }
  function webpackOverlayText(webpack) {
    try { return 'webpack: ' + (webpack.contentDocument.body.innerText || 'build error').trim(); } catch (error) { return 'webpack: build error'; }
  }
  // Next.js shows every issue in the same dialog and names its kind in the label: "Build Error" ("Failed to compile"
  // before Next 15) is a build failure; "Console Error", "Runtime Error", "Recoverable Error", "Blocking Route"… are
  // issues of a page that built.
  function nextOverlayText() {
    var next = document.querySelector('nextjs-portal');
    if (!next || !next.shadowRoot) return '';
    var label = next.shadowRoot.querySelector('#nextjs__container_errors_label, #nextjs__container_build_error_label');
    if (!label || !/^\s*(build error|failed to compile)/i.test(label.textContent || '')) return '';
    var dialog = next.shadowRoot.querySelector('[data-nextjs-dialog], [data-nextjs-error-overlay]');
    return 'Next.js: ' + ((dialog || label).textContent || 'build error').trim();
  }
  function overlayText() {
    var vite = document.querySelector('vite-error-overlay');
    if (vite) return viteOverlayText(vite);
    var webpack = document.getElementById('webpack-dev-server-client-overlay');
    if (webpack) return webpackOverlayText(webpack);
    return nextOverlayText();
  }

  // Sent on every change, not deduplicated: an empty detail tells the app the build error is gone,
  // and the same error coming back must be reported again.
  function checkOverlay() {
    var text = overlayText().slice(0, 8000);
    if (text === buildError) return;
    buildError = text;
    notify('buildError', text);
  }
  var watchedPortal = null;
  function watchOverlays() {
    var observer = new MutationObserver(check);
    function check() {
      // Next.js opens and closes its dialog inside the shadow root of a portal that stays on the page.
      var portal = document.querySelector('nextjs-portal');
      if (portal && portal.shadowRoot && portal !== watchedPortal) {
        watchedPortal = portal;
        observer.observe(portal.shadowRoot, { childList: true, subtree: true });
      }
      checkOverlay();
    }
    if (document.body) observer.observe(document.body, { childList: true });
    observer.observe(document.documentElement, { childList: true });
    check();
  }
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', watchOverlays); else watchOverlays();

  ['pushState', 'replaceState'].forEach(function (name) {
    var real = history[name];
    history[name] = function () {
      var result = real.apply(this, arguments);
      noteActivity();
      notify('route', location.pathname + location.search + location.hash);
      return result;
    };
  });
  window.addEventListener('popstate', function () { noteActivity(); notify('route', location.pathname + location.search + location.hash); });
  window.addEventListener('hashchange', function () { noteActivity(); notify('route', location.pathname + location.search + location.hash); });

  // The address the person last typed into the page at (BUG-074): an automatic reload for simulation rules that arrived
  // late would lose that text, so MarkView asks before reloading.
  A.typedOn = null;
  document.addEventListener('input', function (event) { if (event.isTrusted) A.typedOn = location.pathname + location.search; }, true);

  // MARK: Selection overlay
})(window.__markviewStudioParts, __MARKVIEW_STUDIO_CONFIG__);
