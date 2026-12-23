import Foundation

/// The first half of app.js: elements, the user and permissions, feedback, loading and formatting.
extension PrototypeRuntime {
    static let appElementsJS = #"""
    /*
     * app.js: the prototype runtime, written by MarkView. Screens are files screens/<id>.js that call App.register.
     *
     * App.register({id, route, title, render(ctx)})
     *   route: the plan's hash route, such as '/tickets' or '/tickets/:id'. render(ctx) returns an element, an HTML
     *   string or a promise of either. ctx = {params, query, user, proto: {empty, error}, embedded, refresh()}.
     * App.h(tag, attrs, ...children) -> element. attrs: class (string or array), style (string or object), dataset,
     *   on<Event> handlers (onClick, onInput, onChange, onSubmit, onKeyDown...), value, checked, disabled, html (innerHTML),
     *   any other attribute. children: strings, numbers, elements, arrays; null, false and true are skipped.
     * App.navigate(path)            goes to a hash route: App.navigate('/tickets/' + id). Links may use href="#/tickets".
     * App.refresh()                 renders the current screen again (after a change made outside its own handlers).
     * App.toast(message, kind)      kind: 'info' (default), 'success', 'warning' or 'error'.
     * App.modal({title, body, actions, wide}) -> {close(), element}. body: element or HTML string. actions:
     *   [{label, kind: 'primary' | 'danger' | 'ghost', onClick(close)}]; an onClick returning false keeps the modal open;
     *   without actions a Close button is shown. Escape and a click outside close it.
     * App.confirm(message, {title, confirmLabel, danger}) -> Promise<boolean>.
     * App.load(fn) -> element: shows the skeleton for about 350 ms, then what fn() returns (element, string or promise).
     *   With "Force error state" on it shows an error card with Retry instead; use it for every list or detail load.
     * App.empty({title, text, action: {label, onClick}}) -> element of class "empty" for an empty list or search.
     * App.addStyles(css)            adds the screen's own CSS (once per call site; scope it under the screen's class).
     * App.user() -> {name, role}. App.roles -> the plan's role names. App.setRole(role).
     * App.allow(role, [permissions]) grants permissions to a role. App.can(permission) is true when the current role has
     *   it, or when no role was granted it at all. Declare the grants of your screen at the top of its file.
     * App.proto() -> {empty, error}: the Prototype menu's "Force empty state" and "Force error state". With empty on,
     *   DB.list and DB.all return nothing, so a list shows its empty state by itself.
     * App.format.date(value), .dateTime(value), .relative(value), .money(amount, currency), .number(n), .percent(n).
     * App.store(key[, value]) reads or writes a small piece of UI state that survives a reload (filters, tabs).
     * App.plan -> [{id, name, route, embedded, hosts}]. App.title. App.renderScreen(id, extra) -> element.
     *
     * The shell (header with the title, the "Signed in as" role switch and the Prototype menu, navigation built from the
     * plan, toasts and modals) uses the classes of styles.css: app-shell, app-header, app-title, app-nav, app-main,
     * btn btn-primary btn-ghost btn-danger, card card-header card-body, table, form field input select field-error,
     * badge, tabs tab is-active, toolbar, modal modal-card modal-actions, toast toast-<kind>, skeleton, empty, pagination.
     */
    (function () {
      'use strict';
      var App = window.App = window.App || {};
      var config = { title: document.title || 'Prototype', plan: [], roles: ['User'] };
      var screens = {}, order = [], grants = {}, started = false, token = 0, shell = null;
      var meta = document.querySelector('meta[name="mv-prototype"]');
      var prefix = 'mv-proto:' + (meta ? meta.content : location.pathname) + ':';
      var names = ['Alex Morgan', 'Priya Natarajan', 'Jonas Becker', 'Maria Santos', 'Kenji Watanabe', 'Lena Novak', 'Omar Haddad', 'Chloe Martin'];

      function read(key, fallback) {
        try { var value = localStorage.getItem(prefix + key); return value == null ? fallback : JSON.parse(value); } catch (e) { return fallback; }
      }
      function write(key, value) { try { localStorage.setItem(prefix + key, JSON.stringify(value)); } catch (e) {} }

      App.configure = function (options) {
        for (var name in options || {}) config[name] = options[name];
        config.plan = (config.plan || []).map(function (entry) {
          var route = String(entry.route || '/' + entry.id).replace(/^#/, '');
          if (route.charAt(0) !== '/') route = '/' + route;
          return { id: entry.id, name: entry.name || entry.id, route: route, embedded: !!entry.embedded, hosts: entry.hosts || [] };
        });
        if (!config.roles || !config.roles.length) config.roles = ['User'];
        App.plan = config.plan;
        App.title = config.title;
        App.roles = config.roles.slice();
      };
      App.configure({});

      // MARK: elements

      function append(element, child) {
        if (child == null || child === false || child === true) return;
        if (Array.isArray(child)) { child.forEach(function (item) { append(element, item); }); return; }
        if (child instanceof Node) { element.appendChild(child); return; }
        element.appendChild(document.createTextNode(String(child)));
      }
      App.h = function (tag, attrs) {
        var element = document.createElement(tag);
        var children = Array.prototype.slice.call(arguments, 2);
        if (attrs != null && (typeof attrs !== 'object' || attrs instanceof Node || Array.isArray(attrs))) { children.unshift(attrs); attrs = null; }
        append(element, children);
        Object.keys(attrs || {}).forEach(function (name) {
          var value = attrs[name];
          if (value == null || value === false) return;
          if (/^on[A-Z]/.test(name) && typeof value === 'function') { element.addEventListener(name.slice(2).toLowerCase(), value); return; }
          if (name === 'class' || name === 'className') { element.className = Array.isArray(value) ? value.filter(Boolean).join(' ') : String(value); return; }
          if (name === 'style' && typeof value === 'object') { Object.keys(value).forEach(function (key) { element.style[key] = value[key]; }); return; }
          if (name === 'dataset' && typeof value === 'object') { Object.keys(value).forEach(function (key) { element.dataset[key] = value[key]; }); return; }
          if (name === 'html') { element.innerHTML = value; return; }
          if (name === 'value') { element.value = value; if (tag !== 'textarea' && tag !== 'select') element.setAttribute('value', value); return; }
          if (name === 'checked' || name === 'selected') { element[name] = !!value; if (value) element.setAttribute(name, ''); return; }
          element.setAttribute(name, value === true ? '' : String(value));
        });
        return element;
      };
      var h = App.h;
      function toNode(result) {
        if (result instanceof Node) return result;
        var box = document.createElement('div');
        if (result != null) box.innerHTML = String(result);
        return box;
      }

      var addedStyles = {};
      App.addStyles = function (css) {
        if (!css || addedStyles[css]) return;
        addedStyles[css] = true;
        var style = document.createElement('style');
        style.textContent = css;
        document.head.appendChild(style);
      };

      // An error inside a screen is shown in its place and reported with the screen's own file and line.
      function report(error) {
        if (window.console) console.error(error);
        var stack = String(error && error.stack || '');
        var frame = /((?:[a-z]+:\/\/[^\s)]*?)?[^\s(@]*\.js):(\d+)(?::(\d+))?/.exec(stack.split('\n').filter(function (line) { return !/\/app\.js:/.test(line); })[0] || stack) || [];
        try {
          window.dispatchEvent(new ErrorEvent('error', { message: (error && error.name ? error.name + ': ' : '') + (error && error.message || String(error)),
            filename: frame[1] || '', lineno: frame[2] ? Number(frame[2]) : 0, colno: frame[3] ? Number(frame[3]) : 0, error: error }));
        } catch (e) {}
      }
      function failure(error) {
        return h('div', { class: 'card error-card', role: 'alert' },
          h('div', { class: 'card-body' }, h('strong', null, 'This screen failed to render.'), h('p', null, String(error && error.message || error))));
      }
      function show(host, produce, mine) {
        var result;
        try { result = produce(); } catch (error) { host.appendChild(failure(error)); report(error); return; }
        if (result && typeof result.then === 'function') {
          var hold = skeleton();
          host.appendChild(hold);
          result.then(function (value) {
            if (mine != null && mine !== token) return;
            if (hold.parentNode) hold.parentNode.replaceChild(toNode(value), hold);
          }, function (error) {
            if (hold.parentNode) hold.parentNode.replaceChild(failure(error), hold);
            report(error);
          });
        } else {
          host.appendChild(toNode(result));
        }
      }

      // MARK: user, permissions and the Prototype menu

      var proto = read('proto', { empty: false, error: false });
      App.proto = function () { return { empty: !!proto.empty, error: !!proto.error }; };
      var role = read('role', null);
      App.user = function () {
        var current = config.roles.indexOf(role) >= 0 ? role : config.roles[0];
        return { name: names[Math.max(0, config.roles.indexOf(current)) % names.length], role: current };
      };
      App.setRole = function (next) { role = next; write('role', next); syncShell(); App.refresh(); };
      App.allow = function (who, permissions) {
        (Array.isArray(permissions) ? permissions : [permissions]).forEach(function (permission) {
          (grants[permission] = grants[permission] || {})[who] = true;
        });
      };
      App.can = function (permission) {
        var granted = grants[permission];
        if (!granted || !Object.keys(granted).length) return true;
        return !!granted[App.user().role];
      };

      App.store = function (key, value) {
        if (arguments.length > 1) { write('ui:' + key, value); return value; }
        return read('ui:' + key, undefined);
      };

      // MARK: feedback

      App.toast = function (message, kind) {
        var host = document.querySelector('.app-toasts');
        if (!host) { host = h('div', { class: 'app-toasts', 'aria-live': 'polite', 'data-mv-chrome': '' }); document.body.appendChild(host); }
        var item = h('div', { class: 'toast toast-' + (kind || 'info'), role: kind === 'error' ? 'alert' : 'status' }, String(message));
        host.appendChild(item);
        setTimeout(function () { item.classList.add('is-leaving'); setTimeout(function () { item.remove(); }, 250); }, kind === 'error' ? 5000 : 3200);
      };

      var modals = [];
      App.modal = function (options) {
        options = options || {};
        var overlay, card;
        function close() {
          if (!overlay.parentNode) return;
          overlay.remove();
          modals = modals.filter(function (entry) { return entry !== close; });
          if (options.onClose) options.onClose();
        }
        var actions = (options.actions && options.actions.length ? options.actions : [{ label: 'Close', kind: 'ghost' }]).map(function (action) {
          return h('button', { type: 'button', class: 'btn ' + (action.kind ? 'btn-' + action.kind : ''), disabled: action.disabled,
            onClick: function () { var keep = action.onClick ? action.onClick(close) : undefined; if (keep !== false) close(); } }, action.label);
        });
        var body = h('div', { class: 'modal-body' }, options.body instanceof Node ? options.body : toNode(options.body == null ? '' : options.body));
        card = h('div', { class: 'modal-card' + (options.wide ? ' modal-wide' : ''), role: 'dialog', 'aria-modal': 'true', 'aria-label': options.title || 'Dialog' },
          options.title ? h('div', { class: 'modal-header card-header' }, h('h2', null, options.title)) : null,
          body, h('div', { class: 'modal-actions' }, actions));
        overlay = h('div', { class: 'modal', onClick: function (event) { if (event.target === overlay) close(); } }, card);
        document.body.appendChild(overlay);
        modals.push(close);
        var focus = card.querySelector('input, select, textarea, .btn-primary, button');
        if (focus) setTimeout(function () { focus.focus(); }, 0);
        return { close: close, element: card };
      };
      App.confirm = function (message, options) {
        options = options || {};
        return new Promise(function (resolve) {
          var answered = false;
          App.modal({ title: options.title || 'Please confirm', body: h('p', null, message),
            onClose: function () { if (!answered) resolve(false); },
            actions: [{ label: 'Cancel', kind: 'ghost' },
                      { label: options.confirmLabel || 'Confirm', kind: options.danger ? 'danger' : 'primary', onClick: function () { answered = true; resolve(true); } }] });
        });
      };

      function skeleton() {
        return h('div', { class: 'skeleton-group', 'aria-busy': 'true', 'aria-label': 'Loading' },
          h('div', { class: 'skeleton skeleton-title' }), h('div', { class: 'skeleton' }), h('div', { class: 'skeleton' }), h('div', { class: 'skeleton skeleton-short' }));
      }
      App.load = function (fn) {
        var box = h('div', { class: 'app-load' });
        function run() {
          box.innerHTML = '';
          var hold = skeleton();
          box.appendChild(hold);
          var mine = token;
          setTimeout(function () {
            if (mine !== token && !box.isConnected) return;
            box.innerHTML = '';
            if (proto.error) {
              box.appendChild(h('div', { class: 'card error-card', role: 'alert' }, h('div', { class: 'card-body' },
                h('strong', null, 'Something went wrong while loading.'), h('p', null, 'The service did not answer. Try again in a moment.'),
                h('button', { type: 'button', class: 'btn btn-primary', onClick: run }, 'Retry'))));
              return;
            }
            show(box, fn, null);
          }, 350);
        }
        run();
        return box;
      };
      App.empty = function (options) {
        options = options || {};
        return h('div', { class: 'empty' }, h('strong', { class: 'empty-title' }, options.title || 'Nothing here yet'),
          options.text ? h('p', null, options.text) : null,
          options.action ? h('button', { type: 'button', class: 'btn btn-primary', onClick: options.action.onClick }, options.action.label) : null);
      };

      function date(value) { var d = value instanceof Date ? value : new Date(value); return isNaN(d) ? String(value == null ? '' : value) : d; }
      App.format = {
        date: function (value) { var d = date(value); return d instanceof Date ? d.toLocaleDateString(undefined, { year: 'numeric', month: 'short', day: 'numeric' }) : d; },
        dateTime: function (value) { var d = date(value); return d instanceof Date ? d.toLocaleString(undefined, { year: 'numeric', month: 'short', day: 'numeric', hour: '2-digit', minute: '2-digit' }) : d; },
        relative: function (value) {
          var d = date(value); if (!(d instanceof Date)) return d;
          var minutes = Math.round((d - Date.now()) / 60000), abs = Math.abs(minutes);
          var rtf = window.Intl && Intl.RelativeTimeFormat ? new Intl.RelativeTimeFormat(undefined, { numeric: 'auto' }) : null;
          if (!rtf) return App.format.dateTime(d);
          if (abs < 60) return rtf.format(minutes, 'minute');
          if (abs < 1440) return rtf.format(Math.round(minutes / 60), 'hour');
          if (abs < 43200) return rtf.format(Math.round(minutes / 1440), 'day');
          return App.format.date(d);
        },
        money: function (amount, currency) {
          try { return new Intl.NumberFormat(undefined, { style: 'currency', currency: currency || 'USD' }).format(Number(amount) || 0); }
          catch (e) { return (Number(amount) || 0).toFixed(2) + ' ' + (currency || ''); }
        },
        number: function (n) { return new Intl.NumberFormat().format(Number(n) || 0); },
        percent: function (n) { return new Intl.NumberFormat(undefined, { style: 'percent', maximumFractionDigits: 1 }).format(Number(n) || 0); }
      };

    """#
}
