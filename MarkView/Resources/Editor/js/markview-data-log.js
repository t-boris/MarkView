// Data viewers: logs, with levels, search, error navigation and following the end of the file.
//
// A view is the state of one open log: its lines, which levels show, the search and the cursor.
(function (data) {
    'use strict';


    const LEVELS = ['fatal', 'error', 'warn', 'info', 'debug', 'trace', 'other'];
    const LEVEL_WORDS = /\b(FATAL|CRITICAL|CRIT|EMERG(?:ENCY)?|ALERT|ERROR|ERR|SEVERE|WARN(?:ING)?|NOTICE|INFO|DEBUG|DBG|TRACE|VERBOSE)\b/i;
    const TIMESTAMP = /^(\[?\d{4}-\d{2}-\d{2}[T ]\d{2}:\d{2}:\d{2}(?:[.,]\d+)?(?:Z|[+-]\d{2}:?\d{2})?\]?|\[?\d{2}\/\w{3}\/\d{4}:\d{2}:\d{2}:\d{2}[^\]]*\]?|\w{3} [ \d]\d \d{2}:\d{2}:\d{2}|\d{2}:\d{2}:\d{2}(?:[.,]\d+)?)/;
    // Tried in this order against the level word.
    /** @type {Array<[string, RegExp]>} */
    const LEVEL_PATTERNS = [['fatal', /fatal|crit|emerg|alert/], ['error', /err|severe/], ['warn', /warn/],
                            ['info', /info|notice/], ['debug', /debug|dbg/], ['trace', /trace|verbose/]];
    // Numeric levels of JSON logs (pino, bunyan), highest first.
    /** @type {Array<[number, string]>} */
    const LEVEL_NUMBERS = [[60, 'fatal'], [50, 'error'], [40, 'warn'], [30, 'info'], [20, 'debug']];
    const H = 18;

    function levelOf(word) {
        const w = word.toLowerCase();
        const match = LEVEL_PATTERNS.find(([, pattern]) => pattern.test(w));
        return match ? match[0] : 'other';
    }

    function levelOfValue(v) {
        if (typeof v === 'string') return levelOf(v);
        if (typeof v !== 'number') return null;
        const match = LEVEL_NUMBERS.find(([floor]) => v >= floor);
        return match ? match[1] : 'trace';
    }

    // The parsed object, or null when the line only looks like JSON.
    function parsedJSON(text) {
        try { return JSON.parse(text); } catch (e) { return null; }
    }

    function jsonLevel(text) {
        if (text.charCodeAt(0) !== 123 /* { */) return null;
        const o = parsedJSON(text);
        if (!o) return null;
        return levelOfValue(o.level ?? o.severity ?? o.lvl ?? o.levelname ?? o.log_level ?? (o.log && o.log.level));
    }

    function lineLevel(t, previous) {
        const fromJSON = jsonLevel(t);
        if (fromJSON) return fromJSON;
        const m = t.slice(0, 200).match(LEVEL_WORDS);
        if (m) return levelOf(m[1]);
        if (/^\s+(at |\.\.\.|Caused by)|^\s{2,}\S|^Traceback|^\s*File \x22/.test(t)) return previous; // continuation
        return 'other';
    }

    /** Lines with their level (JSON logs by their level field; stack traces inherit). */
    function analyseLog(text) {
        const raw = text.split(/\r?\n/);
        if (raw.length && raw[raw.length - 1] === '') raw.pop();
        const lines = new Array(raw.length);
        let previous = 'other';
        for (let i = 0; i < raw.length; i++) {
            previous = lineLevel(raw[i], previous);
            lines[i] = { text: raw[i], level: previous };
        }
        return lines;
    }

    function createView(bytes) {
        return {
            lines: analyseLog(data.decodeText(bytes)),
            show: { fatal: true, error: true, warn: true, info: true, debug: true, trace: true, other: true },
            query: '', regex: false, caseSensitive: false, onlyMatches: false, wrap: false, follow: false,
            visible: [],     // indices into lines
            matches: [],     // positions in `visible` that match
            currentMatch: -1, cursor: -1,
            queryTimer: undefined,
        };
    }

    function mountView(root, name, view) {
        root.innerHTML = `
          <div class="dv-bar">
            <span class="dv-title">${data.esc(name)}</span><span class="dv-meta dv-count"></span>
            <span class="dv-level"></span>
            <span class="dv-spacer"></span>
            <input type="search" class="dv-q" placeholder="Search (⌘F)">
            <button class="dv-btn dv-re" title="Regular expression">.*</button>
            <button class="dv-btn dv-case" title="Match case">Aa</button>
            <button class="dv-btn dv-only" title="Show only matching lines">Only matches</button>
            <button class="dv-btn dv-prev" title="Previous match (⇧↩)">↑</button>
            <button class="dv-btn dv-next" title="Next match (↩)">↓</button>
            <span class="dv-meta dv-mcount"></span>
            <button class="dv-btn dv-err" title="Next error or fatal line">Next error</button>
            <button class="dv-btn dv-wrap">Wrap</button>
            <button class="dv-btn dv-follow" title="Follow the end of the file as it grows">Follow</button>
          </div>
          <div class="dv-msg"></div>
          <div class="dv-body"><div class="dv-log"></div><div class="dv-side"></div></div>`;
        view.$ = (s) => /** @type {any} */ (root.querySelector(s));
        view.body = view.$('.dv-log');
        view.side = view.$('.dv-side');
        view.msg = view.$('.dv-msg');
    }

    function pattern(view) {
        const query = view.query;
        if (!query) return null;
        try { return new RegExp(view.regex ? query : query.replace(/[.*+?^${}()|[\]\\]/g, '\\$&'), view.caseSensitive ? 'g' : 'gi'); }
        catch (e) {
            view.msg.textContent = 'Regular expression: ' + e.message;
            view.msg.classList.add('error');
            return null;
        }
    }

    function levelButton(view, level, count) {
        return '<button class="dv-btn' + (view.show[level] ? ' on' : '') + '" data-level="' + level + '">' + level[0].toUpperCase() + level.slice(1) + '<span class="n">' + data.fmtCount(count) + '</span></button>';
    }

    // Alt-click shows one level alone.
    function chooseLevel(view, level, alone) {
        if (alone) LEVELS.forEach((x) => view.show[x] = x === level);
        else view.show[level] = !view.show[level];
        refilter(view);
        levelBar(view);
    }

    function levelBar(view) {
        const counts = {};
        LEVELS.forEach((l) => counts[l] = 0);
        view.lines.forEach((l) => counts[l.level]++);
        const bar = view.$('.dv-level');
        bar.innerHTML = LEVELS.filter((l) => counts[l] > 0).map((l) => levelButton(view, l, counts[l])).join('');
        bar.querySelectorAll('button').forEach((b) => b.addEventListener('click', (e) => chooseLevel(view, b.dataset.level, e.altKey)));
    }

    function isHit(re, text) {
        if (!re) return false;
        re.lastIndex = 0;
        return re.test(text);
    }

    function collectLines(view, re) {
        view.visible = [];
        view.matches = [];
        for (let i = 0; i < view.lines.length; i++) {
            if (!view.show[view.lines[i].level]) continue;
            const hit = isHit(re, view.lines[i].text);
            if (view.onlyMatches && re && !hit) continue;
            if (hit) view.matches.push(view.visible.length);
            view.visible.push(i);
        }
    }

    function showCounts(view, re) {
        const { lines, visible, matches } = view;
        view.$('.dv-count').textContent = data.fmtCount(lines.length) + ' lines' + (visible.length !== lines.length ? ' · ' + data.fmtCount(visible.length) + ' shown' : '');
        view.$('.dv-mcount').textContent = re ? data.fmtCount(matches.length) + ' matches' : '';
    }

    function refilter(view, keepScroll) {
        view.msg.textContent = '';
        view.msg.classList.remove('error');
        const re = pattern(view);
        collectLines(view, re);
        showCounts(view, re);
        if (view.currentMatch >= view.matches.length) view.currentMatch = -1;
        paint(view);
        if (view.follow) view.body.scrollTop = view.body.scrollHeight;
        else if (!keepScroll && view.matches.length && re) goMatch(view, 0);
    }

    function tsMark(html) {
        const m = html.match(TIMESTAMP);
        return m ? '<span class="ts">' + m[0] + '</span>' + html.slice(m[0].length) : html;
    }

    function highlight(text, re) {
        const esc = data.esc;
        if (!re) return tsMark(esc(text));
        let out = '', last = 0, m;
        re.lastIndex = 0;
        while ((m = re.exec(text)) && m[0].length) {
            out += esc(text.slice(last, m.index)) + '<mark>' + esc(m[0]) + '</mark>';
            last = m.index + m[0].length;
        }
        return out + esc(text.slice(last));
    }

    function lineHTML(view, position) {
        const index = view.visible[position];
        const line = view.lines[index];
        return '<div class="ln ' + line.level + (position === view.cursor ? ' cur' : '') + '" data-pos="' + position + '"><span class="no">' + (index + 1) + '</span><span class="tx">'
            + highlight(line.text.length > 5000 ? line.text.slice(0, 5000) + '…' : line.text, pattern(view)) + '</span></div>';
    }

    function linesHTML(view, from, to) {
        let html = '';
        for (let p = from; p < to; p++) html += lineHTML(view, p);
        return html;
    }

    // Wrapped lines have different heights: render them all (capped).
    function paintWrapped(view) {
        const total = view.visible.length;
        const cap = Math.min(total, 20000);
        let html = linesHTML(view, 0, cap);
        if (total > cap) html += '<div class="ln"><span class="no"></span><span class="tx">… ' + data.fmtCount(total - cap) + ' more lines: turn Wrap off to see them</span></div>';
        view.body.innerHTML = html;
    }

    function paint(view) {
        if (view.wrap) { paintWrapped(view); return; }
        const body = view.body;
        const top = Math.max(0, Math.floor(body.scrollTop / H) - 30);
        const end = Math.min(view.visible.length, top + Math.ceil(body.clientHeight / H) + 60);
        body.innerHTML = '<div style="height:' + (top * H) + 'px"></div>' + linesHTML(view, top, end)
            + '<div style="height:' + ((view.visible.length - end) * H) + 'px"></div>';
    }

    function scrollToPosition(view, position) {
        view.cursor = position;
        if (view.wrap) {
            paint(view);
            const el = view.body.querySelector('[data-pos="' + position + '"]');
            if (el) el.scrollIntoView({ block: 'center' });
            return;
        }
        view.body.scrollTop = Math.max(0, position * H - view.body.clientHeight / 2);
        paint(view);
    }

    // `delta` 0 goes to the first match.
    function nextMatchIndex(view, delta) {
        const count = view.matches.length;
        if (delta === 0) return 0;
        if (view.currentMatch < 0) return delta >= 0 ? 0 : count - 1;
        return (view.currentMatch + delta + count) % count;
    }

    function goMatch(view, delta) {
        if (!view.matches.length) return;
        view.currentMatch = nextMatchIndex(view, delta);
        view.$('.dv-mcount').textContent = (view.currentMatch + 1) + ' / ' + data.fmtCount(view.matches.length);
        scrollToPosition(view, view.matches[view.currentMatch]);
    }

    function nextError(view) {
        const start = view.cursor + 1;
        const count = view.visible.length;
        for (let k = 0; k < count; k++) {
            const p = (start + k) % count;
            const level = view.lines[view.visible[p]].level;
            if (level === 'error' || level === 'fatal') { scrollToPosition(view, p); return; }
        }
        view.msg.textContent = 'No error lines among those shown.';
    }

    // The line with the JSON it carries laid out, or as written.
    function lineDetail(text) {
        const brace = text.indexOf('{');
        const laidOut = brace >= 0 ? data.formattedJSON(text.slice(brace)) : null;
        return data.esc(laidOut ?? text);
    }

    function showLine(view, position) {
        const line = view.lines[view.visible[position]];
        view.side.innerHTML = '<h4>Line ' + (view.visible[position] + 1) + ' · ' + line.level + '</h4><pre>' + lineDetail(line.text) + '</pre>';
        view.side.classList.add('visible');
    }

    function selectLine(view, e) {
        const ln = e.target.closest('.ln[data-pos]');
        if (!ln) return;
        view.cursor = +ln.dataset.pos;
        paint(view);
        showLine(view, view.cursor);
    }

    function wireSearch(view) {
        const input = view.$('.dv-q');
        input.addEventListener('input', () => {
            view.query = input.value;
            view.currentMatch = -1;
            clearTimeout(view.queryTimer);
            view.queryTimer = setTimeout(() => refilter(view), 200);
        });
        input.addEventListener('keydown', (e) => { if (e.key === 'Enter') { e.preventDefault(); goMatch(view, e.shiftKey ? -1 : 1); } });
        const toggle = (sel, key) => view.$(sel).addEventListener('click', () => {
            view[key] = !view[key];
            view.$(sel).classList.toggle('on', view[key]);
            refilter(view, true);
        });
        toggle('.dv-re', 'regex');
        toggle('.dv-case', 'caseSensitive');
        toggle('.dv-only', 'onlyMatches');
        view.$('.dv-prev').addEventListener('click', () => goMatch(view, -1));
        view.$('.dv-next').addEventListener('click', () => goMatch(view, 1));
    }

    function toggleWrap(view) {
        view.wrap = !view.wrap;
        view.body.classList.toggle('wrap', view.wrap);
        view.$('.dv-wrap').classList.toggle('on', view.wrap);
        paint(view);
    }

    function toggleFollow(view) {
        view.follow = !view.follow;
        view.$('.dv-follow').classList.toggle('on', view.follow);
        if (view.follow) view.body.scrollTop = view.body.scrollHeight;
    }

    function wireView(view) {
        view.body.addEventListener('scroll', () => { if (!view.wrap) paint(view); });
        view.body.addEventListener('click', (e) => selectLine(view, e));
        wireSearch(view);
        view.$('.dv-err').addEventListener('click', () => nextError(view));
        view.$('.dv-wrap').addEventListener('click', () => toggleWrap(view));
        view.$('.dv-follow').addEventListener('click', () => toggleFollow(view));
    }

    function reload(view, next) {
        const body = view.body;
        const atEnd = body.scrollTop + body.clientHeight >= body.scrollHeight - 4;
        view.lines = analyseLog(data.decodeText(next));
        levelBar(view);
        refilter(view, true);
        if (view.follow || atEnd) body.scrollTop = body.scrollHeight;
    }

    // ⌘F goes to the log's own search while the data view is shown.
    function findKeyHandler(view) {
        return (e) => {
            if (!(e.metaKey || e.ctrlKey) || e.key !== 'f' || !data.container.classList.contains('visible')) return;
            const input = view.$('.dv-q');
            e.preventDefault(); e.stopPropagation(); input.focus(); input.select();
        };
    }

    function LogViewer(root, name, bytes) {
        const view = createView(bytes);
        mountView(root, name, view);
        wireView(view);
        const findKey = findKeyHandler(view);
        document.addEventListener('keydown', findKey, true);

        levelBar(view);
        refilter(view);
        return {
            reload(next) { reload(view, next); },
            destroy() { document.removeEventListener('keydown', findKey, true); },
        };
    }

    Object.assign(data, { LogViewer, analyseLog });
})(mvData);
