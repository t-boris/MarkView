// Values of the simulation: provenance labels, argument schemas and the small
// grammar of pure expressions it evaluates. Source text and fixtures are data only.
(function (O) {
    'use strict';

    const supplied = 'Simulation input · assumption';
    const derived = 'Derived from source and simulation inputs';
    const unknown = Symbol('unknown');
    const key = source => O.siteKey(source);
    const own = (obj, name) => obj != null && Object.prototype.hasOwnProperty.call(obj, name);
    const object = x => x !== null && typeof x === 'object' && !Array.isArray(x);
    const show = raw => raw === unknown || raw === undefined ? undefined : JSON.stringify(raw);
    function value(expression, raw, origin = derived, type = '', destination = '') {
        return { expression, representation: show(raw), origin, type, destination };
    }
    function bytes(expression, data, destination) {
        const preview = Array.from(data.slice(0, 32), b => '0x' + b.toString(16).padStart(2, '0')).join(' ');
        const size = data.length + (data.length === 1 ? ' byte' : ' bytes');
        return { expression, type: '[]byte · UTF-8', origin: derived, destination,
            representation: (preview || '[]') + (data.length > 32 ? ' …' : '') + ' · ' + size };
    }

    const scalar = /^(?:string|bool|boolean|number|u?int(?:8|16|32|64)?|float(?:32|64)|Int|String|Bool|Double)$/;
    function schemaFor(type, source, sites) {
        if (scalar.test(type)) return { type };
        const matches = declarationsFor(type, source, sites);
        if (matches.length !== 1 || !matches[0].members.length) return null;
        const fields = [];
        for (const member of matches[0].members) {
            const field = scalarField(member);
            if (!field) return null;
            fields.push(field);
        }
        return { type, fields };
    }
    // A declaration counts when it shares the file of the use or records that use.
    function declarationsFor(type, source, sites) {
        const name = type?.split('.').pop();
        return (sites.declarations || []).filter(d => d.name === name &&
            (d.source.filePath === source.filePath || d.uses?.some(use => key(use.source) === key(source))));
    }
    function scalarField(member) {
        const pair = member.role.match(/^(?:let |var |readonly )?(\w+)(?:\s*:\s*|\s+)(\w+)\s*[,;]?$/);
        return pair && scalar.test(pair[2]) ? { name: pair[1], type: pair[2] } : null;
    }
    function seed(schema) {
        if (schema.fields) return Object.fromEntries(schema.fields.map(field => [field.name, seed(field)]));
        if (/^string$/i.test(schema.type)) return '';
        return /^bool/i.test(schema.type) ? false : 0;
    }
    function validate(raw, schema, path) {
        if (schema.fields) return validateFields(raw, schema, path);
        const type = schema.type;
        const integer = type.match(/^(u?)int(\d+)?$/i);
        if (integer) return inRange(raw, integer) ? '' : path + ' expects ' + type + ' (safe integer)';
        return matchesScalar(raw, type) ? '' : path + ' expects ' + type;
    }
    function validateFields(raw, schema, path) {
        if (!object(raw)) return path + ' expects ' + schema.type;
        for (const field of schema.fields) {
            const error = validate(own(raw, field.name) ? raw[field.name] : undefined, field, path + '.' + field.name);
            if (error) return error;
        }
        const extra = Object.keys(raw).find(k => !schema.fields.some(f => f.name === k));
        return extra === undefined ? '' : path + '.' + extra + ' is not a field of ' + schema.type;
    }
    function inRange(raw, integer) {
        const bits = Number(integer[2] || 64);
        if (!Number.isSafeInteger(raw)) return false;
        if (integer[1]) return raw >= 0 && raw < 2 ** bits;
        return raw >= -(2 ** (bits - 1)) && raw < 2 ** (bits - 1);
    }
    function matchesScalar(raw, type) {
        if (/^string$/i.test(type)) return typeof raw === 'string';
        return /^bool/i.test(type) ? typeof raw === 'boolean' : Number.isFinite(raw);
    }

    // Only evaluate a small grammar of pure expressions. Opaque parameters
    // never enter the environment, even when their text resembles a value.
    function evaluate(text, env, depth = 0) {
        if (!text || depth > 12) return unknown;
        const expr = text.trim().replace(/;$/, '');
        const inner = part => evaluate(part, env, depth + 1);
        if (/^\([^()]*\)$/.test(expr)) return inner(expr.slice(1, -1));
        const binary = expr.match(/^([\w.]+)\s*(===?|!==?|>=?|<=?|\+|-|\*)\s*(-?[\w.]+)$/);
        if (binary) return binaryValue(inner(binary[1]), inner(binary[3]), binary[2]);
        if (expr.startsWith('!')) return negation(inner(expr.slice(1)));
        const literal = literalValue(expr);
        if (literal !== unknown) return literal;
        const conversion = expr.match(/^string\(([\w.]+)\)$/);
        if (conversion) return decoded(inner(conversion[1]));
        return member(expr, env);
    }
    function negation(raw) {
        return typeof raw === 'boolean' ? !raw : unknown;
    }
    function decoded(data) {
        return data instanceof Uint8Array ? new TextDecoder().decode(data) : unknown;
    }
    function literalValue(expr) {
        if (/^-?\d+(?:\.\d+)?$/.test(expr) && Math.abs(Number(expr)) <= Number.MAX_SAFE_INTEGER) return Number(expr);
        if (expr === 'true' || expr === 'false') return expr === 'true';
        if (expr === 'null' || expr === 'nil') return null;
        return unknown;
    }
    function member(expr, env) {
        if (!/^\w+(?:\.\w+)*$/.test(expr)) return unknown;
        const [name, ...parts] = expr.split('.');
        let raw = env.has(name) ? env.get(name) : unknown;
        for (const field of parts) raw = own(raw, field) ? raw[field] : unknown;
        return raw;
    }
    function binaryValue(a, b, op) {
        if (a === unknown || b === unknown) return unknown;
        if (op.startsWith('=') || op.startsWith('!')) return equality(a, b, op);
        if (!Number.isFinite(a) || !Number.isFinite(b)) return unknown;
        return orders.has(op) ? orders.get(op)(a, b) : arithmetic(a, b, op);
    }
    const orders = new Map([['>', (a, b) => a > b], ['<', (a, b) => a < b],
        ['>=', (a, b) => a >= b], ['<=', (a, b) => a <= b]]);
    // Object identity is not modeled, and loose comparison across types is left undecided.
    function equality(a, b, op) {
        if (comparesObjects(a, b)) return unknown;
        if (op.length === 2 && typeof a !== typeof b) return unknown;
        return op.startsWith('!') ? a !== b : a === b;
    }
    function comparesObjects(a, b) {
        return a !== null && b !== null && (typeof a === 'object' || typeof b === 'object');
    }
    function arithmetic(a, b, op) {
        const result = op === '+' ? a + b : op === '-' ? a - b : a * b;
        return Number.isFinite(result) && Math.abs(result) <= Number.MAX_SAFE_INTEGER ? result : unknown;
    }

    /** Shared by the plan, the run and its operations; the later files add to it. */
    O.simulationKit = { supplied, derived, unknown, key, own, object, show, value, bytes, schemaFor, seed, validate, evaluate };
})(window["MVOrganism"]);
