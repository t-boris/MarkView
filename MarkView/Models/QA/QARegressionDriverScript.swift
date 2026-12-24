import Foundation

// The JavaScript of the WebKit replay driver. `source` is the body of one async function, so its parts are joined in order:
// the helpers here, element matching (+Matching) and the assertions and actions (+Operations).

enum QARegressionDriverScript {
    static var source: String {
        [helpers, matching, assertions, actions].joined(separator: "\n\n")
    }

    static let disableAnimations = #"""
    (function () {
      function apply() {
        if (document.getElementById('__mv_qa_disable_animations')) return;
        var root = document.head || document.documentElement;
        if (!root) return;
        var style = document.createElement('style');
        style.id = '__mv_qa_disable_animations';
        style.textContent = '*, *::before, *::after { animation-duration: 0s !important; animation-delay: 0s !important; transition-duration: 0s !important; transition-delay: 0s !important; scroll-behavior: auto !important; caret-color: transparent !important; }';
        root.appendChild(style);
      }
      if (document.documentElement) apply();
      document.addEventListener('DOMContentLoaded', apply, { once: true });
    })();
    """#

    private static let helpers = #"""
    const op = args && args.op;
    if (op === 'pageInfo') {
      return JSON.stringify({ status: 'ok', url: window.location.href, title: document.title || '' });
    }
    if (op === 'scroll') {
      const sign = Number(args.sign) < 0 ? -1 : 1;
      const pixels = Number(args.pixels) || 0;
      const delta = (pixels > 0 ? pixels : Math.round(window.innerHeight * 0.8)) * sign;
      window.scrollBy(0, delta);
      return JSON.stringify({ status: 'ok' });
    }

    function normText(value) {
      return String(value ?? '').replace(/\s+/g, ' ').trim();
    }

    function textMatches(actual, expected, exact) {
      const a = normText(actual);
      const e = normText(expected);
      if (exact) return a === e;
      return a.toLowerCase().includes(e.toLowerCase());
    }

    function labelOwnText(label) {
      const parts = [];
      for (const node of label.childNodes) {
        if (node.nodeType === 3) {
          parts.push(node.textContent || '');
        } else if (node.nodeType === 1 && !/^(INPUT|SELECT|TEXTAREA|BUTTON)$/i.test(node.tagName)) {
          parts.push(node.innerText || node.textContent || '');
        }
      }
      return normText(parts.join(' '));
    }

    function ariaLabelledByText(el, doc) {
      const raw = (el.getAttribute('aria-labelledby') || '').trim();
      if (!raw) return '';
      const ids = raw.split(/\s+/);
      const texts = [];
      for (const id of ids) {
        const ref = doc.getElementById(id);
        if (ref) texts.push(ref.innerText || ref.textContent || '');
      }
      return normText(texts.join(' '));
    }

    function controlLabels(el, doc) {
      const labels = [];
      const by = ariaLabelledByText(el, doc);
      if (by) labels.push(by);
      const aria = normText(el.getAttribute('aria-label') || '');
      if (aria) labels.push(aria);
      if (el.labels && el.labels.length > 0) {
        for (const label of Array.from(el.labels)) {
          const text = labelOwnText(label);
          if (text) labels.push(text);
        }
      } else if (el.id) {
        const matching = doc.querySelectorAll('label[for="' + CSS.escape(el.id) + '"]');
        for (const label of Array.from(matching)) {
          const text = labelOwnText(label);
          if (text) labels.push(text);
        }
      }
      return labels;
    }

    function implicitRole(el) {
      const explicit = (el.getAttribute('role') || '').trim().split(/\s+/)[0];
      if (explicit) return explicit.toLowerCase();
      const tag = el.tagName.toLowerCase();
      if (tag === 'button' || tag === 'summary') return 'button';
      if (tag === 'a') return el.hasAttribute('href') ? 'link' : '';
      if (tag === 'textarea') return 'textbox';
      if (tag === 'select') return (el.multiple || Number(el.size) > 1) ? 'listbox' : 'combobox';
      if (tag === 'option') return 'option';
      if (/^h[1-6]$/.test(tag)) return 'heading';
      if (tag === 'img') return el.getAttribute('alt') === '' ? 'presentation' : 'img';
      if (tag === 'nav') return 'navigation';
      if (tag === 'main') return 'main';
      if (tag === 'form') return 'form';
      if (tag === 'dialog') return 'dialog';
      if (tag === 'ul' || tag === 'ol' || tag === 'menu') return 'list';
      if (tag === 'li') return 'listitem';
      if (tag === 'table') return 'table';
      if (tag === 'tr') return 'row';
      if (tag === 'th') return 'columnheader';
      if (tag === 'td') return 'cell';
      if (tag === 'progress') return 'progressbar';
      if (tag === 'article') return 'article';
      if (tag === 'header') return 'banner';
      if (tag === 'footer') return 'contentinfo';
      if (tag === 'aside') return 'complementary';
      if (tag === 'section') return 'region';
      if (tag === 'input') {
        const type = (el.getAttribute('type') || 'text').toLowerCase();
        if (type === 'button' || type === 'submit' || type === 'reset' || type === 'image') return 'button';
        if (type === 'checkbox') return 'checkbox';
        if (type === 'radio') return 'radio';
        if (type === 'number') return 'spinbutton';
        if (type === 'range') return 'slider';
        if (type === 'search') return 'searchbox';
        if (type === 'hidden') return '';
        return el.hasAttribute('list') ? 'combobox' : 'textbox';
      }
      return '';
    }

    function accessibleName(el, doc) {
      const by = ariaLabelledByText(el, doc);
      if (by) return by;
      const aria = normText(el.getAttribute('aria-label') || '');
      if (aria) return aria;
      const labels = controlLabels(el, doc);
      if (labels.length > 0) return labels[0];
      const tag = el.tagName.toLowerCase();
      if (tag === 'input' && /^(submit|button|reset)$/i.test(el.type || '')) {
        const val = normText(el.value || '');
        if (val) return val;
      }
      if (tag === 'img' || (tag === 'input' && (el.type || '').toLowerCase() === 'image')) {
        const alt = normText(el.getAttribute('alt') || '');
        if (alt) return alt;
      }
      if (tag !== 'input' && tag !== 'select' && tag !== 'textarea') {
        const inner = normText(el.innerText || el.textContent || '');
        if (inner) return inner;
      }
      return normText(el.getAttribute('placeholder') || el.getAttribute('title') || '');
    }

    function isDisabled(el) {
      if (el.disabled === true) return true;
      if (el.getAttribute('aria-disabled') === 'true') return true;
      const fs = el.closest('fieldset[disabled]');
      if (fs) {
        const firstLegend = fs.querySelector(':scope > legend');
        if (!firstLegend || !firstLegend.contains(el)) return true;
      }
      return false;
    }
    """#
}
