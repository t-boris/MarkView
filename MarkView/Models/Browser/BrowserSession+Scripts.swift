extension BrowserSession {
    static let consoleCaptureScript = #"""
    (function () {
      if (window.__mvConsole) return;
      var log = window.__mvConsole = [];
      function push(level, args) {
        try {
          var text = Array.prototype.map.call(args, function (a) {
            if (a instanceof Error) return a.stack || String(a);
            if (a && typeof a === 'object') { try { return JSON.stringify(a); } catch (e) { return String(a); } }
            return String(a);
          }).join(' ');
          log.push(level + ': ' + text.slice(0, 2000));
          if (log.length > 500) log.shift();
        } catch (e) {}
      }
      ['log', 'info', 'warn', 'error', 'debug'].forEach(function (level) {
        var original = console[level];
        console[level] = function () { push(level, arguments); return original.apply(console, arguments); };
      });
      window.addEventListener('error', function (e) { push('error', [e.message + ' (' + e.filename + ':' + e.lineno + ')']); });
      window.addEventListener('unhandledrejection', function (e) {
        push('error', ['Unhandled rejection: ' + ((e.reason && e.reason.stack) || e.reason)]);
      });
    })();
    """#

    static let electronStandInScript = #"""
    (function () {
      if (window.__markviewElectronStandIn) return;
      window.__markviewElectronStandIn = true;
      var warned = {};
      function standIn(path) {
        return new Proxy(function () {}, {
          get: function (_, key) {
            if (key === 'then') return undefined;
            if (key === Symbol.iterator) return function* () {};
            if (key === Symbol.toPrimitive) return function () { return ''; };
            if (typeof key === 'symbol') return undefined;
            return standIn(path + '.' + String(key));
          },
          apply: function () {
            if (!warned[path]) {
              warned[path] = true;
              console.warn('[MarkView web preview] ' + path + '() needs Electron; it does nothing in the browser.');
            }
            return standIn(path + '()');
          }
        });
      }
      ['electron', 'api', 'ipcRenderer', 'electronAPI', 'bridge', 'desktop'].forEach(function (name) {
        if (!(name in window)) window[name] = standIn('window.' + name);
      });
    })();
    """#
}
