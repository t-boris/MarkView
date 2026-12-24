        // ============================================================================
        // Code viewer: navigation. ⌘-click a symbol: its definition (on a declaration: its usages);
        // ⌥⌘-click, ⇧F12 or the context menu: every usage. Several results open a list to pick from;
        // ◀ ▶ (⌘[ ⌘]) walk back and forward through the jumps. Swift answers through
        // window.onCodeNavEvent.
        // ============================================================================
        (function(page) {

            const main = page.main;
            const navBar = page.element('div', 'code-nav');
            navBar.innerHTML = '<button data-nav="back" title="Back (⌘[)" disabled>◀</button>'
                + '<button data-nav="forward" title="Forward (⌘])" disabled>▶</button>';
            main.appendChild(navBar);
            page.navBar = navBar;
            const linkHover = page.element('div', 'code-link-hover');
            linkHover.hidden = true;
            document.body.appendChild(linkHover);
            page.linkHover = linkHover;
            let peek = null;          // the open result list
            let menu = null;          // the open context menu

            /** The CodeMirror view when code (not formatted markdown) is shown. */
            function cmView() {
                const codeViewer = page.codeViewer;
                return page.viewer && page.viewer === codeViewer && codeViewer && codeViewer.view && state.mode === 'code' ? codeViewer.view : null;
            }
            page.cmView = cmView;

            /** The word under a mouse position: {name, line, from, to} or null. */
            function wordAtPoint(x, y) {
                const view = cmView();
                if (!view) return null;
                const pos = view.posAtCoords({ x: x, y: y }, false);
                if (pos == null) return null;
                return wordAtPos(view, pos);
            }

            function wordAtPos(view, pos) {
                const range = view.state.wordAt(pos);
                if (!range) return null;
                const name = view.state.sliceDoc(range.from, range.to);
                if (!/^[A-Za-z_$][\w$]*$/.test(name) || name.length < 2) return null;
                return { name: name, line: view.state.doc.lineAt(range.from).number, from: range.from, to: range.to };
            }

            /** The line the cursor is on (where "back" returns to). */
            function cursorLine() {
                const view = cmView();
                return view ? view.state.doc.lineAt(view.state.selection.main.head).number : 1;
            }
            page.cursorLine = cursorLine;

            function showLink(word) {
                const view = cmView();
                const a = word && view ? view.coordsAtPos(word.from) : null;
                const b = word && view ? view.coordsAtPos(word.to) : null;
                if (!a || !b) { linkHover.hidden = true; return; }
                linkHover.hidden = false;
                linkHover.style.left = a.left + 'px';
                linkHover.style.top = (a.bottom - 2) + 'px';
                linkHover.style.width = Math.max(4, b.left - a.left) + 'px';
            }

            function hideLink() {
                linkHover.hidden = true;
                main.classList.remove('code-linking');
            }

            main.addEventListener('mousemove', function(e) {
                if (!e.metaKey) { if (!linkHover.hidden) linkHover.hidden = true; main.classList.remove('code-linking'); return; }
                const word = wordAtPoint(e.clientX, e.clientY);
                main.classList.toggle('code-linking', !!word);
                showLink(word);
            });
            main.addEventListener('mouseleave', hideLink);
            document.addEventListener('keyup', function(e) {
                if (e.key === 'Meta') hideLink();
            });
            main.addEventListener('scroll', function() { linkHover.hidden = true; }, true);

            let peekAnchor = null;    // where the list opens: under the word that asked for it

            let navLine = null;       // the line the lookup started on (where "back" returns)

            function anchorAt(word) {
                navLine = word ? word.line : null;
                const view = cmView();
                peekAnchor = word && view ? view.coordsAtPos(word.from) : null;
            }

            function goToDefinition(word) {
                if (!word) return;
                anchorAt(word);
                page.post('navDefinition', { name: word.name, line: word.line });
            }
            function findUsages(word) {
                if (!word) return;
                anchorAt(word);
                page.post('navUsages', { name: word.name, line: word.line });
            }

            // Capture phase: before CodeMirror turns the click into a selection.
            main.addEventListener('mousedown', function(e) {
                if (!e.metaKey || e.button !== 0) return;
                const word = wordAtPoint(e.clientX, e.clientY);
                if (!word) return;
                e.preventDefault();
                e.stopPropagation();
                linkHover.hidden = true;
                if (e.altKey) findUsages(word); else goToDefinition(word);
            }, true);

            navBar.addEventListener('click', function(e) {
                const target = /** @type {any} */ (e.target);
                const to = target.getAttribute && target.getAttribute('data-nav');
                if (to === 'back') page.post('navBack', { line: cursorLine() });
                if (to === 'forward') page.post('navForward', { line: cursorLine() });
            });

            function escapeFloating() {
                closePeek(); closeMenu();
                if (page.aiPanel && !page.aiPanel.contains(document.activeElement)) page.closeAI();
            }

            function symbolKey(e, view) {
                e.preventDefault();
                const word = wordAtPos(view, view.state.selection.main.head);
                if (e.shiftKey) findUsages(word); else goToDefinition(word);
            }

            function historyKey(e) {
                e.preventDefault();
                page.post(e.key === '[' ? 'navBack' : 'navForward', { line: cursorLine() });
            }

            page.container.addEventListener('keydown', function(e) {
                if (!page.container.classList.contains('visible')) return;
                const view = cmView();
                if (e.key === 'Escape' && (peek || menu || page.aiPanel)) { escapeFloating(); return; }
                if (e.key === 'F12' && view) symbolKey(e, view);
                else if (e.metaKey && (e.key === '[' || e.key === ']')) historyKey(e);
            });

            function closePeek() { if (peek) { peek.remove(); peek = null; } }
            function closeMenu() { if (menu) { menu.remove(); menu = null; } }
            page.closeNavigationPopups = function() { closePeek(); closeMenu(); };
            document.addEventListener('mousedown', function(e) {
                if (peek && !peek.contains(e.target)) closePeek();
                if (menu && !menu.contains(e.target)) closeMenu();
            });

            /** The line text with `name` marked as a word. */
            function markName(text, name) {
                const re = new RegExp('(^|[^\\w$])(' + name.replace(/\$/g, '\\$') + ')(?![\\w$])', 'g');
                return page.win.mvKit.escapeHtml(text).replace(re, '$1<mark>$2</mark>');
            }

            function counted(n, word) {
                return n + (n === 1 ? ' ' + word : ' ' + word + 's');
            }

            function peekTitle(event, results) {
                if (event.type === 'definitions') return results.length + ' definitions of ' + event.name;
                const defs = results.filter(function(r) { return r.kind !== 'usage'; }).length;
                const uses = results.length - defs;
                return counted(uses, 'usage') + ' of ' + event.name + (defs ? ' · ' + counted(defs, 'definition') : '');
            }

            function createPeek(event, results) {
                const el = page.element('div', 'code-peek');
                el.tabIndex = -1;
                el.innerHTML = '<div class="code-peek-head"><b></b><span></span><button title="Close (Esc)">✕</button></div><div class="code-peek-list"></div>';
                page.find(el, 'b').textContent = peekTitle(event, results) + (event.truncated ? ' (first matches)' : '');
                page.find(el, 'span').textContent = event.note || '';
                page.find(el, 'button').onclick = closePeek;
                return el;
            }

            function fileHeading(path, count) {
                const file = page.element('div', 'code-peek-file');
                file.innerHTML = '<span class="name"></span><span class="dir"></span><span class="count"></span>';
                const slash = path.lastIndexOf('/');
                page.find(file, '.name').textContent = path.slice(slash + 1);
                page.find(file, '.dir').textContent = slash > 0 ? path.slice(0, slash) : '';
                page.find(file, '.count').textContent = count;
                file.title = path;
                return file;
            }

            function resultRow(r, name) {
                const row = page.element('div', 'code-peek-row ' + r.kind);
                row.innerHTML = '<span class="ln"></span><span class="tx"></span>';
                page.find(row, '.ln').textContent = r.line;
                const tx = page.find(row, '.tx');
                if (r.kind !== 'usage') {
                    const kind = page.element('i', undefined, r.kind);
                    tx.appendChild(kind); tx.appendChild(document.createTextNode(' '));
                }
                tx.insertAdjacentHTML('beforeend', markName(r.text, name));
                row.title = r.path + ':' + r.line;
                row.onclick = function() { openResult(r); };
                return row;
            }

            // Fills the list, grouped by file, and answers its result rows.
            function fillPeek(list, results, name) {
                if (!results.length) {
                    list.appendChild(page.element('div', 'code-peek-empty', 'Nothing found in the project.'));
                }
                let lastPath = null;
                const rows = [];
                results.forEach(function(r) {
                    if (r.path !== lastPath) {
                        lastPath = r.path;
                        const count = results.filter(function(x) { return x.path === r.path; }).length;
                        list.appendChild(fileHeading(r.path, count));
                    }
                    const row = resultRow(r, name);
                    list.appendChild(row);
                    rows.push({ el: row, r: r });
                });
                return rows;
            }

            // Below the cursor's line when there is room, otherwise centred.
            function placePeek(el) {
                const view = cmView();
                const at = peekAnchor || (view ? view.coordsAtPos(view.state.selection.main.head) : null);
                const box = main.getBoundingClientRect();
                el.style.left = Math.max(box.left + 12, Math.min(at ? at.left - 40 : box.left + 60, box.right - 620)) + 'px';
                const top = at ? at.bottom + 6 : box.top + 60;
                el.style.top = (top + 320 > window.innerHeight ? Math.max(box.top + 8, window.innerHeight - 340) : top) + 'px';
            }

            // Arrows move through the rows, ↵ opens one, Esc closes; the first row starts selected.
            function wirePeekKeys(el, rows) {
                let selected = 0;
                function select(i) {
                    if (!rows.length) return;
                    selected = (i + rows.length) % rows.length;
                    rows.forEach(function(x, j) { x.el.classList.toggle('selected', j === selected); });
                    rows[selected].el.scrollIntoView({ block: 'nearest' });
                }
                const keys = {
                    ArrowDown: function() { select(selected + 1); },
                    ArrowUp: function() { select(selected - 1); },
                    Escape: closePeek,
                };
                select(0);
                el.addEventListener('keydown', function(e) {
                    if (e.key === 'Enter' && rows[selected]) { e.preventDefault(); openResult(rows[selected].r); return; }
                    if (!Object.prototype.hasOwnProperty.call(keys, e.key)) return;
                    e.preventDefault();
                    keys[e.key]();
                });
            }

            /** A list of definitions or usages, grouped by file; click (or ↵) opens one. */
            page.showPeek = function(event) {
                closePeek(); closeMenu();
                const results = event.results || [];
                peek = createPeek(event, results);
                const rows = fillPeek(page.find(peek, '.code-peek-list'), results, event.name);
                placePeek(peek);
                document.body.appendChild(peek);
                wirePeekKeys(peek, rows);
                peek.focus();
            };

            function openResult(r) {
                closePeek();
                page.post('navOpen', { path: r.path, target: r.line, line: navLine || cursorLine() });
            }

            function menuItem(label, key, action, disabled) {
                const el = page.element('button');
                el.innerHTML = '<span></span><kbd></kbd>';
                el.firstChild.textContent = label; el.lastChild.textContent = key || '';
                el.disabled = !!disabled;
                el.onclick = function() { closeMenu(); action(); };
                menu.appendChild(el);
            }

            // The navigation and AI actions for the word and the selection under the pointer at `y`.
            function fillMenu(word, sel, y) {
                const name = word ? '“' + word.name + '”' : '';
                menuItem('Go to Definition ' + name, '⌘-click', function() { goToDefinition(word); }, !word);
                menuItem('Find Usages ' + name, '⌥⌘-click', function() { findUsages(word); }, !word);
                menu.appendChild(document.createElement('hr'));
                menuItem('✦ Explain with AI — everything related ' + name, '', function() {
                    page.post('explainSymbol', { name: word.name, line: word.line });
                }, !word);
                menuItem(sel.empty ? '✦ Ask AI about this line' : '✦ Ask AI about the selection', '', function() {
                    page.openAI(page.selectionRange(y));
                });
                menuItem('Back', '⌘[', function() { page.post('navBack', { line: cursorLine() }); }, navBar.firstChild.disabled);
            }

            // Right click opens the menu.
            main.addEventListener('contextmenu', function(e) {
                const view = cmView();
                if (!view) return;
                e.preventDefault();
                closeMenu(); closePeek();
                const word = wordAtPoint(e.clientX, e.clientY);
                const sel = view.state.selection.main;
                menu = page.element('div', 'code-menu');
                fillMenu(word, sel, e.clientY);
                menu.style.left = Math.min(e.clientX, window.innerWidth - 260) + 'px';
                menu.style.top = Math.min(e.clientY, window.innerHeight - 170) + 'px';
                document.body.appendChild(menu);
            });
        })(mvCodePage);
