import Foundation

// What the driver does with the matched element: check an assertion, or measure, click, fill or select.

extension QARegressionDriverScript {
    static let assertions = #"""
    if (op === 'assert') {
      const kind = String(args.assertionKind || '');
      if (kind === 'hasCount') {
        const expectedCount = Number(args.expectedCount);
        const count = (typeof loc.nth === 'number' && loc.nth >= 0)
          ? (loc.nth < found.matches.length ? 1 : 0)
          : found.matches.length;
        if (count === expectedCount) {
          return JSON.stringify({ status: 'passed', message: 'Element count matched ' + expectedCount + '.' });
        }
        return JSON.stringify({ status: 'failed', message: 'Expected ' + expectedCount + ' matching element(s), but found ' + count + '.' });
      }

      const picked = pickTarget(found.matches, loc.nth);
      if (kind === 'visible') {
        if (picked.status === 'ok') return JSON.stringify({ status: 'passed', message: 'Element is visible.' });
        if (picked.status === 'not_found') return JSON.stringify({ status: 'failed', message: 'Expected element to be visible, but ' + picked.message });
        return JSON.stringify({ status: 'error', message: picked.message });
      }
      if (kind === 'hidden') {
        if (picked.status === 'not_found') return JSON.stringify({ status: 'passed', message: 'Element is hidden.' });
        if (picked.status === 'ok') return JSON.stringify({ status: 'failed', message: 'Expected element to be hidden, but it is visible.' });
        return JSON.stringify({ status: 'error', message: picked.message });
      }

      if (picked.status === 'ambiguous') {
        return JSON.stringify({ status: 'error', message: picked.message });
      }
      if (picked.status !== 'ok') {
        return JSON.stringify({ status: 'failed', message: 'Expected element did not appear: ' + picked.message });
      }

      const el = picked.element;
      const expectedValue = String(args.expectedValue ?? '');
      if (kind === 'hasText') {
        const actual = normText(el.innerText ?? el.textContent ?? '');
        const expected = normText(expectedValue);
        return JSON.stringify(actual === expected
          ? { status: 'passed', message: 'Element text matched "' + actual + '".' }
          : { status: 'failed', message: 'Expected exact text "' + expected + '", but found "' + actual + '".' });
      }
      if (kind === 'containsText') {
        const actual = normText(el.innerText ?? el.textContent ?? '');
        const expected = normText(expectedValue);
        return JSON.stringify(actual.includes(expected)
          ? { status: 'passed', message: 'Element text contained "' + expected + '".' }
          : { status: 'failed', message: 'Expected text containing "' + expected + '", but found "' + actual + '".' });
      }
      if (kind === 'hasValue') {
        const actual = ('value' in el) ? String(el.value ?? '') : (el.isContentEditable ? String(el.textContent ?? '') : '');
        return JSON.stringify(actual === expectedValue
          ? { status: 'passed', message: 'Field value matched "' + actual + '".' }
          : { status: 'failed', message: 'Expected value "' + expectedValue + '", but found "' + actual + '".' });
      }
      if (kind === 'hasAttribute') {
        const attrName = String(args.attributeName || '').trim();
        if (!attrName) return JSON.stringify({ status: 'error', message: 'Expected attribute name is missing.' });
        const actual = el.getAttribute(attrName);
        if (actual !== null && actual === expectedValue) {
          return JSON.stringify({ status: 'passed', message: 'Attribute ' + attrName + ' matched "' + actual + '".' });
        }
        const shown = actual === null ? 'missing' : '"' + actual + '"';
        return JSON.stringify({ status: 'failed', message: 'Expected attribute ' + attrName + '="' + expectedValue + '", but found ' + shown + '.' });
      }
      if (kind === 'enabled') {
        return JSON.stringify(!isDisabled(el)
          ? { status: 'passed', message: 'Element is enabled.' }
          : { status: 'failed', message: 'Expected element to be enabled, but it is disabled.' });
      }
      if (kind === 'disabled') {
        return JSON.stringify(isDisabled(el)
          ? { status: 'passed', message: 'Element is disabled.' }
          : { status: 'failed', message: 'Expected element to be disabled, but it is enabled.' });
      }
      if (kind === 'checked') {
        const checked = Boolean(el.checked) || el.getAttribute('aria-checked') === 'true';
        return JSON.stringify(checked
          ? { status: 'passed', message: 'Element is checked.' }
          : { status: 'failed', message: 'Expected element to be checked, but it is unchecked.' });
      }
      return JSON.stringify({ status: 'error', message: 'Unsupported assertion kind "' + kind + '".' });
    }
    """#

    static let actions = #"""
    const picked = pickTarget(found.matches, loc.nth);
    if (picked.status !== 'ok') {
      return JSON.stringify(picked);
    }
    const el = picked.element;
    const { doc, win, frameOffsetX, frameOffsetY, inFrame } = found.ctx;

