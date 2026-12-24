import Foundation

/// The second half of app.js: routing and the shell.
extension PrototypeRuntime {
    static let appNavigationJS = #"""
      // MARK: routing

      function match(route, path) {
        var want = route.split('/').filter(Boolean), have = path.split('/').filter(Boolean);
        if (want.length !== have.length) return null;
        var params = {};
        for (var i = 0; i < want.length; i++) {
          if (want[i].charAt(0) === ':') params[want[i].slice(1)] = decodeURIComponent(have[i]);
          else if (want[i] !== have[i]) return null;
        }
        return params;
      }
      function location_() {
        var hash = location.hash.replace(/^#/, '');
        var at = hash.indexOf('?'), path = at < 0 ? hash : hash.slice(0, at), query = {};
        if (at >= 0) new URLSearchParams(hash.slice(at + 1)).forEach(function (value, key) { query[key] = value; });
        return { path: path || '/', query: query };
      }
      // The registered screen whose route fits the path best (fewest parameters), else the planned entry that is not built yet.
      function resolve(path) {
        var best = null;
        order.forEach(function (id) {
          var params = match(screens[id].route, path);
          var weight = (screens[id].route.match(/:/g) || []).length;
          if (params && (!best || weight < best.weight)) best = { screen: screens[id], params: params, weight: weight };
        });
        if (best) return best;
        for (var i = 0; i < config.plan.length; i++) {
          var params = match(config.plan[i].route, path);
          if (params) return { planned: config.plan[i], params: params };
        }
        return null;
      }
      function navigable() { return config.plan.filter(function (entry) { return !entry.embedded; }); }
      function firstRoute() {
        var entries = navigable().filter(function (entry) { return entry.route.indexOf(':') < 0; });
        if (entries.length) return entries[0].route;
        return order.length ? screens[order[0]].route : null;
      }
      function context(screen, params, query, embedded) {
        return { params: params || {}, query: query || {}, user: App.user(), proto: App.proto(), embedded: !!embedded, refresh: App.refresh, screen: screen.id };
      }

      App.register = function (screen) {
        if (!screen || !screen.id) return;
        var planned = config.plan.filter(function (entry) { return entry.id === screen.id; })[0];
        var route = String(screen.route || (planned && planned.route) || '/' + screen.id).replace(/^#/, '');
        screen.route = route.charAt(0) === '/' ? route : '/' + route;
        screen.title = screen.title || (planned && planned.name) || screen.id;
        if (!screens[screen.id]) order.push(screen.id);
        screens[screen.id] = screen;
        if (started) App.refresh();
      };
      App.navigate = function (path) {
        path = String(path || '/').replace(/^#/, '');
        if (location.hash === '#' + path) App.refresh(); else location.hash = path;
      };
      App.refresh = function () {
        if (!started) return;
        var main = document.querySelector('.app-main');
        if (!main) return;
        var here = location_();
        var found = resolve(here.path);
        if (!found) {
          var first = firstRoute();
          if (first && first !== here.path) { location.replace('#' + first); return; }
        }
        var mine = ++token;
        highlight(here.path);
        while (modals.length) modals[modals.length - 1]();
        main.innerHTML = '';
        main.scrollTop = 0;
        if (!found || !found.screen) {
          var entry = found && found.planned;
          main.appendChild(h('div', { class: 'empty app-pending' }, h('strong', { class: 'empty-title' }, entry ? entry.name : 'Unknown page'),
            h('p', null, entry ? 'This screen is still being built.' : 'There is no screen at ' + here.path + '.')));
          return;
        }
        document.title = found.screen.title + ' · ' + config.title;
        main.dataset.screen = found.screen.id;
        show(main, function () { return found.screen.render(context(found.screen, found.params, here.query, false)); }, mine);
      };
      App.renderScreen = function (id, extra) {
        var box = h('div', { class: 'app-embedded', 'data-screen': id });
        var screen = screens[id];
        if (!screen) {
          var entry = config.plan.filter(function (item) { return item.id === id; })[0];
          box.appendChild(h('div', { class: 'empty app-pending' }, h('strong', { class: 'empty-title' }, entry ? entry.name : id), h('p', null, 'This part is still being built.')));
          return box;
        }
        var ctx = context(screen, {}, {}, true);
        for (var key in extra || {}) ctx[key] = extra[key];
        show(box, function () { return screen.render(ctx); }, null);
        return box;
      };

      // MARK: shell

      function highlight(path) {
        if (!shell) return;
        var best = null;
        Array.prototype.forEach.call(shell.querySelectorAll('.app-nav a'), function (link) {
          link.classList.remove('is-active');
          link.removeAttribute('aria-current');
          var route = link.getAttribute('href').slice(1);
          var fits = route === path || (route !== '/' && path.indexOf(route + '/') === 0);
          if (fits && (!best || route.length > best.getAttribute('href').length - 1)) best = link;
        });
        if (best) { best.classList.add('is-active'); best.setAttribute('aria-current', 'page'); }
        shell.classList.remove('nav-open');
      }
      function syncShell() {
        if (!shell) return;
        var select = shell.querySelector('.app-role select');
        if (select) select.value = App.user().role;
        shell.querySelector('.app-proto-empty').checked = !!proto.empty;
        shell.querySelector('.app-proto-error').checked = !!proto.error;
        shell.classList.toggle('is-forced', !!(proto.empty || proto.error));
      }
      function buildShell() {
        var entries = navigable().filter(function (entry) { return entry.route.indexOf(':') < 0; });
        var solo = navigable().length <= 1;
        var menu = h('div', { class: 'app-proto-menu card', role: 'menu', hidden: true },
          h('label', { class: 'app-proto-option' }, h('input', { type: 'checkbox', class: 'app-proto-empty', onChange: function (event) { proto.empty = event.target.checked; write('proto', proto); syncShell(); App.refresh(); } }), ' Force empty state'),
          h('label', { class: 'app-proto-option' }, h('input', { type: 'checkbox', class: 'app-proto-error', onChange: function (event) { proto.error = event.target.checked; write('proto', proto); syncShell(); App.refresh(); } }), ' Force error state'),
          h('button', { type: 'button', class: 'btn btn-ghost', onClick: function () {
            if (window.DB && DB.reset) DB.reset();
            menu.hidden = true;
            App.refresh();
            App.toast('The demo data was reset.', 'success');
          } }, 'Reset demo data'));
        var toggle = h('button', { type: 'button', class: 'btn btn-ghost app-proto-toggle', 'aria-haspopup': 'true', onClick: function (event) { event.stopPropagation(); menu.hidden = !menu.hidden; } }, 'Prototype ▾');
        document.addEventListener('click', function (event) { if (!menu.hidden && !menu.contains(event.target) && event.target !== toggle) menu.hidden = true; });
        var roleSwitch = config.roles.length > 1
          ? h('label', { class: 'app-role' }, h('span', null, 'Signed in as '),
              h('select', { class: 'select', onChange: function (event) { App.setRole(event.target.value); } },
                config.roles.map(function (name) { return h('option', { value: name }, name); })))
          : h('span', { class: 'app-role' }, App.user().name);
        var header = h('header', { class: 'app-header toolbar' },
          solo ? null : h('button', { type: 'button', class: 'app-menu-toggle', 'aria-label': 'Menu', onClick: function () { shell.classList.toggle('nav-open'); } }, '☰'),
          h('a', { class: 'app-title', href: '#' + (firstRoute() || '/') }, config.title),
          h('div', { class: 'app-header-tools' }, roleSwitch, h('div', { class: 'app-proto' }, toggle, menu)));
        var nav = solo ? null : h('nav', { class: 'app-nav', 'aria-label': 'Screens' },
          entries.map(function (entry) { return h('a', { href: '#' + entry.route }, entry.name); }));
        shell = h('div', { class: 'app-shell' + (solo ? ' app-solo' : '') }, header,
          h('div', { class: 'app-body' }, nav, h('main', { class: 'app-main', id: 'main' })));
        var root = document.getElementById('app') || document.body.appendChild(h('div', { id: 'app' }));
        root.innerHTML = '';
        root.appendChild(shell);
        syncShell();
      }

      // Layout only, at zero specificity: styles.css decides every look.
      var base = [
        ':where(.app-shell){min-height:100vh;display:flex;flex-direction:column}',
        ':where(.app-header){display:flex;align-items:center;gap:12px;padding:8px 16px}',
        ':where(.app-title){font-weight:600;text-decoration:none;color:inherit}',
        ':where(.app-header-tools){margin-left:auto;display:flex;align-items:center;gap:8px}',
        ':where(.app-body){flex:1;display:flex;min-height:0}',
        ':where(.app-nav){width:220px;flex:none;overflow:auto;display:flex;flex-direction:column}',
        ':where(.app-nav a){display:block;padding:8px 16px;text-decoration:none;color:inherit}',
        ':where(.app-main){flex:1;min-width:0;overflow:auto;padding:24px}',
        ':where(.app-solo .app-main){padding:0}',
        ':where(.app-proto){position:relative}',
        ':where(.app-proto-menu){position:absolute;right:0;top:calc(100% + 4px);z-index:60;min-width:220px;display:flex;flex-direction:column;gap:8px;padding:12px;background:Canvas;color:CanvasText;border:1px solid rgba(127,127,127,.3);border-radius:8px;box-shadow:0 8px 24px rgba(0,0,0,.18)}',
        '.app-proto-menu[hidden]{display:none}',
        ':where(.app-toasts){position:fixed;right:16px;bottom:16px;z-index:100;display:flex;flex-direction:column;gap:8px;max-width:360px}',
        ':where(.toast){padding:10px 14px;border-radius:8px;background:#222;color:#fff;box-shadow:0 6px 18px rgba(0,0,0,.2);transition:opacity .25s}',
        ':where(.toast.is-leaving){opacity:0}',
        ':where(.modal){position:fixed;inset:0;z-index:90;display:flex;align-items:center;justify-content:center;padding:16px;background:rgba(0,0,0,.45)}',
        ':where(.modal-card){width:100%;max-width:560px;max-height:90vh;overflow:auto;background:Canvas;color:CanvasText;border-radius:10px}',
        ':where(.modal-card.modal-wide){max-width:880px}',
        ':where(.modal-header, .modal-body){padding:16px 20px}',
        ':where(.modal-actions){display:flex;justify-content:flex-end;gap:8px;padding:12px 20px}',
        ':where(.skeleton){height:14px;margin:10px 0;border-radius:4px;background:linear-gradient(90deg,rgba(127,127,127,.12),rgba(127,127,127,.28),rgba(127,127,127,.12));background-size:200% 100%;animation:mv-skeleton 1.2s linear infinite}',
        ':where(.skeleton-title){height:22px;width:40%}',
        ':where(.skeleton-short){width:60%}',
        '@keyframes mv-skeleton{to{background-position:-200% 0}}',
        ':where(.empty){text-align:center;padding:40px 16px}',
        ':where(.app-menu-toggle){display:none;background:none;border:0;font-size:20px;cursor:pointer;color:inherit}',
        '@media (max-width:760px){:where(.app-menu-toggle){display:inline-block}:where(.app-nav){position:fixed;top:0;bottom:0;left:0;z-index:80;background:Canvas;transform:translateX(-100%);transition:transform .2s}:where(.app-shell.nav-open .app-nav){transform:none}:where(.app-role span){display:none}}'
      ].join('\n');

      App.start = function () {
        if (started) return;
        started = true;
        var style = document.createElement('style');
        style.textContent = base;
        document.head.insertBefore(style, document.head.firstChild);
        buildShell();
        window.addEventListener('hashchange', App.refresh);
        document.addEventListener('keydown', function (event) { if (event.key === 'Escape' && modals.length) modals[modals.length - 1](); });
        if (window.DB && DB.on) DB.on(function () { syncShell(); });
        App.refresh();
      };
    })();

    """#
}
