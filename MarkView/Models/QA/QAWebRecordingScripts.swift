import Foundation

// End-to-End QA: the page scripts that describe the target of an action, so that a recorded step can find it again.

/// Constant scripts: the element's ref or token is passed as an argument, never interpolated (AR-04).
enum QAWebRecordingScripts {
    /// What the target is and the locators that find it.
    static let target = [targetFacts, naming, locators].joined(separator: "\n\n")

    /// The element, what kind of field it is, and its test ids.
    private static let targetFacts = #"""
        const el = document.querySelector('[data-mv-ref="' + CSS.escape(String(ref || '')) + '"]');
        if (!el) return null;

        const norm = (s) => String(s || '').replace(/\s+/g, ' ').trim();
        const isVisible = (node) => {
          if (!node || node.nodeType !== 1) return false;
          if (node.hidden) return false;
          const style = getComputedStyle(node);
          if (!style || style.display === 'none' || style.visibility === 'hidden' || style.visibility === 'collapse') return false;
          const r = node.getBoundingClientRect();
          return r.width > 0 && r.height > 0;
        };
        const isMatchVisible = (node) => isVisible(node) || node === el;

        const tag = el.tagName.toLowerCase();
        const typeAttr = (el.getAttribute('type') || '').toLowerCase();
        const autocomplete = el.getAttribute('autocomplete') || el.autocomplete || '';
        const nameAndId = (el.getAttribute('name') || '') + ' ' + (el.id || '');
        const fieldName = norm(el.getAttribute('name') || el.id || el.getAttribute('aria-label') || el.getAttribute('placeholder') || '');
        const isSecretField =
          el.type === 'password'
          || typeAttr === 'password'
          || /password|cc-number|cc-csc/i.test(autocomplete)
          || /password|passwd|secret|token|cvv|cvc|cardnumber/i.test(nameAndId);
        const isFileInput =
          (el.tagName === 'INPUT' && el.type === 'file')
          || (el.tagName === 'LABEL' && ((!!el.control && el.control.type === 'file') || !!el.querySelector('input[type="file"]')));

        const candidates = [];
        const seen = new Set();
        const addCandidate = (strategy, value, role, attribute, exact, matchCount) => {
          const trimmed = norm(value);
          if (!trimmed || matchCount <= 0) return;
          if (strategy === 'css' && (trimmed.includes('data-mv-ref') || trimmed.includes('data-mv-frame'))) return;
          const key = strategy + '|' + (role || '') + '|' + (attribute || '') + '|' + value;
          if (seen.has(key)) return;
          seen.add(key);
          candidates.push({
            strategy,
            value,
            role: role || null,
            attribute: attribute || null,
            exact: exact !== false,
            matchCount
          });
        };

        // 1. Test ID attributes
        const testIdAttrs = ['data-testid', 'data-test', 'data-qa', 'data-cy'];
        for (const attr of testIdAttrs) {
          const rawVal = (el.getAttribute(attr) || '').trim();
          if (rawVal) {
            let count = 0;
            for (const node of document.querySelectorAll('[' + attr + ']')) {
              if (isMatchVisible(node) && (node.getAttribute(attr) || '').trim() === rawVal) count++;
            }
            addCandidate('testId', rawVal, null, attr, true, count);
          }
        }
        """#

    /// The role, label, placeholder, text and CSS candidates.
    private static let locators = #"""
        // 2. ARIA or implicit semantic role + computed accessible name
        const role = getRole(el);
        if (role) {
          const accName = getAccessibleName(el, role);
          if (accName && accName.length <= 160) {
            let count = 0;
            for (const node of document.querySelectorAll(roleQuerySelector(role))) {
              if (isMatchVisible(node) && getRole(node) === role && getAccessibleName(node, role) === accName) count++;
            }
            addCandidate('role', accName, role, null, true, count);
          }
        }

        // 3. Associated <label> text (and aria-label/aria-labelledby on form controls)
        const assocLabel = getAssociatedLabelText(el);
        const isFormControl = tag === 'input' || tag === 'textarea' || tag === 'select';
        const labelCandidate = assocLabel || (isFormControl ? getControlLabel(el) : '');
        if (labelCandidate && labelCandidate.length <= 120) {
          let count = 0;
          const controlSel = 'input,textarea,select,button,[contenteditable="true"],[role="textbox"],[role="searchbox"],[role="combobox"],[role="listbox"],[role="checkbox"],[role="radio"],[role="switch"],[role="spinbutton"]';
          for (const node of document.querySelectorAll(controlSel)) {
            if (!isMatchVisible(node)) continue;
            if (getControlLabel(node) === labelCandidate) count++;
          }
          addCandidate('label', labelCandidate, null, null, true, count);
        }

