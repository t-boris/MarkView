import Foundation

extension BrowserAgentExecutor {
    /// Page-side scripts (run with `callAsyncJavaScript` in the page's world).
    enum Scripts {
        static let snapshot = #"""
        const out = [];
        let n = window.__mvRefCounter || 0;
        const visible = el => { const r = el.getBoundingClientRect(); const s = getComputedStyle(el);
          return r.width > 0 && r.height > 0 && s.visibility !== 'hidden' && s.display !== 'none'; };
        const sel = 'a[href],button,input,select,textarea,summary,[role=button],[role=link],[role=checkbox],[role=radio],[role=tab],[role=menuitem],[role=switch],[role=combobox],[contenteditable=true],[onclick]';
        const onScreen = el => { const r = el.getBoundingClientRect(); return r.bottom > 0 && r.right > 0 && r.top < innerHeight && r.left < innerWidth; };
        // A file field is often hidden behind a styled label; the label is what a person clicks to open the file chooser.
        const fileLabels = [...document.querySelectorAll('label')].filter(l => l.control && l.control.type === 'file' && visible(l));
        // What opens with a mouse click without being a control (a row or a card with a script's click handler, which leaves no
        // onclick attribute): the outermost element with a pointer cursor that is no control, not inside one and not a label (BUG-130).
        const cursors = new Map();
        const cursor = el => { if (!cursors.has(el)) cursors.set(el, getComputedStyle(el).cursor); return cursors.get(el); };
        const pointerOnly = [];
        const everything = document.body ? document.body.getElementsByTagName('*') : [];
        for (let i = 0; i < everything.length && i < 5000 && pointerOnly.length < 150; i++) {
          const el = everything[i];
          if (el.tagName === 'LABEL' || cursor(el) !== 'pointer' || (el.parentElement && cursor(el.parentElement) === 'pointer')) continue;
          if (el.matches(sel) || el.closest(sel) || !visible(el)) continue;
          pointerOnly.push(el);
        }
        const pointerSet = new Set(pointerOnly);
        const candidates = [...document.querySelectorAll(sel)].filter(visible).concat(fileLabels).concat(pointerOnly);
        candidates.sort((a,b) => Number(onScreen(b)) - Number(onScreen(a)));
        for (const el of candidates) {
          if (out.length >= 300) break;
          if (!visible(el)) continue;
          let ref = el.getAttribute('data-mv-ref');
          if (!ref) { ref = 'e' + (++n); el.setAttribute('data-mv-ref', ref); }
          const tag = el.tagName.toLowerCase();
          const role = pointerSet.has(el) ? 'clickable'
            : el.getAttribute('role') || (tag === 'a' ? 'link' : tag === 'input' ? 'input:' + (el.type || 'text') : tag);
          const name = (el.getAttribute('aria-label') || el.innerText || el.placeholder || el.title || el.name || '').trim().replace(/\s+/g, ' ').slice(0, 80);
          let extra = '';
          if (tag === 'a') extra += ' -> ' + el.getAttribute('href');
          if (el.type === 'checkbox' || el.type === 'radio') extra += el.checked ? ' [checked]' : ' [unchecked]';
          else if ((tag === 'input' || tag === 'textarea' || tag === 'select') && el.value && el.type !== 'password') {
            const sensitive = /cc-number|cc-csc/.test(el.autocomplete || '') || /^(cardnumber|cvc|cvv)$/i.test(el.name || '');
            const value = sensitive ? '[entered]' : String(el.value);
            extra += ' value=' + JSON.stringify(value.slice(0, 4000));
            if (value.length > 4000) extra += ' [value truncated: ' + value.length + ' characters total]';
          }
          if (el.disabled) extra += ' (disabled)';
          out.push('[' + ref + '] ' + role + ' "' + name + '"' + extra);
        }
        window.__mvRefCounter = n;
        const viewport = [];
        const walker = document.createTreeWalker(document.body || document.documentElement, NodeFilter.SHOW_TEXT);
        let node, examined = 0, length = 0;
        while ((node = walker.nextNode()) && examined++ < 30000 && length < 4000) {
          const parent = node.parentElement, value = node.textContent.trim();
          if (!value || !parent || /^(SCRIPT|STYLE|NOSCRIPT|OPTION)$/.test(parent.tagName) || getComputedStyle(parent).visibility === 'hidden') continue;
          const range = document.createRange(); range.selectNodeContents(node);
          if ([...range.getClientRects()].some(r => r.width > 0 && r.height > 0 && r.bottom > 0 && r.right > 0 && r.top < innerHeight && r.left < innerWidth)) {
            viewport.push(value.slice(0, 4000-length)); length += value.length;
          }
        }
        const frames = [...document.querySelectorAll('iframe,frame')].filter(el => visible(el) && el.clientWidth > 1 && el.clientHeight > 1)
          .sort((a,b) => Number(onScreen(b)) - Number(onScreen(a)))
          .map(el => ({token:el.getAttribute('data-mv-frame'),title:el.title || 'embedded page'})).filter(f => f.token);
        const text = (document.body ? document.body.innerText : '').replace(/\n{3,}/g, '\n\n').slice(0, 15000);
        return JSON.stringify({ url: location.href, title: document.title, text, viewportText:viewport.join('\n'), elements: out, frames });
        """#

        static let find = #"""
        const find = (a) => {
          if (a.ref) return document.querySelector('[data-mv-ref="' + a.ref + '"]');
          if (a.selector) return document.querySelector(a.selector);
          if (a.text) {
            // Buttons and links by their text; fields by placeholder, aria-label or <label>.
            const t = a.text.trim().toLowerCase();
            const name = e => (e.getAttribute('aria-label') || e.placeholder || (e.labels && e.labels[0] && e.labels[0].innerText)
              || e.innerText || (e.type === 'submit' || e.type === 'button' ? e.value : '') || e.title || '').trim().toLowerCase();
            const all = [...document.querySelectorAll('a,button,input,textarea,select,[contenteditable=true],[role=button],[role=link],[role=tab],[role=menuitem],[role=checkbox],summary')];
            return all.find(e => name(e) === t) || all.find(e => name(e).includes(t));
          }
          return null;
        };
        const describe = (el) => el.tagName.toLowerCase() + ' "' + (el.getAttribute('aria-label') || el.innerText || el.placeholder || el.name || (/^(submit|button|reset)$/.test(el.type) ? el.value : '') || '').trim().replace(/\s+/g, ' ').slice(0, 60) + '"';
        const el = find(a);
        if (!el) return 'ERROR: No element matches ' + JSON.stringify(a.ref || a.selector || a.text || '(nothing given)') + '. Take a new browser_snapshot.';
        el.scrollIntoView({ block: 'center', inline: 'center' });
        """#

        /// The element's centre in viewport pixels, and whether a click there reaches it.
        static let locate = #"""
        const r = el.getBoundingClientRect();
        const x = r.left + r.width / 2, y = r.top + r.height / 2;
        const top = document.elementFromPoint(x, y);
        const fileInput = (el.tagName === 'INPUT' && el.type === 'file')
          || (el.tagName === 'LABEL' && !!el.control && el.control.type === 'file');
        return JSON.stringify({ x, y, hit: !!top && (top === el || el.contains(top) || top.contains(el)),
                                disabled: !!el.disabled, fileInput, describe: describe(el) });
        """#

        static let click = #"""
        if (el.disabled) return 'ERROR: ' + describe(el) + ' is disabled.';
        if (el.focus) el.focus();
        for (const type of ['pointerdown', 'mousedown', 'pointerup', 'mouseup']) {
          el.dispatchEvent(new MouseEvent(type, { bubbles: true, cancelable: true, view: window }));
        }
        el.click();
        return 'Clicked ' + describe(el) + '.';
        """#

        /// Background click avoids DOM `el.focus()`, which would ask AppKit to make the WKWebView first responder
        /// when the tab happens to be mounted beside Copilot or an editor.
        static let backgroundClick = #"""
        if (el.disabled) return 'ERROR: ' + describe(el) + ' is disabled.';
        window.__mvActiveElement = el;
        for (const type of ['pointerdown', 'mousedown', 'pointerup', 'mouseup']) {
          el.dispatchEvent(new MouseEvent(type, { bubbles: true, cancelable: true, view: window }));
        }
        el.click();
        return 'Clicked ' + describe(el) + '.';
        """#

        /// Focus the field and select its content, so typing replaces it (or put the caret at the end).
        static let prepareTyping = #"""
        el.focus();
        if (el.isContentEditable) {
          const range = document.createRange();
          range.selectNodeContents(el);
          if (a.append) range.collapse(false);
          const selection = window.getSelection();
          selection.removeAllRanges();
          selection.addRange(range);
        } else if ('value' in el && typeof el.select === 'function') {
          if (a.append) { try { el.setSelectionRange(el.value.length, el.value.length); } catch (e) {} } else { el.select(); }
        } else {
          return 'ERROR: ' + describe(el) + ' does not take text.';
        }
        return describe(el);
        """#

        /// Validate an editable target in background mode without calling DOM `el.focus()`.
        static let prepareBackgroundTyping = #"""
        if (!el.isContentEditable && !('value' in el)) {
          return 'ERROR: ' + describe(el) + ' does not take text.';
        }
        window.__mvActiveElement = el;
        return describe(el);
        """#

        /// Compare inside the frame: never return a password or card value.
        /// Payment Elements format a pasted card/expiry, so whitespace and
        /// separator changes are not evidence that native typing failed.
        static let typedValue = #"""
        const el = document.activeElement;
        if (!el) return false;
        const actual = el.isContentEditable ? el.textContent : String(el.value ?? '');
        if (actual.includes(expected)) return true;
        if (/cc-number|cc-exp|cc-csc|tel/.test(el.autocomplete || '') || /^(cardnumber|cardexpiry|cvc|cvv)$/i.test(el.name || '')) {
          const digits = expected.replace(/\D/g, '');
          return digits.length > 0 && actual.replace(/\D/g, '').includes(digits);
        }
        return false;
        """#

        static let type = #"""
        const value = String(a.value ?? '');
        el.focus();
        if (el.isContentEditable) {
          el.textContent = a.append ? el.textContent + value : value;
          el.dispatchEvent(new InputEvent('input', { bubbles: true }));
        } else if ('value' in el) {
          const proto = el instanceof HTMLTextAreaElement ? HTMLTextAreaElement.prototype
            : el instanceof HTMLSelectElement ? HTMLSelectElement.prototype : HTMLInputElement.prototype;
          const setter = Object.getOwnPropertyDescriptor(proto, 'value').set;
          setter.call(el, a.append ? el.value + value : value);
          el.dispatchEvent(new Event('input', { bubbles: true }));
          el.dispatchEvent(new Event('change', { bubbles: true }));
        } else {
          return 'ERROR: ' + describe(el) + ' does not take text.';
        }
        return 'Typed into ' + describe(el) + '.';
        """#

        /// Background typing updates value and dispatches input/change without DOM `el.focus()`.
        static let backgroundType = #"""
        const value = String(a.value ?? '');
        window.__mvActiveElement = el;
        if (el.isContentEditable) {
          el.textContent = a.append ? el.textContent + value : value;
          el.dispatchEvent(new InputEvent('input', { bubbles: true }));
        } else if ('value' in el) {
          const proto = el instanceof HTMLTextAreaElement ? HTMLTextAreaElement.prototype
            : el instanceof HTMLSelectElement ? HTMLSelectElement.prototype : HTMLInputElement.prototype;
          const setter = Object.getOwnPropertyDescriptor(proto, 'value').set;
          setter.call(el, a.append ? el.value + value : value);
          el.dispatchEvent(new Event('input', { bubbles: true }));
          el.dispatchEvent(new Event('change', { bubbles: true }));
        } else {
          return 'ERROR: ' + describe(el) + ' does not take text.';
        }
        return 'Typed into ' + describe(el) + '.';
        """#

        static let pressKey = #"""
        const remembered = window.__mvActiveElement && window.__mvActiveElement.isConnected ? window.__mvActiveElement : null;
        const el = (document.activeElement && document.activeElement !== document.body) ? document.activeElement : (remembered || document.body);
        const named = { Enter: 13, Escape: 27, Tab: 9, Backspace: 8, Delete: 46, Space: 32, ArrowUp: 38, ArrowDown: 40, ArrowLeft: 37, ArrowRight: 39, Home: 36, End: 35, PageUp: 33, PageDown: 34 };
        const code = named[key] || (key.length === 1 ? key.toUpperCase().charCodeAt(0) : 0);
        const init = { key: key === 'Space' ? ' ' : key, keyCode: code, which: code, bubbles: true, cancelable: true };
        const go = el.dispatchEvent(new KeyboardEvent('keydown', init));
        if (key.length === 1) el.dispatchEvent(new KeyboardEvent('keypress', init));
        el.dispatchEvent(new KeyboardEvent('keyup', init));
        if (go && key === 'Enter' && el.form) { el.form.requestSubmit ? el.form.requestSubmit() : el.form.submit(); }
        return 'Pressed ' + key + ' on ' + el.tagName.toLowerCase() + '.';
        """#

        static let console = #"""
        const log = window.__mvConsole || [];
        const text = log.join('\n');
        if (clear) log.length = 0;
        return text;
        """#
    }
}
