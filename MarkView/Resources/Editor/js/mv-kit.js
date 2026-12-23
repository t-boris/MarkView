// ============================================================================
// MV-KIT & MV-BRIDGE — Shared Web Primitives & Typed Bridge Registry (AR-28, AR-29)
// The HTML, style and SVG sanitizers of mvKit are in mv-sanitize.js, which a page loads right after this file.
// ============================================================================
(function(global) {
    'use strict';

    var HTML_ESCAPES = {
        '&': '&amp;',
        '<': '&lt;',
        '>': '&gt;',
        '"': '&quot;',
        "'": '&#39;'
    };

    function escapeHtml(value) {
        if (value === null || value === undefined) return '';
        return String(value).replace(/[&<>"']/g, function(ch) {
            return HTML_ESCAPES[ch] || ch;
        });
    }

    function escapeAttr(value) {
        return escapeHtml(value).replace(/\x60/g, '&#96;');
    }

    function debounce(fn, waitMs) {
        var timer = null;
        var delay = typeof waitMs === 'number' && waitMs >= 0 ? waitMs : 150;
        return function() {
            var ctx = this;
            var args = arguments;
            if (timer !== null) clearTimeout(timer);
            timer = setTimeout(function() {
                timer = null;
                fn.apply(ctx, args);
            }, delay);
        };
    }

    function setStyles(el, styles) {
        Object.keys(styles).forEach(function(prop) {
            el.style[prop] = styles[prop];
        });
    }

    // One entry of `h`'s attributes: null, undefined and false set nothing.
    function applyAttribute(el, key, val) {
        if (val == null || val === false) return;
        if (key === 'className') {
            el.className = String(val);
        } else if (key === 'textContent') {
            el.textContent = String(val);
        } else if (key === 'style' && typeof val === 'object') {
            setStyles(el, val);
        } else if (key.indexOf('on') === 0 && typeof val === 'function') {
            el.addEventListener(key.slice(2).toLowerCase(), val);
        } else {
            el.setAttribute(key, val === true ? '' : String(val));
        }
    }

    // `h`'s children: a list of nodes and texts, one text, or one node.
    function appendChildren(el, children) {
        if (Array.isArray(children)) {
            children.forEach(function(child) {
                if (child === null || child === undefined) return;
                el.appendChild(typeof child === 'string' ? document.createTextNode(child) : child);
            });
        } else if (typeof children === 'string') {
            el.textContent = children;
        } else if (children && children.nodeType) {
            el.appendChild(children);
        }
    }

    function h(tag, attrs, children) {
        var el = document.createElement(tag);
        if (attrs && typeof attrs === 'object') {
            Object.keys(attrs).forEach(function(key) { applyAttribute(el, key, attrs[key]); });
        }
        appendChildren(el, children);
        return el;
    }

    function attachPanZoom(container, target, options) {
        if (!container || !target) return { reset: function() {} };
        var opts = options || {};
        var minScale = opts.minScale || 0.2;
        var maxScale = opts.maxScale || 5.0;
        var state = { x: 0, y: 0, scale: 1, dragging: false, startX: 0, startY: 0 };

        function apply() {
            target.style.transform = 'translate(' + state.x + 'px, ' + state.y + 'px) scale(' + state.scale + ')';
        }

        container.addEventListener('wheel', function(e) {
            e.preventDefault();
            var factor = e.deltaY < 0 ? 1.1 : 0.9;
            state.scale = Math.min(maxScale, Math.max(minScale, state.scale * factor));
            apply();
        }, { passive: false });

        container.addEventListener('mousedown', function(e) {
            if (e.button !== 0) return;
            state.dragging = true;
            state.startX = e.clientX - state.x;
            state.startY = e.clientY - state.y;
        });

        global.addEventListener('mousemove', function(e) {
            if (!state.dragging) return;
            state.x = e.clientX - state.startX;
            state.y = e.clientY - state.startY;
            apply();
        });

        global.addEventListener('mouseup', function() {
            state.dragging = false;
        });

        return {
            reset: function() {
                state.x = 0;
                state.y = 0;
                state.scale = 1;
                apply();
            },
            getState: function() {
                return { x: state.x, y: state.y, scale: state.scale };
            }
        };
    }

    // Typed JS -> Swift messages (AR-28). The app gives each page the one contract (Editor/js/bridge-contract.json) as
    // window.mvBridgeContract before any script runs; `send` checks a message against it and refuses what the app would refuse:
    // a channel or type that is not declared, a missing or mistyped field. A refusal is logged to the console with the type and
    // field names (never the values) and nothing is posted. The Swift side (TypedWebBridge) validates the same declaration again.
    var BRIDGE_KINDS = { string: 1, int: 1, number: 1, boolean: 1, object: 1, array: 1, any: 1 };
    var UUID_PATTERN = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
    var compiledContract = null;
    var compiledFrom = null;
    var warnedNoContract = false;

    // A spec is a type name (a primitive or a definition), optionally ending in `?`, or an object with `type` and its options.
    function readSpec(raw) {
        var options = {};
        var typeName = raw;
        if (typeof raw !== 'string') {
            if (!raw || typeof raw !== 'object' || typeof raw.type !== 'string') throw new Error('not a type');
            typeName = raw.type;
            options = raw;
        }
        var optional = options.optional === true;
        if (typeName.charAt(typeName.length - 1) === '?') {
            optional = true;
            typeName = typeName.slice(0, -1);
        }
        return { typeName: typeName, options: options, optional: optional };
    }

    // A name that is not a primitive: the definition of that name, optional when either of the two says so.
    function compileDefinition(read, definitions, depth) {
        if (!definitions || !definitions[read.typeName]) throw new Error('unknown type ' + read.typeName);
        var resolved = compileSpec(definitions[read.typeName], definitions, depth + 1);
        resolved.optional = read.optional || resolved.optional;
        return resolved;
    }

    function compileSpec(raw, definitions, depth) {
        if (depth > 8) throw new Error('definitions nest too deep');
        var read = readSpec(raw);
        if (!BRIDGE_KINDS[read.typeName]) return compileDefinition(read, definitions, depth);
        var options = read.options;
        var spec = {
            kind: read.typeName,
            optional: read.optional,
            nonEmpty: options.nonEmpty === true,
            min: typeof options.min === 'number' ? options.min : null,
            max: typeof options.max === 'number' ? options.max : null,
            maxItems: typeof options.maxItems === 'number' ? options.maxItems : null,
            allowed: null,
            isUUID: options.format === 'uuid',
            fields: null,
            items: null
        };
        if (Array.isArray(options.enum)) {
            spec.allowed = Object.create(null);
            options.enum.forEach(function(value) { spec.allowed[value] = true; });
        }
        if (options.fields) spec.fields = compileFields(options.fields, definitions);
        if (options.items !== undefined) spec.items = compileSpec(options.items, definitions, depth + 1);
        return spec;
    }

    function compileFields(fields, definitions) {
        var compiled = {};
        Object.keys(fields).forEach(function(name) { compiled[name] = compileSpec(fields[name], definitions, 0); });
        return compiled;
    }

    function compileContract(contract) {
        var channels = Object.create(null);
        var definitions = contract.definitions || {};
        Object.keys(contract.channels).forEach(function(channelName) {
            var messages = Object.create(null);
            var declared = contract.channels[channelName].messages;
            Object.keys(declared).forEach(function(type) {
                var entry = declared[type];
                var payload = entry.fields
                    ? { kind: 'object', optional: false, fields: compileFields(entry.fields, definitions) }
                    : { kind: 'array', optional: false, items: compileSpec(entry.items, definitions, 0) };
                messages[type] = { payload: payload, mainFrameOnly: entry.mainFrameOnly === true };
            });
            channels[channelName] = messages;
        });
        return channels;
    }

    function contractChannels() {
        var contract = global.mvBridgeContract;
        if (!contract || typeof contract !== 'object' || !contract.channels) return null;
        if (compiledFrom !== contract) {
            compiledContract = compileContract(contract);
            compiledFrom = contract;
        }
        return compiledContract;
    }

    function stringProblem(spec, value, path) {
        if (typeof value !== 'string') return path + ' is not a string';
        if (spec.nonEmpty && value.length === 0) return path + ' is empty';
        if (spec.allowed && spec.allowed[value] !== true) return path + ' is not a declared value';
        if (spec.isUUID && !UUID_PATTERN.test(value)) return path + ' is not a UUID';
        return '';
    }

    function boundsProblem(spec, value, path) {
        if (spec.min !== null && value < spec.min) return path + ' is below its minimum';
        if (spec.max !== null && value > spec.max) return path + ' is above its maximum';
        return '';
    }

    function numberProblem(spec, value, path) {
        if (typeof value !== 'number') return path + ' is not a ' + (spec.kind === 'int' ? 'whole number' : 'number');
        if (!isFinite(value)) return path + ' is not finite';
        if (spec.kind === 'int' && (Math.floor(value) !== value || Math.abs(value) > 9007199254740992)) return path + ' is not a whole number';
        return boundsProblem(spec, value, path);
    }

    function objectProblem(spec, value, path) {
        if (typeof value !== 'object' || Array.isArray(value)) return path + ' is not an object';
        var names = spec.fields ? Object.keys(spec.fields) : [];
        for (var i = 0; i < names.length; i++) {
            var problem = bridgeProblem(spec.fields[names[i]], value[names[i]], path + '.' + names[i]);
            if (problem) return problem;
        }
        return '';
    }

    function arrayProblem(spec, value, path) {
        if (!Array.isArray(value)) return path + ' is not an array';
        if (spec.maxItems !== null && value.length > spec.maxItems) return path + ' has too many items';
        if (!spec.items) return '';
        for (var j = 0; j < value.length; j++) {
            var problem = bridgeProblem(spec.items, value[j], path + '[' + j + ']');
            if (problem) return problem;
        }
        return '';
    }

    var BRIDGE_CHECKS = {
        any: function() { return ''; },
        string: stringProblem,
        int: numberProblem,
        number: numberProblem,
        boolean: function(spec, value, path) { return typeof value === 'boolean' ? '' : path + ' is not a boolean'; },
        object: objectProblem,
        array: arrayProblem
    };

    // What is wrong with `value` against `spec`, or ''. Names the field and the rule, never the value.
    function bridgeProblem(spec, value, path) {
        if (value === undefined || value === null) return spec.optional ? '' : path + ' is missing';
        var check = BRIDGE_CHECKS[spec.kind];
        return check ? check(spec, value, path) : path + ' has an unknown type';
    }

    // The reason `send` would refuse this message, or ''.
    function outboundProblem(channel, type, payload) {
        var channels = contractChannels();
        if (!channels) return 'no bridge contract on this page';
        var messages = channels[channel];
        if (!messages) return 'channel ' + channel + ' is not in the contract';
        var message = messages[String(type)];
        if (!message) return channel + '/' + String(type) + ' is not in the contract';
        if (payload === undefined && message.payload.kind === 'object') payload = {};
        var problem = bridgeProblem(message.payload, payload, 'payload');
        return problem ? channel + '/' + type + ': ' + problem : '';
    }

    var mvBridge = {
        // Posts one message to the app. Returns false when the message was refused or the page has no app to send it to.
        send: function(type, payload, channel) {
            var name = channel || 'bridge';
            var problem = outboundProblem(name, type, payload);
            if (problem) {
                if (problem === 'no bridge contract on this page') {
                    if (warnedNoContract) return false;
                    warnedNoContract = true;
                }
                if (global.console && global.console.error) global.console.error('[mvBridge] refused: ' + problem);
                return false;
            }
            var handler = global.webkit && global.webkit.messageHandlers && global.webkit.messageHandlers[name];
            if (!handler) return false;
            handler.postMessage({
                type: type,
                payload: payload !== undefined ? payload : {},
                doc: global.mvDocumentId || ''
            });
            return true;
        }
    };

    global.mvKit = {
        escapeHtml: escapeHtml,
        escapeAttr: escapeAttr,
        debounce: debounce,
        h: h,
        attachPanZoom: attachPanZoom
    };
    global.mvEscapeHtml = escapeHtml;
    global.mvBridge = mvBridge;
})(typeof window !== 'undefined' ? window : globalThis);