        // 4. Placeholder
        const placeholder = norm(el.getAttribute('placeholder'));
        if (placeholder && placeholder.length <= 120) {
          let count = 0;
          for (const node of document.querySelectorAll('[placeholder]')) {
            if (isMatchVisible(node) && norm(node.getAttribute('placeholder')) === placeholder) count++;
          }
          addCandidate('placeholder', placeholder, null, null, true, count);
        }

        // 5. Visible text for non-input elements when concise (<= 80 chars)
        if (tag !== 'input' && tag !== 'textarea' && tag !== 'select') {
          const visibleText = norm(el.innerText || '');
          if (visibleText && visibleText.length <= 80) {
            const root = document.body || document.documentElement;
            const matched = [];
            if (root) {
              const all = root.getElementsByTagName('*');
              const limit = Math.min(all.length, 5000);
              for (let i = 0; i < limit; i++) {
                const node = all[i];
                const t = node.tagName;
                if (t === 'SCRIPT' || t === 'STYLE' || t === 'NOSCRIPT' || t === 'TEMPLATE' || t === 'OPTION' || t === 'SVG' || t === 'PATH') continue;
                if (node.textContent && node.textContent.length > 2000) continue;
                if (!isMatchVisible(node)) continue;
                if (norm(node.innerText || '') === visibleText) matched.push(node);
              }
            }
            let count = 0;
            for (let i = 0; i < matched.length; i++) {
              let hasChildMatch = false;
              for (let j = 0; j < matched.length; j++) {
                if (i !== j && matched[i].contains(matched[j])) { hasChildMatch = true; break; }
              }
              if (!hasChildMatch) count++;
            }
            addCandidate('text', visibleText, null, null, true, Math.max(1, count));
          }
        }

