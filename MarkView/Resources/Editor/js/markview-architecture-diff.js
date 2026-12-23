        // X-Ray tab: a changed file's diff in the details panel; a click on a line opens it there.
        (function (A) {
            if (!A.ready) return;   // no #arch-container on this page (the first part returned early): nothing to set up
            const {
                appendText, post, ui
            } = A;
            Object.assign(A, { renderDiffBox });

            /** A file's diff (click a line to open it there); `range` [from, to] keeps only
             *  the hunks around those new-file lines (or base-file lines when `useBaseLines` is true). */
            function renderDiffBox(d, path, range, useBaseLines) {
                const pr = ui.payload.pr;
                const diff = pr.fileDiff && pr.fileDiff.path === path ? pr.fileDiff.text : null;
                if (diff == null) { renderDiffLoading(d, path); return; }
                const box = document.createElement('div'); box.className = 'arch-diff';
                // Where the walk through the diff is; `hunk` is a header still waiting for its first kept line.
                const cursor = { oldLine: 0, newLine: 0, seenHunk: false, hunk: null };
                const view = { box: box, path: path, range: range, useBaseLines: useBaseLines };
                diff.split('\n').forEach(function(line) { addDiffLine(view, cursor, line); });
                if (range && !box.childNodes.length) {
                    appendText(d, 'p', 'arch-muted', 'No diff lines matched ' + range[0] + (range[1] > range[0] ? '\u2013' + range[1] : '') + '.');
                    return;
                }
                d.appendChild(box);
            }

            /** The diff is not here yet: ask for it once and say so. */
            function renderDiffLoading(d, path) {
                const pr = ui.payload.pr;
                const reqKey = (pr.source ? pr.source.id : '') + '|' + path;
                if (ui.diffRequested !== reqKey) { ui.diffRequested = reqKey; post('prFileDiff', { path: path }); }
                appendText(d, 'p', 'arch-muted', 'Loading the diff…');
            }

            function addDiffLine(view, cursor, line) {
                const row = document.createElement('div');
                const num = document.createElement('b');
                if (line.indexOf('@@') === 0) { addHunkHeader(view, cursor, row, line); return; }
                if (view.useBaseLines && !cursor.seenHunk) return;
                // `at` is the line a click opens (null for a line that is not in the counted file).
                const at = view.useBaseLines ? countBaseLine(cursor, row, line) : countNewLine(cursor, row, line);
                if (at != null) num.textContent = String(at);
                if (view.range && !keptByRange(view, cursor, at)) return;
                row.appendChild(num);
                row.appendChild(document.createTextNode(line));
                if (at != null) row.onclick = function() { post('openFile', { path: view.path, line: at, endLine: at }); };
                view.box.appendChild(row);
            }

            function addHunkHeader(view, cursor, row, line) {
                cursor.seenHunk = true;
                const om = /-(\d+)/.exec(line); cursor.oldLine = om ? parseInt(om[1], 10) : cursor.oldLine;
                const nm = /\+(\d+)/.exec(line); cursor.newLine = nm ? parseInt(nm[1], 10) : cursor.newLine;
                row.className = 'hunk'; row.textContent = line;
                cursor.hunk = row;
                if (!view.range) view.box.appendChild(row);
            }

            /** Counts a diff line in base-file lines and returns its number there, if it has one. */
            function countBaseLine(cursor, row, line) {
                if (line[0] === '-') { row.className = 'del'; return cursor.oldLine++; }
                if (line[0] === '+') { row.className = 'add'; cursor.newLine++; return null; }
                if (line[0] === '\\') { row.className = 'hunk'; return null; }
                const at = cursor.oldLine++;
                cursor.newLine++;
                return at;
            }

            /** Counts a diff line in new-file lines and returns its number there, if it has one. */
            function countNewLine(cursor, row, line) {
                if (line[0] === '+') { row.className = 'add'; return cursor.newLine++; }
                if (line[0] === '-') {
                    row.className = 'del';
                    if (cursor.seenHunk) cursor.oldLine++;
                    return null;
                }
                const at = cursor.newLine++;
                if (cursor.seenHunk) cursor.oldLine++;
                return at;
            }

            /** Whether the line falls in the asked range; the first kept line of a hunk brings its header along. */
            function keptByRange(view, cursor, at) {
                const counted = view.useBaseLines ? cursor.oldLine : cursor.newLine;
                const position = at != null ? at : counted;
                if (position < view.range[0] || position > view.range[1]) return false;
                if (cursor.hunk) { view.box.appendChild(cursor.hunk); cursor.hunk = null; }
                return true;
            }
        })(/** @type {any} */ (window).MVArchitecture);
