import Foundation

/// The audit that runs inside the preview page.
extension PrototypeAudit {
    /// Defines `window.__mvAudit()`, which returns a promise of `{checked, skipped, problems: [{id, name, route, kind, sample, detail}]}`.
    /// Routes with parameters and the modal routes are skipped: they need a host or an argument. Text that every route shows
    /// is the shell, so a screen is measured by what it adds to it.
    static let script = #"""
    (function () {
      if (window.__mvAudit) return;
      var CHROME = 'header,nav,aside,footer,[role="navigation"],[role="banner"],[role="contentinfo"],[data-mv-chrome]';
      var SKIP = /^(script|style|noscript|template|head|link|meta|title)$/;
      var VISUAL = /^(img|svg|canvas|video|input|select|textarea|table|iframe|progress|meter)$/;
      var UNBUILT = /still being built|not (yet )?implemented|coming soon|not available yet|under construction|placeholder|\btodo\b|не реализован|в разработке/i;
      var LOADING = '.skeleton,[aria-busy="true"]';
      // A screen is reported as clipped when at least this much of its text is hidden by collapsed boxes and that is no less than what it shows.
      var CLIPPED_MIN = 150;

      function wait(ms) { return new Promise(function (resolve) { setTimeout(resolve, ms); }); }

      // Resolves once the page has been quiet for `quiet` ms, after at least `min` and at most `max` ms.
      function settle(min, quiet, max) {
        return new Promise(function (resolve) {
          var start = Date.now(), last = start;
          var observer = new MutationObserver(function () { last = Date.now(); });
          observer.observe(document.documentElement, { childList: true, subtree: true, characterData: true, attributes: true });
          (function tick() {
            var now = Date.now();
            if ((now - start >= min && now - last >= quiet) || now - start >= max) { observer.disconnect(); resolve(); }
            else setTimeout(tick, 60);
          })();
        });
      }

      function shown(el) {
        var style = getComputedStyle(el);
        if (style.display === 'none' || style.visibility === 'hidden') return false;
        return !el.hidden;
      }

      // A box that hides its overflow and has no height (or no width) shows nothing of what it holds, however much that is
      // (BUG-056); a box that is only short still scrolls or shows part of it. Things hidden on purpose are not reported.
      function collapsed(el) {
        var style = getComputedStyle(el);
        if (style.overflowX === 'visible' && style.overflowY === 'visible') return false;
        if (el.getAttribute('aria-hidden') === 'true' || el.inert) return false;
        var box = el.getBoundingClientRect();
        return box.height < 8 || box.width < 8;
      }

      function describe(el) {
        var classes = typeof el.className === 'string' ? el.className.trim().split(/\s+/).filter(Boolean).slice(0, 2) : [];
        return el.tagName.toLowerCase() + (el.id ? '#' + el.id : '') + (classes.length ? '.' + classes.join('.') : '');
      }

      // Where the height is lost: the box that clips, then its ancestors, up to the first one that is tall.
      function heights(el) {
        var parts = [];
        for (var node = el, n = 0; node && node !== document.body && n < 6; node = node.parentElement, n++) {
          var height = Math.round(node.getBoundingClientRect().height);
          parts.push(describe(node) + ' ' + height + 'px');
          if (height >= 200) break;
        }
        return parts.join(' < ');
      }

      // What the page shows now: its text chunks (flagged when they sit in the shell's chrome, or inside a collapsed box),
      // its visual elements outside the chrome and outside collapsed boxes, whether a loading indicator or an alert card is on screen.
      function inspect() {
        var chunks = [], visual = 0, loading = false, alertText = '';
        function walk(node, chrome, clip) {
          if (node.nodeType === 3) {
            var text = node.nodeValue.replace(/\s+/g, ' ').trim();
            if (text) chunks.push({ t: text, c: chrome, x: clip });
            return;
          }
          if (node.nodeType !== 1) return;
          var tag = node.tagName.toLowerCase();
          if (SKIP.test(tag) || node.id === 'mv-highlight' || !shown(node)) return;
          // A header, nav, aside or footer inside <main> belongs to the screen (a widget whose root is an <aside>, a page header, tabs),
          // not to the shell around it (BUG-064).
          var inChrome = chrome || (node.matches(CHROME) && !(node.closest && node.closest('main,[role="main"]')));
          if (!inChrome && !clip && collapsed(node)) clip = { heights: heights(node) };
          if (!inChrome) {
            if (VISUAL.test(tag) && !clip) visual++;
            if (node.matches(LOADING)) loading = true;
            if (node.matches('[role="status"]') && /load|загруз/i.test((node.getAttribute('aria-label') || '') + ' ' + node.textContent)) loading = true;
            if (node.matches('[role="alert"]') && !alertText) alertText = node.textContent.replace(/\s+/g, ' ').trim();
          }
          for (var child = node.firstChild; child; child = child.nextSibling) walk(child, inChrome, clip);
        }
        if (document.body) walk(document.body, false, null);
        return { chunks: chunks, visual: visual, loading: loading, alert: alertText };
      }

      async function run() {
        var plan = (window.App && Array.isArray(App.plan)) ? App.plan : [];
        var routes = plan.filter(function (s) {
          return s && typeof s.route === 'string' && s.route.charAt(0) === '/' && s.route.indexOf(':') < 0 && s.route.indexOf('/modals/') !== 0;
        });
        var origin = location.hash;
        var seen = [];
        for (var i = 0; i < routes.length; i++) {
          var target = '#' + routes[i].route;
          if (location.hash !== target) location.hash = target;
          await settle(500, 350, 4000);
          seen.push({ screen: routes[i], page: inspect() });
        }
        if (location.hash !== origin) { location.hash = origin; await wait(50); }

        // Text that most routes share belongs to the shell; with few routes only the chrome elements count. The chrome's own text is
        // left out of the count (BUG-064): a screen whose heading or button repeats a navigation label ("Studio", "Sign in" on a
        // sign-in gate) would otherwise be read as the shell and reported as blank.
        var counts = {}, minVisual = Infinity;
        seen.forEach(function (entry) {
          var once = {};
          entry.page.chunks.forEach(function (chunk) { if (!chunk.c) once[chunk.t] = true; });
          Object.keys(once).forEach(function (text) { counts[text] = (counts[text] || 0) + 1; });
          minVisual = Math.min(minVisual, entry.page.visual);
        });
        var many = seen.length >= 4, threshold = Math.max(3, Math.ceil(seen.length * 0.8));
        function shell(chunk) { return chunk.c || (many && counts[chunk.t] >= threshold); }

        var problems = [];
        seen.forEach(function (entry) {
          var page = entry.page;
          var mine = page.chunks.filter(function (chunk) { return !shell(chunk); });
          var own = mine.filter(function (chunk) { return !chunk.x; }).map(function (chunk) { return chunk.t; }).join(' ');
          var hidden = mine.filter(function (chunk) { return chunk.x; });
          var hiddenLength = hidden.reduce(function (sum, chunk) { return sum + chunk.t.length; }, 0);
          var visual = page.visual - (many ? minVisual : 0);
          var kind = '', sample = own, detail = '';
          if (page.loading) { kind = 'loading'; }
          else if (page.alert && own.length < 400) { kind = 'error'; sample = page.alert; }
          else if (hiddenLength >= CLIPPED_MIN && hiddenLength >= own.length) { kind = 'clipped'; sample = hidden[0].t; detail = hidden[0].x.heights; }
          else if (own.length === 0 && visual <= 0) { kind = 'blank'; }
          else if (own.length < 250 && visual <= 0 && UNBUILT.test(own)) { kind = 'unbuilt'; }
          if (kind) problems.push({ id: entry.screen.id || '', name: entry.screen.name || '', route: entry.screen.route, kind: kind, sample: sample.slice(0, 100), detail: detail.slice(0, 300) });
        });
        return { checked: seen.length, skipped: plan.length - routes.length, problems: problems };
      }

      window.__mvAudit = function () { return run(); };
    })();
    """#
}