        // 6. CSS fallback (never [data-mv-ref=...])
        const cssAttrEsc = (v) => String(v).replace(/\\/g, '\\\\').replace(/"/g, '\\"');
        const isAutoId = (id) => {
          if (!id) return true;
          if (/^\d+$/.test(id)) return true;
          if (/^:r[0-9a-z]+:$/i.test(id)) return true;
          if (/[0-9a-f]{8}-[0-9a-f]{4}/i.test(id) || /^[0-9a-f]{12,}$/i.test(id)) return true;
          if (/^(ember|mui|radix|headlessui|react-aria|chakra|mantine|downshift|el-id|ng-|cdk-|mat-input-|v-)[-_a-z0-9]*\d+/i.test(id)) return true;
          return /[_-]\d{5,}$/.test(id);
        };
        const countCssVisible = (sel) => {
          try {
            let count = 0;
            for (const node of document.querySelectorAll(sel)) {
              if (isMatchVisible(node)) count++;
            }
            return count;
          } catch (e) {
            return 0;
          }
        };

        const idAttr = (el.id || '').trim();
        if (idAttr && !isAutoId(idAttr)) {
          const sel = '#' + CSS.escape(idAttr);
          addCandidate('css', sel, null, null, true, countCssVisible(sel));
        }
        const nameAttr = (el.getAttribute('name') || '').trim();
        if (nameAttr) {
          const sel = tag + '[name="' + cssAttrEsc(nameAttr) + '"]';
          addCandidate('css', sel, null, null, true, countCssVisible(sel));
        }
        if (tag === 'label') {
          const forAttr = (el.getAttribute('for') || '').trim();
          if (forAttr && !isAutoId(forAttr)) {
            const sel = 'label[for="' + cssAttrEsc(forAttr) + '"]';
            addCandidate('css', sel, null, null, true, countCssVisible(sel));
          }
        }
        if ((tag === 'input' || tag === 'button') && typeAttr) {
          const sel = tag + '[type="' + cssAttrEsc(typeAttr) + '"]';
          addCandidate('css', sel, null, null, true, countCssVisible(sel));
        }

        return JSON.stringify({
          pageURL: location.href,
          tagName: tag,
          fieldName,
          isSecretField,
          isFileInput,
          candidates
        });
        """#
}

extension QAWebRecordingScripts {
    /// A selector for the frame that holds a target.
    static let frameSelector = #"""
        const el = document.querySelector('[data-mv-frame="' + CSS.escape(String(token || '')) + '"]');
        if (!el) return null;
        const tag = el.tagName.toLowerCase();
        const esc = (v) => String(v).replace(/\\/g, '\\\\').replace(/"/g, '\\"');
        const isUnique = (sel) => {
          try { return document.querySelectorAll(sel).length === 1; } catch (e) { return false; }
        };
        const isAutoId = (id) => {
          if (!id) return true;
          if (/^\d+$/.test(id)) return true;
          if (/^:r[0-9a-z]+:$/i.test(id)) return true;
          if (/[0-9a-f]{8}-[0-9a-f]{4}/i.test(id) || /^[0-9a-f]{12,}$/i.test(id)) return true;
          if (/^(ember|mui|radix|headlessui|react-aria|chakra|mantine|downshift|el-id|ng-|cdk-|mat-input-|v-)[-_a-z0-9]*\d+/i.test(id)) return true;
          return /[_-]\d{5,}$/.test(id);
        };
        for (const attr of ['data-testid', 'data-test', 'data-qa', 'data-cy']) {
          const val = (el.getAttribute(attr) || '').trim();
          if (val) {
            const sel = tag + '[' + attr + '="' + esc(val) + '"]';
            if (isUnique(sel)) return sel;
          }
        }
        const title = (el.getAttribute('title') || '').trim();
        if (title) {
          const sel = tag + '[title="' + esc(title) + '"]';
          if (isUnique(sel)) return sel;
        }
        const name = (el.getAttribute('name') || '').trim();
        if (name) {
          const sel = tag + '[name="' + esc(name) + '"]';
          if (isUnique(sel)) return sel;
        }
        const id = (el.id || '').trim();
        if (id && !isAutoId(id)) {
          const sel = '#' + CSS.escape(id);
          if (isUnique(sel)) return sel;
        }
        if (title) return tag + '[title="' + esc(title) + '"]';
        if (name) return tag + '[name="' + esc(name) + '"]';
        return null;
        """#
}

// How assistive technology names an element, which the role and label locators are made of.
extension QAWebRecordingScripts {
    /// Labels, roles and accessible names.
    fileprivate static let naming = #"""
        // Helpers for labels and accessible names
        const textOfLabel = (lbl) => {
          if (!lbl) return '';
          let out = '';
          const walk = (n) => {
            if (n.nodeType === 3) { out += n.nodeValue || ''; return; }
            if (n.nodeType !== 1) return;
            const t = n.tagName;
            if (t === 'INPUT' || t === 'SELECT' || t === 'TEXTAREA' || t === 'SCRIPT' || t === 'STYLE' || t === 'NOSCRIPT') return;
            if (n.hidden || n.getAttribute('aria-hidden') === 'true') return;
            for (const c of n.childNodes) walk(c);
          };
          walk(lbl);
          return norm(out);
        };

        const getAssociatedLabelText = (node) => {
          if (node.labels && node.labels.length > 0) {
            const parts = [];
            for (const lbl of node.labels) {
              const t = textOfLabel(lbl);
              if (t) parts.push(t);
            }
            if (parts.length > 0) return norm(parts.join(' '));
          }
          return '';
        };

        const getAriaLabelledBy = (node) => {
          const ids = norm(node.getAttribute('aria-labelledby'));
          if (!ids) return '';
          const parts = [];
          for (const id of ids.split(' ')) {
            const refEl = document.getElementById(id);
            if (refEl) {
              const t = norm(refEl.innerText || refEl.textContent);
              if (t) parts.push(t);
            }
          }
          return norm(parts.join(' '));
        };

        const getControlLabel = (node) => {
          const assoc = getAssociatedLabelText(node);
          if (assoc) return assoc;
          const t = node.tagName.toLowerCase();
          const r = norm(node.getAttribute('role')).toLowerCase().split(' ')[0];
          const acceptsAriaAsLabel = t === 'input' || t === 'textarea' || t === 'select'
            || r === 'textbox' || r === 'searchbox' || r === 'combobox' || r === 'listbox'
            || r === 'checkbox' || r === 'radio' || r === 'switch' || r === 'spinbutton';
          if (!acceptsAriaAsLabel) return '';
          const labelledBy = getAriaLabelledBy(node);
          if (labelledBy) return labelledBy;
          return norm(node.getAttribute('aria-label'));
        };

        const SUPPORTED_ROLES = new Set([
          'button', 'link', 'textbox', 'searchbox', 'checkbox', 'radio',
          'combobox', 'listbox', 'option', 'tab', 'menuitem', 'switch',
          'heading', 'spinbutton'
        ]);

        const getRole = (node) => {
          if (!node || node.nodeType !== 1) return '';
          const explicit = norm(node.getAttribute('role')).toLowerCase().split(' ')[0];
          if (explicit) return SUPPORTED_ROLES.has(explicit) ? explicit : '';
          const t = node.tagName.toLowerCase();
          if (t === 'button' || t === 'summary') return 'button';
          if (t === 'a' && node.hasAttribute('href')) return 'link';
          if (t === 'textarea') return 'textbox';
          if (t === 'select') return (node.multiple || (node.size && Number(node.size) > 1)) ? 'listbox' : 'combobox';
          if (t === 'option') return 'option';
          if (/^h[1-6]$/.test(t)) return 'heading';
          if (t === 'input') {
            const ty = (node.getAttribute('type') || 'text').toLowerCase();
            if (ty === 'button' || ty === 'submit' || ty === 'reset' || ty === 'image') return 'button';
            if (ty === 'checkbox') return 'checkbox';
            if (ty === 'radio') return 'radio';
            if (ty === 'search') return 'searchbox';
            if (ty === 'number') return 'spinbutton';
            if (ty === 'password' || ty === 'hidden' || ty === 'file' || ty === 'color' || ty === 'range'
                || ty === 'date' || ty === 'time' || ty === 'datetime-local' || ty === 'month' || ty === 'week') return '';
            if (node.hasAttribute('list')) return 'combobox';
            return 'textbox';
          }
          return '';
        };

        const getAccessibleName = (node, role) => {
          const labelledBy = getAriaLabelledBy(node);
          if (labelledBy) return labelledBy;
          const ariaLabel = norm(node.getAttribute('aria-label'));
          if (ariaLabel) return ariaLabel;
          const t = node.tagName.toLowerCase();
          if (t === 'input' || t === 'textarea' || t === 'select') {
            const lbl = getAssociatedLabelText(node);
            if (lbl) return lbl;
            if (t === 'input') {
              const ty = (node.getAttribute('type') || 'text').toLowerCase();
              if (ty === 'submit' || ty === 'button' || ty === 'reset') {
                const val = norm(node.value);
                if (val) return val;
                if (ty === 'submit') return 'Submit';
                if (ty === 'reset') return 'Reset';
              }
              if (ty === 'image') {
                const alt = norm(node.getAttribute('alt'));
                if (alt) return alt;
              }
            }
            const ph = norm(node.getAttribute('placeholder'));
            if (ph) return ph;
            return norm(node.getAttribute('title'));
          }
          const lbl = getAssociatedLabelText(node);
          if (lbl) return lbl;
          const txt = norm(node.innerText || node.textContent);
          if (txt) return txt;
          const img = node.querySelector('img[alt]');
          if (img) {
            const alt = norm(img.getAttribute('alt'));
            if (alt) return alt;
          }
          return norm(node.getAttribute('title'));
        };

        const roleQuerySelector = (role) => {
          switch (role) {
            case 'button': return 'button,summary,input,[role="button"]';
            case 'link': return 'a[href],[role="link"]';
            case 'textbox': return 'textarea,input,[role="textbox"]';
            case 'searchbox': return 'input,[role="searchbox"]';
            case 'checkbox': return 'input,[role="checkbox"]';
            case 'radio': return 'input,[role="radio"]';
            case 'combobox': return 'select,input,[role="combobox"]';
            case 'listbox': return 'select,[role="listbox"]';
            case 'option': return 'option,[role="option"]';
            case 'heading': return 'h1,h2,h3,h4,h5,h6,[role="heading"]';
            case 'spinbutton': return 'input,[role="spinbutton"]';
            default: return '[role="' + role + '"]';
          }
        };
        """#
}
