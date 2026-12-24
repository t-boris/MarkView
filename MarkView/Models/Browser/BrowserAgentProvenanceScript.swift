import Foundation

extension BrowserAgentExecutor.Scripts {
    /// Propagates causal provenance across async callbacks (`setTimeout`, `Promise.then`, `requestAnimationFrame`,
    /// `queueMicrotask`) so delayed automated `window.open` / `target="_blank"` requests stay in the background even
    /// after the tool returns and the user selects the tab, while manual clicks retain foreground behavior (DEC-001, DEC-002).
    static func provenance(token: String) -> String {
        provenanceTemplate.replacingOccurrences(of: "__MV_PROVENANCE_TOKEN__", with: token)
    }

    private static let provenanceTemplate = #"""
    (function () {
      if (window.__mvProvenanceInstalled) return;
      window.__mvProvenanceInstalled = true;
      var PREFIX = '__mv_cause___MV_PROVENANCE_TOKEN__:';
      var currentCause = null;
      var autoAsyncDepth = 0;
      var manualDepth = 0;
      var savedBeforeManual = null;
      var nativePrompt = window.prompt;
      var origThen = Promise.prototype.then;
      function effectiveCause() {
        if (currentCause) return currentCause;
        return autoAsyncDepth > 0 ? 'auto' : null;
      }
      function signalAuto() {
        try { nativePrompt.call(window, PREFIX + 'auto', ''); } catch (e) {}
      }
      function runWithCause(cause, fn, thisArg, args) {
        var prev = currentCause;
        currentCause = cause;
        try { return fn.apply(thisArg, args); }
        finally { currentCause = prev; }
      }
      function wrapCallback(cb) {
        if (typeof cb !== 'function') return cb;
        var captured = effectiveCause();
        if (!captured) return cb;
        return function () { return runWithCause(captured, cb, this, arguments); };
      }
      ['pointerdown', 'mousedown', 'mouseup', 'click', 'auxclick', 'keydown', 'submit'].forEach(function (type) {
        window.addEventListener(type, function (e) {
          if (e && e.isTrusted) {
            if (manualDepth === 0) savedBeforeManual = currentCause;
            manualDepth++;
            currentCause = 'manual';
            origThen.call(Promise.resolve(), function () {
              manualDepth = Math.max(0, manualDepth - 1);
              if (manualDepth === 0) { currentCause = savedBeforeManual; savedBeforeManual = null; }
            });
          }
        }, true);
      });
      var origSetTimeout = window.setTimeout;
      window.setTimeout = function (fn) {
        var args = Array.prototype.slice.call(arguments);
        if (typeof fn === 'function') args[0] = wrapCallback(fn);
        return origSetTimeout.apply(this, args);
      };
      var origSetInterval = window.setInterval;
      window.setInterval = function (fn) {
        var args = Array.prototype.slice.call(arguments);
        if (typeof fn === 'function') args[0] = wrapCallback(fn);
        return origSetInterval.apply(this, args);
      };
      if (typeof window.requestAnimationFrame === 'function') {
        var origRAF = window.requestAnimationFrame;
        window.requestAnimationFrame = function (fn) {
          return origRAF.call(this, wrapCallback(fn));
        };
      }
      if (typeof window.queueMicrotask === 'function') {
        var origQM = window.queueMicrotask;
        window.queueMicrotask = function (fn) {
          return origQM.call(this, wrapCallback(fn));
        };
      }
      Promise.prototype.then = function (onFulfilled, onRejected) {
        return origThen.call(this, wrapCallback(onFulfilled), wrapCallback(onRejected));
      };
      var origOpen = window.open;
      window.open = function () {
        if (effectiveCause() === 'auto') signalAuto();
        return origOpen.apply(this, arguments);
      };
      window.addEventListener('click', function (e) {
        try {
          var el = e.target && e.target.closest ? e.target.closest('a[href],area[href]') : null;
          if (!el) return;
          var target = (el.getAttribute('target') || '').trim().toLowerCase();
          if (target && target !== '_self' && target !== '_parent' && target !== '_top') {
            if (!e.isTrusted || effectiveCause() === 'auto') signalAuto();
          }
        } catch (err) {}
      }, true);
      window.addEventListener('submit', function (e) {
        try {
          var form = e.target;
          var target = form && form.getAttribute ? (form.getAttribute('target') || '').trim().toLowerCase() : '';
          if (target && target !== '_self' && target !== '_parent' && target !== '_top') {
            if (!e.isTrusted || effectiveCause() === 'auto') signalAuto();
          }
        } catch (err) {}
      }, true);
      Object.defineProperty(window, '__mvRunAutomated', {
        value: function (fn) {
          var prev = currentCause;
          currentCause = 'auto';
          try {
            var res = fn();
            if (res && typeof res.then === 'function') {
              autoAsyncDepth++;
              currentCause = prev;
              var done = function () { autoAsyncDepth = Math.max(0, autoAsyncDepth - 1); };
              origThen.call(res, done, done);
              return res;
            }
            currentCause = prev;
            return res;
          } catch (e) {
            currentCause = prev;
            throw e;
          }
        },
        configurable: false, enumerable: false, writable: false
      });
    })();
    """#
}
