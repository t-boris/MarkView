// UI Studio page runtime: the source metadata frameworks leave on elements (development builds), and what a selection says
// about an element.
(function (A, config) {
  'use strict';
  if (!A.ready) return;   // no configuration, already installed, or no bridge to MarkView (the first part returned early)
  Object.assign(A, { describe, instancesOf, selectorOf, similarElements, tagLabel });

  // MARK: Source metadata of frameworks (development builds)

  function tagLabel(el) {
    var text = el.tagName.toLowerCase();
    if (el.id) text += '#' + el.id;
    var classes = (typeof el.className === 'string' ? el.className : (el.getAttribute('class') || '')).trim().split(/\s+/).filter(Boolean).slice(0, 3);
    if (classes.length) text += '.' + classes.join('.');
    return text;
  }

  // The element's position among the siblings of the same tag, from 1.
  function siblingPosition(node) {
    var index = 1;
    for (var sibling = node.previousElementSibling; sibling; sibling = sibling.previousElementSibling) if (sibling.tagName === node.tagName) index += 1;
    return index;
  }

  // The element's place under `root`: tag and position among siblings of the same tag.
  function pathFrom(root, el) {
    var parts = [];
    for (var node = el; node && node !== root && node.nodeType === 1; node = node.parentElement) {
      parts.unshift(node.tagName.toLowerCase() + ':' + siblingPosition(node));
      if (parts.length > 30) break;
    }
    return parts.join('/');
  }

  function expando(el, prefixes) {
    var keys = Object.keys(el);
    for (var i = 0; i < keys.length; i++) {
      for (var j = 0; j < prefixes.length; j++) if (keys[i].indexOf(prefixes[j]) === 0) return el[keys[i]];
    }
    return null;
  }

  function componentName(type) {
    if (!type) return '';
    if (typeof type === 'function') return type.displayName || type.name || '';
    if (typeof type === 'object') return type.displayName || componentName(type.render) || componentName(type.type) || '';
    return '';
  }

  // The first frame of the application's own code: its URL and position. A bundled chunk's position is mapped back to
  // the source file by MarkView through the chunk's source map (BUG-069).
  function frameOf(stack) {
    var lines = String(stack || '').split('\n');
    for (var i = 0; i < lines.length; i++) {
      var match = /(https?:\/\/[^\s()]+?):(\d+):(\d+)/.exec(lines[i]);
      if (!match) continue;
      if (/node_modules|\/@vite\/|\/@react-refresh|react-dom|jsx-dev-runtime|\.vite\/deps|chunk-[A-Z0-9]+\.js|%5Bturbopack%5D|\[turbopack\]/.test(match[1])) continue;
      return { url: match[1].replace(/\?.*$/, ''), line: +match[2], column: +match[3] };
    }
    return null;
  }

  // The component that rendered a fiber: its nearest ancestor that is not a plain element.
  function reactOwner(fiber) {
    var owner = fiber && fiber.return;
    while (owner && typeof owner.type === 'string') owner = owner.return;
    return owner;
  }

  // The outermost element around `el` that the same component rendered.
  function reactRootElement(el, owner) {
    var rootEl = el;
    for (var node = el.parentElement; node; node = node.parentElement) {
      var o = reactOwner(expando(node, ['__reactFiber$']));
      if (!owner || (o !== owner && o !== owner.alternate)) break;
      rootEl = node;
    }
    return rootEl;
  }

  // React 19: no element locations; the component's file comes from the stack captured when the element was made.
  // The element's own stack points at its JSX; the owner's at where the component itself was used.
  function reactGeneratedSource(el, fiber, owner, name) {
    var own = frameOf(fiber._debugStack && fiber._debugStack.stack);
    var frame = own || (owner && frameOf(owner._debugStack && owner._debugStack.stack));
    var file = frame ? frame.url : '';
    var rootEl = reactRootElement(el, owner);
    return { framework: 'react', mapping: file ? 'component' : 'none', file: file, component: name,
      generatedLine: frame ? frame.line : 0, generatedColumn: frame ? frame.column : 0, generatedOwn: !!own,
      nodeId: (file || 'react') + '|' + name + '|' + pathFrom(rootEl.parentElement, el) };
  }

  function reactSource(el) {
    var fiber = expando(el, ['__reactFiber$', '__reactInternalInstance$']);
    if (!fiber) return null;
    var owner = reactOwner(fiber);
    var name = owner ? componentName(owner.type) : '';
    var source = fiber._debugSource;
    if (source && source.fileName) {
      return { framework: 'react', mapping: 'exact', file: source.fileName, line: source.lineNumber, column: source.columnNumber || 0,
        component: name, nodeId: source.fileName + ':' + source.lineNumber + ':' + (source.columnNumber || 0) };
    }
    return reactGeneratedSource(el, fiber, owner, name);
  }

  function vueRootElement(instance) {
    return instance.subTree && instance.subTree.el && instance.subTree.el.nodeType === 1 ? instance.subTree.el : null;
  }

  function vue3Source(instance, el) {
    var type = instance.type || {};
    var root = vueRootElement(instance);
    var file = type.__file || '';
    return { framework: 'vue', mapping: file ? 'component' : 'none', file: file, component: type.name || type.__name || '',
      instanceId: 'vue:' + instance.uid, nodeId: (file || 'vue') + '|' + pathFrom(root ? root.parentElement : null, el) };
  }

  function vue2Source(node, el) {
    var options = node.__vue__.$options || {};
    return { framework: 'vue', mapping: options.__file ? 'component' : 'none', file: options.__file || '', component: options.name || '',
      instanceId: 'vue:' + node.__vue__._uid, nodeId: (options.__file || 'vue') + '|' + pathFrom(node.parentElement, el) };
  }

  function vueSource(el) {
    var instance = el.__vueParentComponent;
    if (instance) return vue3Source(instance, el);
    for (var node = el; node; node = node.parentElement) {
      if (node.__vue__) return vue2Source(node, el);
    }
    return null;
  }

  function svelteSource(el) {
    var meta = el.__svelte_meta;
    if (!meta || !meta.loc || !meta.loc.file) return null;
    // Svelte 3/4 count lines from 0 (and record a character offset); MarkView checks the line against the file.
    var line = (meta.loc.line | 0) + (typeof meta.loc.char === 'number' ? 1 : 0);
    return { framework: 'svelte', mapping: 'exact', file: meta.loc.file, line: line, column: (meta.loc.column | 0) + 1,
      nodeId: meta.loc.file + ':' + line + ':' + ((meta.loc.column | 0) + 1) };
  }

  // The element the component is attached to; null when Angular cannot say, and the path then starts at the document.
  function angularHost(ng, component) {
    try { return ng.getHostElement(component); } catch (error) { return null; }
  }

  function angularSource(el) {
    var ng = window.ng;
    if (!ng || typeof ng.getOwningComponent !== 'function') return null;
    var component = null;
    try { component = ng.getComponent(el) || ng.getOwningComponent(el); } catch (error) { return null; }
    if (!component) return null;
    var name = component.constructor && component.constructor.name || '';
    var host = angularHost(ng, component);
    return { framework: 'angular', mapping: 'component', file: '', component: name,
      nodeId: 'ng:' + name + '|' + pathFrom(host, el) };
  }

  function inspectorAttributes(el) {
    var vue = el.getAttribute('data-v-inspector');
    if (vue) {
      var parts = /^(.*):(\d+):(\d+)$/.exec(vue);
      if (parts) return { framework: 'vue', mapping: 'exact', file: parts[1], line: +parts[2], column: +parts[3], nodeId: vue };
    }
    var file = el.getAttribute('data-inspector-relative-path') || el.getAttribute('data-source-file');
    var line = el.getAttribute('data-inspector-line') || el.getAttribute('data-source-line');
    if (file && line) {
      var column = el.getAttribute('data-inspector-column') || el.getAttribute('data-source-column') || '0';
      return { framework: 'inspector', mapping: 'exact', file: file, line: +line, column: +column, nodeId: file + ':' + line + ':' + column };
    }
    return null;
  }

  function sourceOf(el) {
    return inspectorAttributes(el) || reactSource(el) || vueSource(el) || svelteSource(el) || angularSource(el)
      || { framework: '', mapping: 'none', file: '', nodeId: '' };
  }

  // Which of the elements rendered from the same source node this one is (PRE-08).
  function instancesOf(el, source) {
    if (!source.nodeId) return { index: 0, count: 1, elements: [el] };
    var same = [];
    var candidates = document.getElementsByTagName(el.tagName);
    for (var i = 0; i < candidates.length && i < 5000; i++) {
      var candidate = candidates[i];
      if (candidate === el || sourceOf(candidate).nodeId === source.nodeId) same.push(candidate);
    }
    return { index: Math.max(0, same.indexOf(el)), count: Math.max(1, same.length), elements: same };
  }

  var STYLE_NAMES = ['display', 'position', 'box-sizing', 'width', 'height', 'min-width', 'max-width', 'margin-top', 'margin-right',
    'margin-bottom', 'margin-left', 'padding-top', 'padding-right', 'padding-bottom', 'padding-left', 'border-top-width',
    'border-right-width', 'border-bottom-width', 'border-left-width', 'border-style', 'border-color', 'border-radius', 'color',
    'background-color', 'background-image', 'font-family', 'font-size', 'font-weight', 'font-style', 'line-height', 'letter-spacing',
    'text-align', 'text-transform', 'text-decoration-line', 'white-space', 'gap', 'flex-direction', 'flex-wrap', 'flex-grow',
    'flex-shrink', 'flex-basis', 'justify-content', 'align-items', 'grid-template-columns', 'grid-template-rows', 'opacity',
    'box-shadow', 'z-index', 'overflow', 'cursor', 'transform'];
  function stylesOf(el) {
    var computed = getComputedStyle(el);
    var out = {};
    STYLE_NAMES.forEach(function (name) {
      var value = computed.getPropertyValue(name);
      if (value) out[name] = value.length > 300 ? value.slice(0, 300) + '…' : value;
    });
    return out;
  }

  // The selector itself when it finds exactly one element, else ''.
  function uniqueSelector(selector) { return document.querySelectorAll(selector).length === 1 ? selector : ''; }

  function testIdSelector(el) {
    var attrs = ['data-testid', 'data-test', 'data-cy', 'data-qa'];
    for (var i = 0; i < attrs.length; i++) {
      var value = el.getAttribute(attrs[i]);
      var found = value ? uniqueSelector('[' + attrs[i] + '="' + CSS.escape(value) + '"]') : '';
      if (found) return found;
    }
    return '';
  }

  function idSelector(node) { return node.id ? uniqueSelector('#' + CSS.escape(node.id)) : ''; }

  // A selector that finds the element again for a replay: a test id or a unique id, else a path of tag positions.
  function selectorOf(el) {
    var direct = testIdSelector(el) || idSelector(el);
    if (direct) return direct;
    var parts = [];
    for (var node = el; node && node.nodeType === 1 && node !== document.documentElement; node = node.parentElement) {
      var anchor = node !== el ? idSelector(node) : '';
      if (anchor) { parts.unshift(anchor); break; }
      parts.unshift(node.tagName.toLowerCase() + ':nth-of-type(' + siblingPosition(node) + ')');
    }
    return parts.join(' > ');
  }

  function boundaryOf(el, source) {
    var tag = el.tagName.toLowerCase();
    if (tag === 'iframe' || tag === 'frame') return 'An embedded frame: elements inside it cannot be selected.';
    if (tag === 'canvas') return 'A canvas: what it draws has no elements to select.';
    if (el.tagName.indexOf('-') > 0 && el.shadowRoot === null && !el.children.length && !el.textContent.trim()
        && el.getBoundingClientRect().width > 0) return 'A custom element whose content may be in a closed shadow root: its inner elements cannot be selected.';
    if (source.mapping === 'none') return 'No development source metadata links this element to a file (a production build or an unsupported framework).';
    return '';
  }

  function comparableText(text) { return String(text || '').replace(/\s+/g, ' ').trim().slice(0, 120); }

  // With a component name, the same component; otherwise a shared class or the same text, when the fingerprint has either.
  function isSimilar(el, wanted) {
    if (wanted.component) return (sourceOf(el).component || '') === wanted.component;
    if (!wanted.classes.length && !wanted.text) return true;
    var shares = wanted.classes.some(function (name) { return el.classList.contains(name); });
    var own = comparableText(el.innerText || el.textContent);
    return shares || !!(wanted.text && own === wanted.text);
  }

  function similarityOf(fingerprint) {
    return {
      component: String(fingerprint.component || ''),
      classes: Array.isArray(fingerprint.classes) ? fingerprint.classes.map(String) : [],
      text: comparableText(fingerprint.text)
    };
  }

  function isOverlayElement(el) { return !!A.host && (el === A.host || A.host.contains(el)); }

  function similarElements(fingerprint) {
    var tag = String(fingerprint && fingerprint.tag || '').toLowerCase();
    if (!/^[a-z][a-z0-9-]*$/.test(tag)) return [];
    var wanted = similarityOf(fingerprint);
    var list = document.getElementsByTagName(tag), out = [];
    for (var i = 0; i < list.length && i < 5000 && out.length < 50; i++) {
      var el = list[i];
      if (!isOverlayElement(el) && isSimilar(el, wanted)) out.push(el);
    }
    return out;
  }

  function describe(el) {
    var rect = el.getBoundingClientRect();
    var source = sourceOf(el);
    var instances = instancesOf(el, source);
    source.instanceIndex = instances.index;
    source.instanceCount = instances.count;
    return {
      rect: { x: rect.left, y: rect.top, width: rect.width, height: rect.height },
      tag: tagLabel(el),
      selector: selectorOf(el),
      html: (el.outerHTML || '').slice(0, 40000),
      text: (el.innerText || el.textContent || '').trim().slice(0, 2000),
      // What identifies the element when its position changes (BUG-068): its classes, role and label.
      classes: Array.prototype.slice.call(el.classList || [], 0, 40),
      role: el.getAttribute('role') || '',
      label: (el.getAttribute('aria-label') || '').slice(0, 200),
      route: location.pathname + location.search + location.hash,
      url: location.href,
      styles: stylesOf(el),
      source: source,
      boundary: boundaryOf(el, source),
      parent: el.parentElement && el.parentElement !== document.documentElement ? tagLabel(el.parentElement) : '',
      viewport: { width: innerWidth, height: innerHeight, scrollX: scrollX, scrollY: scrollY }
    };
  }
})(window.__markviewStudioParts, __MARKVIEW_STUDIO_CONFIG__);
