        // ============================================================================
        // Code viewer: the lens bands over the code, the placing of the margin notes and the zoom.
        // ============================================================================
        (function(page) {

            function addBand(m, mark) {
                const band = page.element('div', 'code-band' + (mark === 'dim' ? ' dim' : ''));
                band.dataset.start = m.start; band.dataset.end = m.end;
                if (mark !== 'dim') { band.style.background = mark; band.style.borderLeftColor = m.color || page.levelColors[m.level]; }
                page.bandsTrack.appendChild(band);
                const seg = page.element('div', 'code-heat-seg');
                seg.dataset.start = m.start; seg.dataset.end = m.end;
                seg.style.background = mark === 'dim' ? 'var(--border-color)' : m.color || page.levelColors[m.level];
                seg.title = m.title + ' · ' + m.level + ' (L' + m.start + '–' + m.end + ')';
                page.heat.appendChild(seg);
            }

            // The bands take the editor's own background behind them.
            function matchBackground() {
                const viewer = page.viewer;
                const editor = viewer && viewer.element ? viewer.element : page.find(page.main, '.cm-editor');
                if (editor) page.container.style.setProperty('--mv-code-bg', getComputedStyle(editor).backgroundColor);
            }

            // The lines the Audit found a problem on are tinted whenever the file has any, under every lens and with the
            // notes hidden; the notes of the problems stay behind the Audit button. The Audit lens marks them itself.
            function auditMarks() {
                const audit = page.auditState;
                if (!audit || (!page.notes.hidden && page.lens.value === 'audit')) return [];
                return audit.places.map(function(place) {
                    return { start: place.start, end: place.end, level: place.level, title: 'Audit: ' + place.title };
                });
            }

            page.renderBands = function() {
                const marks = page.levelMarks;
                page.bandsTrack.textContent = '';
                page.heat.querySelectorAll('.code-heat-seg').forEach(function(el) { el.remove(); });
                const drawn = (page.notes.hidden ? [] : page.marked).concat(auditMarks())
                    .filter(function(m) { return marks[m.level]; });
                const show = drawn.length > 0;
                page.bands.hidden = page.heat.hidden = !show;
                page.main.classList.toggle('with-heat', show);
                if (!show) return;
                matchBackground();
                drawn.forEach(function(m) { addBand(m, marks[m.level]); });
                page.queueLayout();
            };

            // The strip maps the whole file onto the visible height.
            function layoutHeat(geo, h) {
                const total = Math.max(1, geo.height);
                page.heat.querySelectorAll('.code-heat-seg').forEach(function(seg) {
                    const y = geo.lineTop(+seg.dataset.start) / total * h;
                    seg.style.top = y + 'px';
                    seg.style.height = Math.max(2, geo.lineBottom(+seg.dataset.end) / total * h - y) + 'px';
                });
                page.heatView.style.top = geo.scrollTop / geo.height * h + 'px';
                page.heatView.style.height = Math.max(4, Math.min(1, h / geo.height) * h) + 'px';
            }

            function layoutBands(geo, scroller) {
                const bands = page.bands;
                const heat = page.heat;
                if (bands.hidden || !scroller) return;
                const top = scroller.getBoundingClientRect().top - page.main.getBoundingClientRect().top;
                bands.style.top = heat.style.top = top + 'px';
                bands.style.height = heat.style.height = scroller.clientHeight + 'px';
                page.bandsTrack.style.transform = 'translateY(' + (-geo.scrollTop) + 'px)';
                page.bandsTrack.querySelectorAll('.code-band').forEach(function(band) {
                    const y = geo.lineTop(+band.dataset.start);
                    band.style.top = y + 'px';
                    band.style.height = Math.max(1, geo.lineBottom(+band.dataset.end) - y) + 'px';
                });
                layoutHeat(geo, scroller.clientHeight);
            }

            page.heat.addEventListener('click', function(e) {
                const viewer = page.viewer;
                const scroller = page.scrollerEl();
                if (!viewer || !scroller) return;
                const target = /** @type {any} */ (e.target);
                if (target.classList.contains('code-heat-seg')) { viewer.gotoLine(+target.dataset.start, +target.dataset.end); return; }
                const ratio = (e.clientY - page.heat.getBoundingClientRect().top) / page.heat.clientHeight;
                scroller.scrollTop = ratio * viewer.geometry().height - scroller.clientHeight / 2;
            });

            page.queueLayout = function() {
                if (page.layoutQueued) return;
                page.layoutQueued = true;
                requestAnimationFrame(function() { page.layoutQueued = false; layoutNotes(); });
            };

            // The card as large as the room before the next section allows, or a strip.
            function fitCard(card, room, strips) {
                card.classList.remove('compact', 'mini');
                if (strips) { card.classList.add('mini'); return; }
                if (card.offsetHeight <= room) return;
                card.classList.add('compact');
                if (card.offsetHeight > room) { card.classList.remove('compact'); card.classList.add('mini'); }
            }

            // Stacks the cards below `area.visibleTop` and answers the bottom of the stack.
            function stackCards(cards, area, strips) {
                const geo = area.geo, gap = area.gap;
                let bottom = area.visibleTop - gap;
                cards.forEach(function(card, i) {
                    const top = Math.max(geo.lineTop(+card.dataset.start), bottom + gap);
                    const next = cards[i + 1] ? geo.lineTop(+cards[i + 1].dataset.start) : Infinity;
                    fitCard(card, next - top - gap, strips);
                    card.style.top = top + 'px';
                    bottom = top + card.offsetHeight;
                });
                return bottom;
            }

            // Lift the tail so the last notes stay visible too (still no overlap).
            function liftTail(cards, area) {
                let ceiling = area.limit;
                for (let i = cards.length - 1; i >= 0; i--) {
                    const h = cards[i].offsetHeight;
                    const top = Math.min(parseFloat(cards[i].style.top), ceiling - h);
                    cards[i].style.top = Math.max(area.visibleTop, top) + 'px';
                    ceiling = top - area.gap;
                }
            }

            // Lays each card's line-range bar and answers the bottom of the lowest card.
            function placeSpans(cards, geo) {
                let bottom = 0;
                cards.forEach(function(card) {
                    const start = +card.dataset.start, end = +card.dataset.end;
                    bottom = Math.max(bottom, parseFloat(card.style.top) + card.offsetHeight);
                    const bar = card.previousElementSibling;
                    if (bar && bar.classList.contains('code-note-span')) {
                        bar.style.top = geo.lineTop(start) + 'px';
                        bar.style.height = Math.max(2, geo.lineBottom(end) - geo.lineTop(start)) + 'px';
                    }
                });
                return bottom;
            }

            function wholeFileVisible(geo) {
                return geo.height <= page.viewer.viewportHeight() * 1.05 + 16;
            }

            // Where the cards may go, in track coordinates; lines the track up with the code.
            function alignTrack(geo, scroller) {
                const offset = scroller ? scroller.getBoundingClientRect().top - page.viewport.getBoundingClientRect().top : 0;
                page.track.style.height = geo.height + 'px';
                page.track.style.transform = 'translateY(' + (offset - geo.scrollTop) + 'px)';
                const gap = page.codeSize < 8 ? 2 : 6;
                // First visible track position (cards above it stick to the top edge).
                const visibleTop = geo.scrollTop - offset;
                // Bottom of the visible part of the notes.
                const limit = visibleTop + page.viewport.clientHeight - 4;
                return { geo: geo, gap: gap, visibleTop: visibleTop, limit: limit };
            }

            /** Place each note at its section's first line, pushed down past the previous note. */
            function layoutNotes() {
                if (!page.viewer) return;
                const geo = page.viewer.geometry();
                // Align with the code: the notes viewport starts lower than the code's scroller.
                const scroller = page.scrollerEl();
                // The bands follow the code with the notes hidden too: the Audit's lines are always tinted.
                layoutBands(geo, scroller);
                if (page.notes.hidden) return;
                const area = alignTrack(geo, scroller);
                const cards = Array.from(page.track.querySelectorAll('.code-note'));
                // Pass 1: each note as large as the room before the next section allows.
                // Pass 2 (only if the stack runs past the file): shrink everything to strips.
                for (let pass = 0; pass < 2; pass++) {
                    const bottom = stackCards(cards, area, pass === 1);
                    // Shrink to strips only when the whole file is on screen and the notes are not.
                    if (!wholeFileVisible(geo) || bottom <= area.limit) break;
                }
                // Whole file on screen: lift the tail so the last notes stay visible too.
                if (wholeFileVisible(geo)) liftTail(cards, area);
                page.track.style.height = Math.max(geo.height, placeSpans(cards, geo) + 8) + 'px';
            }

            /** Font slider moved: keep the current zoom factor on the new base size. */
            page.win.setCodeBaseSize = function(size) {
                const factor = page.codeSize / page.baseSize;
                page.baseSize = size;
                setZoom(size * factor);
            };

            function setZoom(size) {
                page.codeSize = Math.min(28, Math.max(0.25, size));
                const codeSize = page.codeSize, viewer = page.viewer;
                page.container.style.setProperty('--mv-code-size', codeSize + 'px');
                page.container.classList.toggle('code-zoomed-out', codeSize < 8);
                page.find(page.zoomBar, '.code-zoom-level').textContent = Math.round(codeSize / page.baseSize * 100) + '%';
                if (viewer && viewer.setScale) viewer.setScale(codeSize / page.baseSize);
                else if (viewer) viewer.refresh();
                page.queueLayout();
            }

            function scrollToStart(start, end) {
                const viewer = page.viewer;
                viewer.gotoLine(start, end);
                const geo = viewer.geometry();
                const scroller = page.scrollerEl();
                if (scroller) scroller.scrollTop = Math.max(0, geo.lineTop(start) - 24);
            }

            /** Zoom in on one section: readable size (larger if it is short), scrolled to it, selected. */
            page.zoomToSection = function(start, end) {
                const viewer = page.viewer;
                if (!viewer) return;
                if (viewer.kind === 'markdown') {
                    setZoom(page.baseSize);
                    requestAnimationFrame(function() { page.viewer.gotoLine(start, end); });
                    return;
                }
                const lines = end - start + 1;
                const fits = (viewer.viewportHeight() - 60) / (lines * 1.55);
                setZoom(Math.max(page.baseSize, Math.min(fits, page.baseSize * 1.6)));
                // Wait for the new line heights before scrolling to the section.
                requestAnimationFrame(function() {
                    requestAnimationFrame(function() { scrollToStart(start, end); });
                });
            };

            function fitWholeFile() {
                const viewer = page.viewer;
                if (!viewer) return;
                if (viewer.fitScale) { setZoom(page.baseSize * viewer.fitScale(page.codeSize / page.baseSize)); return; }
                // Line height is 1.55 × font size; leave room for the editor's padding.
                setZoom((viewer.viewportHeight() - 20) / (viewer.lineCount() * 1.55));
            }

            page.zoomBar.addEventListener('click', function(e) {
                const target = /** @type {any} */ (e.target);
                const z = target.getAttribute && target.getAttribute('data-z');
                if (z === 'in') setZoom(page.codeSize * 1.25);
                else if (z === 'out') setZoom(page.codeSize / 1.25);
                else if (z === 'fit') fitWholeFile();
                else if (z === 'reset') setZoom(page.baseSize);
            });
            // Trackpad pinch arrives as a ctrl+wheel event.
            page.main.addEventListener('wheel', function(e) {
                if (!e.ctrlKey) return;
                e.preventDefault();
                setZoom(page.codeSize * Math.exp(-e.deltaY * 0.01));
            }, { passive: false });
        })(mvCodePage);
