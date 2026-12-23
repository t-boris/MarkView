        // ============================================================================
        // Code viewer: the lenses of the margin notes — their colours, levels, list and legend.
        // ============================================================================
        (function(page) {

            const levelColors = {
                recent: '#2b54d9', months: '#2fa37a', years: '#d9982b', old: '#8a9199',
                critical: '#d9534f', high: '#d9982b', normal: '#5a8bd6', low: '#8a9199',
                // Relevance runs cold → hot in distinct hues, so each level reads at a glance.
                strong: '#e0457b', moderate: '#e2a93b', weak: '#3fb8d0', none: 'transparent',
                // Pull request lens: what the change did to each part.
                added: '#2ea043', changed: '#d29922', removed: '#e5534b', moved: '#58a6ff',
            };
            page.levelColors = levelColors;

            // How a level marks the code: a tint (with an edge bar) or 'dim' to push it back.
            page.levelMarks = {
                critical: 'rgba(217, 83, 79, .17)', high: 'rgba(217, 152, 43, .13)', low: 'dim',
                strong: 'rgba(224, 69, 123, .18)', moderate: 'rgba(226, 169, 59, .13)', weak: 'rgba(63, 184, 208, .08)', none: 'dim',
                recent: 'rgba(43, 84, 217, .13)', months: 'rgba(47, 163, 122, .09)',
                added: 'rgba(46, 160, 67, .18)', removed: 'rgba(229, 83, 75, .30)',
            };

            page.currentRatings = function() {
                const exp = page.notesState && page.notesState.explanation;
                const lens = page.lens.value;
                if (!exp || lens === 'explain' || lens === 'freshness') return null;
                return (exp.ratings || {})[lens] || null;
            };

            /** Importance comes with the explanation itself; other filters need their own AI rating. */
            page.needsRating = function() {
                const lens = page.lens.value;
                return lens !== 'explain' && lens !== 'freshness' && lens !== 'importance';
            };

            page.ago = function(unix) {
                const days = Math.max(0, Math.round((Date.now() / 1000 - unix) / 86400));
                if (days < 1) return 'today';
                if (days < 45) return days + (days === 1 ? ' day ago' : ' days ago');
                if (days < 540) return Math.round(days / 30) + ' months ago';
                return (days / 365).toFixed(1).replace('.0', '') + ' years ago';
            };
            // Freshness runs smoothly from "just changed" to "untouched for years".
            /** @type {Array<[number, string, string]>} */
            const FRESHNESS = [[0, 'today', '#2b54d9'], [30, '1 mo', '#3f8fd0'], [180, '6 mo', '#2fa37a'], [730, '2 y', '#d9982b'], [1460, '4 y+', '#8a9199']];
            function mixHex(a, b, t) {
                const x = [1, 3, 5].map(function(i) { return parseInt(a.slice(i, i + 2), 16); });
                const y = [1, 3, 5].map(function(i) { return parseInt(b.slice(i, i + 2), 16); });
                return '#' + x.map(function(v, i) { return Math.round(v + (y[i] - v) * Math.max(0, Math.min(1, t))).toString(16).padStart(2, '0'); }).join('');
            }
            page.freshnessColor = function(unix) {
                const days = Math.max(0, (Date.now() / 1000 - unix) / 86400);
                for (let i = 0; i < FRESHNESS.length - 1; i++) {
                    if (days <= FRESHNESS[i + 1][0]) return mixHex(FRESHNESS[i][2], FRESHNESS[i + 1][2], (days - FRESHNESS[i][0]) / (FRESHNESS[i + 1][0] - FRESHNESS[i][0]));
                }
                return FRESHNESS[FRESHNESS.length - 1][2];
            };

            page.freshnessLevel = function(unix) {
                const days = (Date.now() / 1000 - unix) / 86400;
                return days < 31 ? 'recent' : days < 183 ? 'months' : days < 730 ? 'years' : 'old';
            };

            // The labelled colour stops of the current lens, or null when it has none.
            function legendStops(lens, filter) {
                if (lens === 'freshness') return FRESHNESS;
                if (lens === 'explain' || lens === 'importance') {
                    return ['low', 'normal', 'high', 'critical'].map(function(l) { return [0, l, levelColors[l]]; });
                }
                if (!filter) return null;
                return filter.levels.slice().reverse().map(function(l) { return [0, l, levelColors[l] === 'transparent' ? '#8a9199' : levelColors[l]]; });
            }

            function legendTitle(lens, filter) {
                if (lens === 'freshness') return 'Last change';
                return filter && filter.id !== 'importance' ? 'Relevance' : 'Importance';
            }

            function appendStop(stop, next) {
                const legend = page.legend;
                const label = page.element('span'); label.textContent = stop[1]; legend.appendChild(label);
                if (!next) return;
                const seg = page.element('i');
                seg.style.background = 'linear-gradient(to right, ' + stop[2] + ', ' + next[2] + ')';
                legend.appendChild(seg);
            }

            function filtersOfFile() {
                return (page.notesState && page.notesState.filters) || [];
            }

            /** What the colours mean for the current lens: a labelled gradient. */
            page.renderLegend = function() {
                const legend = page.legend, lens = page.lens.value;
                legend.textContent = '';
                const filter = filtersOfFile().find(function(f) { return f.id === lens; });
                const stops = legendStops(lens, filter);
                legend.hidden = !stops || page.notes.hidden;
                if (!stops) return;
                legend.appendChild(page.element('b', undefined, legendTitle(lens, filter)));
                stops.forEach(function(stop, i) { appendStop(stop, stops[i + 1]); });
            };

            function addOption(value, label) {
                const o = page.element('option'); o.value = value; o.textContent = label; page.lens.appendChild(o);
            }

            function addAnswerOptions() {
                const st = page.notesState;
                if (st && st.pr) addOption('pr', '⎇ Pull request');
                if (st && st.search) addOption('search', '⚡ ' + st.search.question.slice(0, 40));
                if (page.auditState) addOption('audit', 'Audit · ' + page.auditState.places.length);
            }

            page.renderLensOptions = function() {
                const lens = page.lens;
                const keep = lens.value || 'explain';
                lens.textContent = '';
                addOption('explain', 'Explanation');
                addAnswerOptions();
                addOption('freshness', 'Freshness');
                filtersOfFile().forEach(function(f) { addOption(f.id, f.name); });
                addOption('__new__', '＋ New filter…');
                lens.value = Array.from(lens.options).some(function(o) { return o.value === keep; }) ? keep : 'explain';
            };
        })(mvCodePage);
