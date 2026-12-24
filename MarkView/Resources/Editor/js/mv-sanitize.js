// ============================================================================
// MV-SANITIZE — the HTML, inline style and Mermaid SVG sanitizers of mvKit (AR-01, FU-24)
// Loaded right after mv-kit.js; adds mvKit.sanitizeHtml and mvKit.sanitizeMermaidSvg.
// ============================================================================
(function(global) {
    'use strict';

    var escapeHtml = global.mvKit.escapeHtml;

    // What an inline style or an SVG stylesheet may set (FU-24): box, text and SVG paint properties, and custom properties.
    // Everything not listed is dropped, among it z-index, content, behavior, -moz-binding, zoom and appearance. `position` is
    // limited to static and relative: `fixed` covers the whole window (it paints over the editor's toolbar), and `absolute`
    // is only contained where an ancestor is positioned and clips (the editor pane, a book page), not in the discussion
    // thread, so one shared rule has to refuse it too. A vendor-prefixed name is checked without its `-webkit-`.
    var STYLE_PROPERTY_ALLOW = new RegExp('^(?:' + [
        '(?:align|justify|place)-[a-z-]+', 'alignment-baseline', 'animation(?:-[a-z-]+)?', 'aspect-ratio', 'backdrop-filter',
        'backface-visibility', 'background(?:-[a-z-]+)?', 'baseline-shift', 'border(?:-[a-z-]+)?', 'bottom', 'box-[a-z-]+', 'caption-side', 'clear',
        'clip-path', 'clip-rule', 'color', 'color-interpolation(?:-filters)?', 'column-[a-z-]+', 'columns', 'counter-[a-z-]+',
        'cursor', 'cx', 'cy', 'direction', 'display', 'dominant-baseline', 'empty-cells', 'fill(?:-[a-z-]+)?', 'filter', 'flex(?:-[a-z-]+)?',
        'float', 'flood-[a-z-]+', 'font(?:-[a-z-]+)?', 'gap', 'grid(?:-[a-z-]+)?', 'height', 'hyphens', 'image-rendering',
        'inset(?:-[a-z-]+)?', 'left', 'letter-spacing', 'lighting-color', 'line-[a-z-]+', 'list-style(?:-[a-z-]+)?',
        'margin(?:-[a-z-]+)?', 'marker(?:-[a-z-]+)?', 'mask(?:-[a-z-]+)?', 'max-[a-z-]+', 'min-[a-z-]+', 'mix-blend-mode',
        'object-[a-z-]+', 'opacity', 'order', 'orphans', 'outline(?:-[a-z-]+)?', 'overflow(?:-[a-z-]+)?',
        'padding(?:-[a-z-]+)?', 'paint-order', 'perspective(?:-[a-z-]+)?', 'pointer-events', 'position', 'quotes', 'r', 'right',
        'rotate', 'row-gap', 'rx', 'ry', 'scale', 'shape-rendering', 'stop-[a-z-]+', 'stroke(?:-[a-z-]+)?', 'tab-size', 'table-layout',
        'text-[a-z-]+', 'top', 'transform(?:-[a-z-]+)?', 'transition(?:-[a-z-]+)?', 'translate', 'unicode-bidi', 'user-select',
        'vector-effect', 'vertical-align', 'visibility', 'white-space', 'widows', 'width', 'word-[a-z-]+', 'writing-mode'
    ].join('|') + ')$');
    // CSS functions that fetch what a string or an address names, and the legacy script hooks.
    var STYLE_VALUE_UNSAFE = /(?:^|[^\w-])(?:-webkit-)?(?:image|image-set|cross-fade|element|paint|canvas|src)\(|expression\s*\(|javascript:|vbscript:|@import|-moz-binding|behavior\s*:/i;
    var STYLE_URL = /url\(\s*(?:"((?:[^"\\]|\\.)*)"|'((?:[^'\\]|\\.)*)'|([^)"'\s]*))\s*\)/gi;
    // One style attribute or rule that expands to more longhands than this is not a style a person wrote (`all: unset` expands to ~300).
    var MAX_STYLE_DECLARATIONS = 200;
    var URL_ATTRS = ['src', 'href', 'xlink:href', 'action', 'formaction', 'poster'];
    var COMMON_FORBID_TAGS = ['script', 'iframe', 'object', 'embed', 'form', 'base', 'meta', 'link', 'style'];
    var COMMON_FORBID_ATTR = [
        'onerror', 'onload', 'onclick', 'onmouseover', 'onmouseenter', 'onmouseleave',
        'onfocus', 'onblur', 'onkeydown', 'onkeyup', 'onkeypress', 'onsubmit',
        'onchange', 'oninput', 'onmousedown', 'onmouseup', 'oncontextmenu', 'ondblclick',
        'ondrag', 'ondrop', 'onpaste', 'oncopy', 'oncut', 'onanimationstart',
        'onanimationend', 'ontoggle'
    ];
    var SANITIZE_PROFILES = {
        markdown: {
            ADD_TAGS: ['details', 'summary', 'input', 'annotation', 'semantics'],
            ADD_ATTR: ['target', 'checked', 'disabled', 'type', 'open', 'contenteditable', 'aria-hidden', 'style', 'class', 'id', 'title', 'alt', 'src', 'href', 'width', 'height', 'align', 'colspan', 'rowspan'],
            ALLOWED_URI_REGEXP: /^(?:(?:https?|mailto|tel|markview-doc|markview-wikilink):|data:image\/(?:png|jpe?g|gif|webp|avif)[;,]|[^a-z]|[a-z+.\-]+(?:[^a-z+.\-:]|$))/i,
            FORBID_TAGS: COMMON_FORBID_TAGS
        },
        book: {
            ADD_TAGS: ['details', 'summary', 'input', 'annotation', 'semantics', 'book-preserve'],
            ADD_ATTR: ['target', 'checked', 'disabled', 'type', 'open', 'aria-hidden', 'style', 'class', 'id', 'title', 'alt', 'src', 'href', 'width', 'height', 'colspan', 'rowspan', 'start', 'data-wikilink', 'data-book-passage', 'viewBox', 'preserveAspectRatio', 'd', 'x', 'y', 'x1', 'y1', 'x2', 'y2', 'stroke-width', 'encoding', 'display', 'mathvariant'],
            ALLOWED_URI_REGEXP: /^(?:(?:https?|mailto|tel|markview-doc|markview-wikilink):|data:image\/(?:png|jpe?g|gif|webp|avif)[;,]|[^a-z]|[a-z+.\-]+(?:[^a-z+.\-:]|$))/i,
            FORBID_TAGS: COMMON_FORBID_TAGS.concat(['video', 'audio', 'button', 'textarea', 'select'])
        },
        discussion: {
            ADD_TAGS: ['details', 'summary', 'canvas', 'button', 'figure', 'figcaption'],
            ADD_ATTR: ['target', 'open', 'class', 'id', 'title', 'alt', 'src', 'href', 'width', 'height', 'viewBox', 'data-kind', 'data-src', 'data-expand', 'data-save', 'data-copy'],
            ALLOWED_URI_REGEXP: /^(?:(?:https?|mailto|tel):|data:image\/(?:png|jpe?g|gif|webp|avif)[;,]|[^a-z]|[a-z+.\-]+(?:[^a-z+.\-:]|$))/i,
            FORBID_TAGS: COMMON_FORBID_TAGS
        },
        insight: {
            ADD_TAGS: ['details', 'summary', 'annotation', 'semantics', 'canvas'],
            ADD_ATTR: ['class', 'id', 'style', 'data-chart', 'data-chart-config', 'data-mermaid', 'data-katex', 'aria-hidden', 'target', 'colspan', 'rowspan', 'width', 'height', 'title', 'alt', 'src', 'href', 'open'],
            ALLOWED_URI_REGEXP: /^(?:(?:https?|mailto):|data:image\/(?:png|jpe?g|gif|webp|avif)[;,]|[^a-z]|[a-z+.\-]+(?:[^a-z+.\-:]|$))/i,
            FORBID_TAGS: COMMON_FORBID_TAGS
        }
    };

    // A url() may only point inside the document (#fragment, for gradients, filters and markers) or carry a raster picture.
    function urlsAreInline(text) {
        var allowed = true;
        var rest = text.replace(STYLE_URL, function(all, double, single, bare) {
            var target = String(double || single || bare || '').replace(/[\u0000-\u0020]+/g, '');
            if (!(target.charAt(0) === '#' || /^data:image\/(?:png|jpe?g|gif|webp|avif)[;,]/i.test(target))) allowed = false;
            return '';
        });
        return allowed && !/url\(/i.test(rest);
    }

    // A custom property is kept as written, so it may carry neither an escape nor a comment; any other property must be
    // on the list.
    function isAllowedProperty(name, text) {
        if (name.indexOf('--') === 0) return !/\\|\/\*/.test(text);
        if (!STYLE_PROPERTY_ALLOW.test(name.replace(/^-webkit-/, ''))) return false;
        return name !== 'position' || /^(?:static|relative)$/i.test(text);
    }

    // `property` and `value` are what the browser's parser reports for one longhand, so escapes and comments are already gone
    // (a custom property is kept as written, which is why it may carry neither). A shorthand that holds var() has no value
    // for its longhands and is dropped with them.
    function isSafeDeclaration(property, value) {
        var name = String(property || '').toLowerCase();
        var text = String(value || '');
        if (!name || !text || text.indexOf('<') >= 0) return false;
        return isAllowedProperty(name, text) && !STYLE_VALUE_UNSAFE.test(text) && urlsAreInline(text);
    }

    function sanitizeStyleAttribute(rawStyle) {
        var holder = cssParserDocument().createElement('div');
        holder.style.cssText = String(rawStyle || '');
        return safeDeclarations(holder.style);
    }

    // The browser's own CSS parser reads every style attribute and the stylesheet Mermaid writes into its SVG, in a document
    // that has no browsing context (its sheets are parsed but never applied and never fetch anything), and only the
    // serialised declarations it reports back are checked and written out. A check on the raw text can be bypassed by CSS
    // escapes (`f\69xed`, `\75rl(`), comments (`position:/**/fixed`) and splitting tricks; the serialised form carries none.
    var cssParserDoc = null;
    var cssCleanStyle = null;
    function cssParserDocument() {
        if (!cssParserDoc) {
            cssParserDoc = global.document.implementation.createHTMLDocument('');
            cssCleanStyle = cssParserDoc.createElement('div').style;
        }
        return cssParserDoc;
    }

    var BRACKET_DEPTH = { '(': 1, '[': 1, ')': -1, ']': -1 };

    // What one character of a selector list outside a quoted string means: 'split', 'reject' or '' (part of a selector).
    function scanSelectorCharacter(scan, ch) {
        var change = BRACKET_DEPTH[ch];
        if (change) {
            scan.depth += change;
            return scan.depth < 0 ? 'reject' : '';
        }
        if (ch === '"' || ch === "'") {
            scan.quote = ch;
            return '';
        }
        if (scan.depth !== 0) return '';
        if (ch === ',') return 'split';
        return ch === '+' || ch === '~' ? 'reject' : '';
    }

    // The comma-separated selectors of a rule, or null when the text cannot be split safely or uses a sibling combinator
    // (`#id ~ p`, `#id + p`), which would reach elements outside the diagram.
    function splitScopedSelectors(text) {
        var parts = [], scan = { depth: 0, quote: '' }, start = 0;
        for (var i = 0; i < text.length; i++) {
            var ch = text.charAt(i);
            if (ch === '\\') {
                i++;
            } else if (scan.quote) {
                if (ch === scan.quote) scan.quote = '';
            } else {
                var meaning = scanSelectorCharacter(scan, ch);
                if (meaning === 'reject') return null;
                if (meaning === 'split') {
                    parts.push(text.slice(start, i));
                    start = i + 1;
                }
            }
        }
        if (scan.depth !== 0 || scan.quote) return null;
        parts.push(text.slice(start));
        return parts;
    }

    function safeDeclarations(source) {
        if (source.length > MAX_STYLE_DECLARATIONS) return '';
        cssParserDocument();
        var target = cssCleanStyle;
        target.cssText = '';
        for (var i = 0; i < source.length; i++) {
            var property = source[i];
            var value = source.getPropertyValue(property);
            if (isSafeDeclaration(property, value)) target.setProperty(property, value, source.getPropertyPriority(property));
        }
        return target.cssText;
    }

    // Mermaid writes one <style> into every SVG and prefixes each of its rules with the SVG's own id. A stylesheet inside an
    // inline SVG applies to the whole page, so only plain rules whose every selector starts at that id are kept; @import,
    // @font-face, @media and the like (Mermaid 10 writes none) and every unsafe declaration are dropped.
    function sanitizeScopedStylesheet(cssText, scopeId) {
        var doc = cssParserDocument();
        var style = doc.createElement('style');
        style.textContent = String(cssText || '');
        doc.head.appendChild(style);
        var scope = new RegExp('^#' + global.CSS.escape(scopeId) + '(?![\\w-])');
        var rules = [];
        Array.prototype.forEach.call(style.sheet ? style.sheet.cssRules : [], function(rule) {
            if (rule.type !== 1) return;
            var selectors = splitScopedSelectors(rule.selectorText);
            if (!selectors || !selectors.every(function(selector) { return scope.test(selector.trim()); })) return;
            var body = safeDeclarations(rule.style);
            var text = rule.selectorText + '{' + body + '}';
            // A '<' could end the element's raw text when the markup is parsed again, so such a rule is dropped.
            if (body && text.indexOf('<') < 0) rules.push(text);
        });
        style.remove();
        return rules.join('\n');
    }

    // Addresses that could read a local file or carry anything but a raster picture are removed.
    function removeUnsafeAddresses(node) {
        URL_ATTRS.forEach(function(attr) {
            if (!node.hasAttribute(attr)) return;
            var val = node.getAttribute(attr).replace(/[\u0000-\u0020]+/g, '');
            if (/^file:/i.test(val) || (/^data:/i.test(val) && !/^data:image\/(?:png|jpe?g|gif|webp|avif)[;,]/i.test(val))) {
                node.removeAttribute(attr);
            }
        });
    }

    function cleanStyleOf(node) {
        if (!node.hasAttribute('style')) return;
        var cleanStyle = sanitizeStyleAttribute(node.getAttribute('style'));
        if (cleanStyle) {
            node.setAttribute('style', cleanStyle);
        } else {
            node.removeAttribute('style');
        }
    }

    function ensureDOMPurifyURIHook(purify) {
        if (!purify || typeof purify.addHook !== 'function' || purify.__markviewURIHookInstalled) return;
        purify.__markviewURIHookInstalled = true;
        purify.addHook('afterSanitizeAttributes', function(node) {
            if (!node || !node.hasAttribute) return;
            removeUnsafeAddresses(node);
            cleanStyleOf(node);
        });
    }

    function sanitizeHtml(rawHTML, profile) {
        var purify = global.DOMPurify;
        if (purify && typeof purify.sanitize === 'function') {
            ensureDOMPurifyURIHook(purify);
            var cfg = SANITIZE_PROFILES[profile] || SANITIZE_PROFILES.markdown;
            return purify.sanitize(String(rawHTML || ''), {
                USE_PROFILES: { html: true, svg: true, mathMl: true },
                ADD_TAGS: cfg.ADD_TAGS,
                ADD_ATTR: cfg.ADD_ATTR,
                ALLOW_DATA_ATTR: true,
                DATA_URI_TAGS: [],
                ALLOW_UNKNOWN_PROTOCOLS: false,
                ALLOWED_URI_REGEXP: cfg.ALLOWED_URI_REGEXP,
                FORBID_TAGS: cfg.FORBID_TAGS,
                FORBID_ATTR: COMMON_FORBID_ATTR
            });
        }
        return '<pre class="sanitization-error">' + escapeHtml(rawHTML) + '</pre>';
    }

    // Mermaid (securityLevel 'strict') keeps its whole theme in a <style> inside the SVG, so this profile, and only this one,
    // lets <style> through: its text is rebuilt rule by rule by sanitizeScopedStylesheet and the element is removed when
    // nothing safe is left or when the SVG has no id to scope the rules to.
    function sanitizeMermaidSvg(rawSVG) {
        var purify = global.DOMPurify;
        if (purify && typeof purify.sanitize === 'function') {
            ensureDOMPurifyURIHook(purify);
            var body = purify.sanitize(String(rawSVG || ''), {
                USE_PROFILES: { svg: true, svgFilters: true, html: true },
                ADD_TAGS: ['foreignObject'],
                // Mermaid writes its node labels as HTML inside <foreignObject>; DOMPurify 3 keeps only <annotation-xml> as an
                // HTML integration point by default and would empty every label.
                HTML_INTEGRATION_POINTS: { 'foreignobject': true, 'annotation-xml': true },
                ALLOW_DATA_ATTR: false,
                ALLOW_UNKNOWN_PROTOCOLS: false,
                FORBID_TAGS: COMMON_FORBID_TAGS.filter(function(tag) { return tag !== 'style'; }),
                FORBID_ATTR: ['onerror', 'onload', 'onclick', 'onmouseover', 'onmouseenter', 'onmouseleave', 'onfocus', 'onblur'],
                RETURN_DOM: true
            });
            var svg = body.querySelector('svg');
            var scopeId = svg ? svg.getAttribute('id') : '';
            Array.prototype.forEach.call(body.querySelectorAll('style'), function(style) {
                var css = scopeId ? sanitizeScopedStylesheet(style.textContent, scopeId) : '';
                if (css) style.textContent = css; else style.remove();
            });
            return body.innerHTML;
        }
        return '<pre class="sanitization-error">Sanitizer unavailable.</pre>';
    }

    global.mvKit.sanitizeHtml = sanitizeHtml;
    global.mvKit.sanitizeMermaidSvg = sanitizeMermaidSvg;
})(typeof window !== 'undefined' ? window : globalThis);
