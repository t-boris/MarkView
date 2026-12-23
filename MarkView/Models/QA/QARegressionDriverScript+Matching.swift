import Foundation

// Resolving a locator (and its frame) to the elements it matches.

extension QARegressionDriverScript {
    static let matching = #"""
    function resolveContext(loc) {
      let doc = document;
      let win = window;
      let frameOffsetX = 0;
      let frameOffsetY = 0;
      let inFrame = false;
      const fsel = loc && loc.frameSelector ? String(loc.frameSelector).trim() : '';
      if (fsel) {
        let frameEl = null;
        try {
          frameEl = document.querySelector(fsel);
        } catch (e) {
          return { error: 'Invalid frame selector "' + fsel + '": ' + e.message };
        }
        if (!frameEl) {
          return { error: 'Frame not found for selector "' + fsel + '".' };
        }
        let frameDoc = null;
        try {
          frameDoc = frameEl.contentDocument;
        } catch (e) {
          return { error: 'Cannot access cross-origin frame "' + fsel + '".' };
        }
        if (!frameDoc) {
          return { error: 'Frame "' + fsel + '" has no accessible document.' };
        }
        const fr = frameEl.getBoundingClientRect();
        frameOffsetX = fr.left + (frameEl.clientLeft || 0);
        frameOffsetY = fr.top + (frameEl.clientTop || 0);
        doc = frameDoc;
        win = frameEl.contentWindow || window;
        inFrame = true;
      }
      return { doc, win, frameOffsetX, frameOffsetY, inFrame };
    }

    function findMatches(loc, allowHiddenFileInput) {
      const ctx = resolveContext(loc);
      if (ctx.error) return { status: 'error', message: ctx.error };
      const { doc, win } = ctx;

      function isVisible(el) {
        if (!el || !el.isConnected) return false;
        const view = (el.ownerDocument && el.ownerDocument.defaultView) || win;
        const style = view.getComputedStyle(el);
        if (!style || style.display === 'none' || style.visibility === 'hidden' || style.visibility === 'collapse') return false;
        const rect = el.getBoundingClientRect();
        return rect.width > 0 && rect.height > 0;
      }

      function isMatchVisible(el) {
        if (isVisible(el)) return true;
        if (allowHiddenFileInput && el.tagName === 'INPUT' && (el.type || '').toLowerCase() === 'file') {
          return el.isConnected;
        }
        return false;
      }

      const strategy = String(loc.strategy || '');
      const value = String(loc.value ?? '');
      const exact = Boolean(loc.exact);
      let matches = [];

      if (strategy === 'testId') {
        const attr = (loc.attribute && String(loc.attribute).trim()) ? String(loc.attribute).trim() : 'data-testid';
        let all = [];
        try {
          all = Array.from(doc.querySelectorAll('[' + CSS.escape(attr) + ']'));
        } catch (e) {
          return { status: 'error', message: 'Invalid test ID attribute "' + attr + '": ' + e.message };
        }
        matches = all.filter(el => el.getAttribute(attr) === value && isMatchVisible(el));
      } else if (strategy === 'role') {
        const wantRole = String(loc.role || '').trim().toLowerCase();
        if (!wantRole) return { status: 'error', message: 'Role locator is missing a role name.' };
        const all = Array.from(doc.querySelectorAll('*'));
        matches = all.filter(el => {
          if (!isMatchVisible(el)) return false;
          if (el.getAttribute('aria-hidden') === 'true' || el.closest('[aria-hidden="true"]')) return false;
          if (implicitRole(el) !== wantRole) return false;
          if (value.trim() !== '') {
            return textMatches(accessibleName(el, doc), value, exact);
          }
          return true;
        });
      } else if (strategy === 'label') {
        const controls = Array.from(doc.querySelectorAll(
          'input, textarea, select, [contenteditable="true"], [role="textbox"], [role="combobox"], [role="checkbox"], [role="radio"], [role="switch"], [role="spinbutton"], [role="slider"]'
        ));
        matches = controls.filter(el => {
          if (!isMatchVisible(el)) return false;
          return controlLabels(el, doc).some(lbl => textMatches(lbl, value, exact));
        });
      } else if (strategy === 'placeholder') {
        matches = Array.from(doc.querySelectorAll('[placeholder]'))
          .filter(el => isMatchVisible(el) && textMatches(el.getAttribute('placeholder') || '', value, exact));
      } else if (strategy === 'text') {
        const ignored = new Set(['SCRIPT', 'STYLE', 'NOSCRIPT', 'TEMPLATE', 'HEAD', 'META', 'LINK', 'TITLE', 'HTML']);
        const candidates = [];
        for (const el of Array.from(doc.querySelectorAll('*'))) {
          if (ignored.has(el.tagName) || !isMatchVisible(el)) continue;
          const txt = (el.tagName === 'INPUT' && /^(submit|button|reset)$/i.test(el.type || ''))
            ? (el.value || '')
            : (el.innerText ?? el.textContent ?? '');
          if (textMatches(txt, value, exact)) candidates.push(el);
        }
        const candidateSet = new Set(candidates);
        const ancestors = new Set();
        for (const el of candidates) {
          let parent = el.parentElement;
          while (parent) {
            if (candidateSet.has(parent)) ancestors.add(parent);
            parent = parent.parentElement;
          }
        }
        matches = candidates.filter(el => !ancestors.has(el));
      } else if (strategy === 'css') {
        const selector = value.trim();
        if (!selector) return { status: 'error', message: 'CSS selector is empty.' };
        let all = [];
        try {
          all = Array.from(doc.querySelectorAll(selector));
        } catch (e) {
          return { status: 'error', message: 'Invalid CSS selector "' + selector + '": ' + e.message };
        }
        matches = all.filter(isMatchVisible);
      } else {
        return { status: 'error', message: 'Unsupported locator strategy "' + strategy + '".' };
      }

      return { status: 'ok', matches, ctx };
    }

    function pickTarget(matches, nth) {
      if (typeof nth === 'number' && nth >= 0) {
        if (nth >= matches.length) {
          return { status: 'not_found', message: 'Locator matched ' + matches.length + ' visible element(s), so index ' + nth + ' is out of range.' };
        }
        return { status: 'ok', element: matches[nth] };
      }
      if (matches.length === 0) {
        return { status: 'not_found', message: 'Locator matched 0 visible elements.' };
      }
      if (matches.length > 1) {
        return { status: 'ambiguous', message: 'Ambiguous locator: matched ' + matches.length + ' visible elements without an explicit index.' };
      }
      return { status: 'ok', element: matches[0] };
    }

    const loc = args.locator || {};
    const allowHiddenFileInput = Boolean(args.allowHiddenFileInput);
    const found = findMatches(loc, allowHiddenFileInput);
    if (found.status !== 'ok') {
      return JSON.stringify(found);
    }
    """#
}