    if (op === 'measureElement') {
      el.scrollIntoView({ block: 'center', inline: 'center', behavior: 'instant' });
      await new Promise(resolve => win.requestAnimationFrame(() => resolve()));
      const r = el.getBoundingClientRect();
      return JSON.stringify({
        status: 'ok',
        x: r.left + frameOffsetX,
        y: r.top + frameOffsetY,
        width: r.width,
        height: r.height
      });
    }

    if (op === 'locateForClick') {
      if (isDisabled(el)) return JSON.stringify({ status: 'error', message: 'Target element is disabled.' });
      el.scrollIntoView({ block: 'center', inline: 'center', behavior: 'instant' });
      const r = el.getBoundingClientRect();
      const cx = r.left + r.width / 2;
      const cy = r.top + r.height / 2;
      const top = doc.elementFromPoint(cx, cy);
      const hit = !inFrame && !!top && (top === el || el.contains(top) || top.contains(el));
      const fileInput = (el.tagName === 'INPUT' && (el.type || '').toLowerCase() === 'file')
        || (el.tagName === 'LABEL' && !!el.control && (el.control.type || '').toLowerCase() === 'file');
      return JSON.stringify({ status: 'ok', x: cx + frameOffsetX, y: cy + frameOffsetY, hit, fileInput });
    }

    if (op === 'click') {
      if (isDisabled(el)) return JSON.stringify({ status: 'error', message: 'Target element is disabled.' });
      el.scrollIntoView({ block: 'center', inline: 'center', behavior: 'instant' });
      if (typeof el.focus === 'function') el.focus();
      for (const type of ['pointerdown', 'mousedown', 'pointerup', 'mouseup']) {
        el.dispatchEvent(new win.MouseEvent(type, { bubbles: true, cancelable: true, view: win }));
      }
      el.click();
      return JSON.stringify({ status: 'ok' });
    }

    if (op === 'fill') {
      if (isDisabled(el)) return JSON.stringify({ status: 'error', message: 'Target field is disabled.' });
      el.scrollIntoView({ block: 'center', inline: 'center', behavior: 'instant' });
      const val = String(args.value ?? '');
      if (el.isContentEditable) {
        el.focus();
        el.textContent = val;
        el.dispatchEvent(new win.InputEvent('input', { bubbles: true }));
        el.dispatchEvent(new win.Event('change', { bubbles: true }));
        return JSON.stringify({ status: 'ok' });
      }
      if ('value' in el) {
        el.focus();
        const proto = el instanceof win.HTMLTextAreaElement ? win.HTMLTextAreaElement.prototype
          : el instanceof win.HTMLSelectElement ? win.HTMLSelectElement.prototype : win.HTMLInputElement.prototype;
        const desc = Object.getOwnPropertyDescriptor(proto, 'value');
        if (desc && desc.set) {
          desc.set.call(el, val);
        } else {
          el.value = val;
        }
        el.dispatchEvent(new win.Event('input', { bubbles: true }));
        el.dispatchEvent(new win.Event('change', { bubbles: true }));
        return JSON.stringify({ status: 'ok' });
      }
      return JSON.stringify({ status: 'error', message: 'Target element does not accept text input.' });
    }

    if (op === 'select') {
      if (isDisabled(el)) return JSON.stringify({ status: 'error', message: 'Target select list is disabled.' });
      if (el.tagName !== 'SELECT') return JSON.stringify({ status: 'error', message: 'Target element is not a <select> control.' });
      el.scrollIntoView({ block: 'center', inline: 'center', behavior: 'instant' });
      const wanted = String(args.value ?? '').trim().toLowerCase();
      const options = Array.from(el.options);
      const option = options.find(o => o.text.trim().toLowerCase() === wanted || o.value.trim().toLowerCase() === wanted)
        || options.find(o => o.text.trim().toLowerCase().includes(wanted));
      if (!option) {
        return JSON.stringify({
          status: 'error',
          message: 'Option "' + String(args.value ?? '') + '" not found. Available options: ' + options.map(o => o.text.trim()).join(', ')
        });
      }
      el.value = option.value;
      el.dispatchEvent(new win.Event('input', { bubbles: true }));
      el.dispatchEvent(new win.Event('change', { bubbles: true }));
      return JSON.stringify({ status: 'ok' });
    }

    return JSON.stringify({ status: 'error', message: 'Unknown driver operation "' + String(op) + '".' });
    """#
}
