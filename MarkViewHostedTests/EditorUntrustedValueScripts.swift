/// Page script of the checks on untrusted values and styles; each block returns a JSON array of results.
enum UntrustedValuePageScripts {
    static let styleAttributes = #"""
            const results = [];
            const note = (name, ok, detail) => results.push({ name, ok: !!ok, detail: detail === undefined ? '' : String(detail) });
            const cases = [
              // [name, style, properties that must be gone, properties that must stay as {name: value}]
              ['a CSS escape in the position value', 'position:f\\69xed;color:red', ['position'], { color: 'red' }],
              ['a comment in the position value', 'position:/**/fixed;color:red', ['position'], { color: 'red' }],
              ['position fixed with !important', 'POSITION : FIXED !important;color:red', ['position'], { color: 'red' }],
              ['position sticky', 'position:sticky;top:0', ['position'], {}],
              ['position absolute', 'position:absolute;top:0', ['position'], {}],
              ['an escaped url() function', 'background:\\75rl(https://evil.invalid/x.png);color:red', ['background-image'], { color: 'red' }],
              ['a half-escaped url() function', 'background:u\\72l(https://evil.invalid/x.png)', ['background-image'], {}],
              ['a remote background', 'background:url(https://evil.invalid/x.png);color:red', ['background-image'], { color: 'red' }],
              ['a relative background address', 'background-image:url(local.png)', ['background-image'], {}],
              ['an SVG data picture', 'background:url("data:image/svg+xml,<svg onload=1>")', ['background-image'], {}],
              ['image-set with a remote address', 'background-image:image-set("https://evil.invalid/x.png" 1x)', ['background-image'], {}],
              ['a remote cursor', 'cursor:url(https://evil.invalid/c.cur), auto;color:red', ['cursor'], { color: 'red' }],
              ['a remote list marker', 'list-style-image:url(https://evil.invalid/l.png)', ['list-style-image'], {}],
              ['a remote filter', 'filter:url(https://evil.invalid/f.svg#x)', ['filter'], {}],
              ['a remote border image', 'border-image-source:url(https://evil.invalid/b.png)', ['border-image-source'], {}],
              ['a CSS expression', 'width:expression(window.__pwn = 1);color:red', ['width'], { color: 'red' }],
              ['z-index', 'z-index:9999;color:red', ['z-index'], { color: 'red' }],
              ['content', 'content:"x";color:red', ['content'], { color: 'red' }],
              ['behavior and -moz-binding', 'behavior:url(x);-moz-binding:url(x);color:red', ['behavior', '-moz-binding'], { color: 'red' }],
              ['a custom property that hides url() behind an escape', '--x:\\75rl(https://evil.invalid/x);color:red', ['--x'], { color: 'red' }],
              ['all: unset (hundreds of longhands)', 'all:unset;color:red', ['display', 'color'], {}],
              ['a property that is not on the list', 'zoom:3;appearance:none;pointer-events:none', ['zoom', 'appearance'], { 'pointer-events': 'none' }],
              ['KaTeX-style offsets', 'height:1.5em;top:-0.2em;vertical-align:-0.25em;margin-right:0.05em', [], { height: '1.5em', top: '-0.2em', 'vertical-align': '-0.25em', 'margin-right': '0.05em' }],
              ['relative position', 'position:relative;top:2px', [], { position: 'relative', top: '2px' }],
              ['a data picture, a gradient and a fragment reference', 'background-image:url(data:image/png;base64,AAA=);fill:url(#grad);filter:url(#blur)', [], { fill: 'url("#grad")', filter: 'url("#blur")' }],
              ['layout, text and colour', 'display:grid;grid-template-columns:repeat(2,1fr);gap:4px;color:#f00;font-weight:600;border:1px solid #333;transform:rotate(3deg)', [], { display: 'grid', gap: '4px', 'font-weight': '600', transform: 'rotate(3deg)' }],
              ['a custom property used as a colour', '--accent:#123;color:var(--accent)', [], { '--accent': '#123', color: 'var(--accent)' }]
            ];
            const html = cases.map((c, i) => '<p id="c' + i + '" style="' + c[1].replace(/"/g, '&quot;') + '">x</p>').join('');
            for (const profile of ['markdown', 'book', 'discussion', 'insight']) {
                const doc = new DOMParser().parseFromString(window.mvKit.sanitizeHtml(html, profile), 'text/html');
                cases.forEach((c, i) => {
                    const el = doc.getElementById('c' + i);
                    const style = el ? el.style : null;
                    const gone = c[2].filter(p => style && style.getPropertyValue(p) !== '' && !(p === 'background-image' && style.getPropertyValue(p) === 'none'));
                    const wrong = Object.entries(c[3]).filter(([p, v]) => !style || style.getPropertyValue(p) !== v && !(p === 'color' && style.getPropertyValue(p).replace(/\s/g, '') === 'rgb(255,0,0)'));
                    note(profile + ' profile: ' + c[0], !!el && gone.length === 0 && wrong.length === 0, 'still set: ' + gone.join(',') + ' wrong: ' + wrong.map(w => w[0]).join(',') + ' style: ' + (el && el.getAttribute('style')));
                });
            }
            // The same on the page's own path: the page renders the document and asks the browser what it computed.
            window.__pwn = 0;
            window.mvSetDocument('web-sinks-style');
            window.setContent('# Styles\n\n<div id="live-fixed" style="position:f\\69xed;top:0;left:0;width:100vw;height:100vh;background:red">covers</div>\n\n<div id="live-url" style="background:\\75rl(https://evil.invalid/x.png) red;height:10px">x</div>\n');
            for (let i = 0; i < 50 && !document.getElementById('live-fixed'); i++) await new Promise(r => setTimeout(r, 100));
            const fixed = document.getElementById('live-fixed'), remote = document.getElementById('live-url');
            note('the page renders the document with the escaped fixed position', !!fixed);
            if (fixed) {
                const toolbar = document.getElementById('mode-toggle').getBoundingClientRect();
                const hit = document.elementFromPoint(toolbar.left + 3, toolbar.top + 3);
                note('an escaped position:fixed in a document does not cover the page toolbar', getComputedStyle(fixed).position === 'static' && hit && hit.id === 'mode-toggle', getComputedStyle(fixed).position + ' ' + (hit && (hit.id || hit.className)));
            }
            note('an escaped url() in a document loads no remote background', !!remote && getComputedStyle(remote).backgroundImage === 'none', remote && getComputedStyle(remote).backgroundImage);
            return JSON.stringify(results);
            """#

    static let canvasColour = #"""
            const results = [];
            const note = (name, ok, detail) => results.push({ name, ok: !!ok, detail: detail === undefined ? '' : String(detail) });
            window.__pwn = 0;
            const breakout = 'red" onmouseover="window.__pwn = 1" data-x="';
            const canvas = JSON.stringify({ nodes: [
              { id: 'n1', type: 'text', text: 'a', x: 0, y: 0, width: 100, height: 60, color: breakout },
              { id: 'n2', type: 'text', text: 'b', x: 200, y: 0, width: 100, height: 60, color: '4' },
              { id: 'n3', type: 'text', text: 'c', x: 400, y: 0, width: 100, height: 60, color: '"><img src=x onerror=window.__pwn=2>' },
              { id: 'n4', type: 'text', text: 'd', x: 600, y: 0, width: 100, height: 60, color: 'rgb(1, 2, 3)' },
              { id: 'n5', type: 'text', text: 'e', x: 800, y: 0, width: 100, height: 60, color: 'url(https://evil.invalid/x.png)' },
              { id: 'n6', type: 'text', text: 'f', x: 1000, y: 0, width: 100, height: 60, color: 'tomato' }
            ], edges: [
              { id: 'e1', fromNode: 'n1', toNode: 'n2', color: breakout },
              { id: 'e2', fromNode: 'n2', toNode: 'n3', color: '#44cf6e' },
              { id: 'e3', fromNode: 'n3', toNode: 'n4', color: 'var(--x)' }
            ] });
            window.setStructuredContent(canvas, 'canvas');
            for (let i = 0; i < 50 && !document.querySelector('.canvas-node'); i++) await new Promise(r => setTimeout(r, 100));
            function pick(selector) {
                document.querySelector(selector).dispatchEvent(new MouseEvent('click', { bubbles: true }));
                const swatch = document.querySelector('.canvas-props .canvas-swatch');
                return { swatch, attrs: swatch ? Array.from(swatch.attributes).map(a => a.name).join(',') : '', imgs: document.querySelectorAll('.canvas-props img').length };
            }
            for (const id of ['n1', 'n3', 'n5']) {
                const p = pick('.canvas-node[data-node-id="' + id + '"]');
                note('node ' + id + ': a hostile colour adds no attribute and no element to the properties panel', !!p.swatch && p.attrs === 'class,style' && p.imgs === 0 && p.swatch.style.background === '', p.attrs + ' imgs ' + p.imgs);
            }
            for (const [id, painted] of [['n2', 'rgb(68, 207, 110)'], ['n4', 'rgb(1, 2, 3)'], ['n6', 'tomato']]) {
                const p = pick('.canvas-node[data-node-id="' + id + '"]');
                note('node ' + id + ': a preset, rgb() or a colour name still paints the swatch', !!p.swatch && p.swatch.style.background === painted, p.swatch && p.swatch.getAttribute('style'));
            }
            for (const id of ['e1', 'e3']) {
                const p = pick('.canvas-edge[data-edge-id="' + id + '"]');
                note('edge ' + id + ': a hostile colour adds no attribute and no element to the properties panel', !!p.swatch && p.attrs === 'class,style' && p.imgs === 0 && p.swatch.style.background === '', p.attrs);
                const line = document.querySelector('.canvas-edge[data-edge-id="' + id + '"] .canvas-edge-line');
                note('edge ' + id + ': the line keeps the default colour', line.style.stroke === 'var(--cv-edge-color)', line.style.stroke);
            }
            const good = pick('.canvas-edge[data-edge-id="e2"]');
            note('edge e2: a hex colour still paints the swatch', !!good.swatch && good.swatch.style.background === 'rgb(68, 207, 110)', good.swatch && good.swatch.getAttribute('style'));
            await new Promise(r => setTimeout(r, 300));
            note('nothing the colours carried ran', window.__pwn === 0, window.__pwn);
            return JSON.stringify(results);
            """#

    static let codePeek = #"""
            const results = [];
            const note = (name, ok, detail) => results.push({ name, ok: !!ok, detail: detail === undefined ? '' : String(detail) });
            window.__pwn = 0;
            window.setCodeContent('const a = 1;\n', 'javascript', 'a.js');
            await new Promise(r => setTimeout(r, 500));
            window.onCodeNavEvent({ type: 'definitions', name: 'foo', results: [
                { path: 'src/a.js', line: 1, kind: '<img src=x onerror=window.__pwn=3>', text: 'function foo() {}' },
                { path: 'src/a.js', line: 2, kind: 'function', text: 'foo(<b>x</b>)' },
                { path: 'src/b.js', line: 3, kind: 'usage', text: 'foo()' }
            ] });
            await new Promise(r => setTimeout(r, 300));
            const rows = Array.from(document.querySelectorAll('.code-peek-row'));
            note('the list shows its three results', rows.length === 3, rows.length);
            note('a result kind with markup adds no element to the list', document.querySelectorAll('.code-peek img').length === 0 && document.querySelectorAll('.code-peek .tx b').length === 0, document.querySelectorAll('.code-peek img').length);
            note('the kind is shown as text', rows[0] && rows[0].querySelector('i') && rows[0].querySelector('i').textContent === '<img src=x onerror=window.__pwn=3>', rows[0] && rows[0].innerHTML);
            note('an ordinary kind is still shown before the line', rows[1] && rows[1].querySelector('i') && rows[1].querySelector('i').textContent === 'function', rows[1] && rows[1].innerHTML);
            note('a usage has no kind and the name is still marked', rows[2] && !rows[2].querySelector('i') && rows[2].querySelector('mark') && rows[2].querySelector('mark').textContent === 'foo', rows[2] && rows[2].innerHTML);
            await new Promise(r => setTimeout(r, 300));
            note('nothing the kind carried ran', window.__pwn === 0, window.__pwn);
            return JSON.stringify(results);
            """#

    static let escaping = #"""
            const results = [];
            const note = (name, ok, detail) => results.push({ name, ok: !!ok, detail: detail === undefined ? '' : String(detail) });
            window.__pwn = 0;
            const hostile = '<img src=x onerror=window.__pwn=4>';
            window.setStructuredContent(JSON.stringify({ [hostile]: 'it\'s "quoted" <b>bold</b> & more', list: [hostile] }), 'json');
            await new Promise(r => setTimeout(r, 400));
            const tree = document.getElementById('editor-rendered');
            note('the JSON tree adds no element for a hostile key or value', tree.querySelectorAll('img, b').length === 0, tree.innerHTML.slice(0, 300));
            note('a JSON key is shown as text', Array.from(tree.querySelectorAll('.struct-key')).some(k => k.textContent === '"' + hostile + '"'), tree.innerHTML.slice(0, 300));
            note('a JSON value with both quote characters is shown as it is', Array.from(tree.querySelectorAll('.struct-value')).some(v => v.textContent === '"it\'s "quoted" <b>bold</b> & more"'), tree.innerHTML.slice(0, 300));
            window.setContent('---\ntitle: ' + hostile + ' it\'s\ntags: [a\'b, "c"]\n---\n\n# Heading\n\n[[Some "page" it\'s|label <b>x</b>]]\n\n$a\'+`b`$\n');
            await new Promise(r => setTimeout(r, 600));
            const page = document.getElementById('editor-rendered');
            const panel = page.querySelector('.frontmatter-panel');
            note('the front matter panel adds no element for a hostile value', !!panel && panel.querySelectorAll('img').length === 0, panel && panel.innerHTML.slice(0, 300));
            note('the front matter value is shown as text', !!panel && panel.textContent.includes(hostile + " it's"), panel && panel.textContent);
            const link = page.querySelector('a.wikilink');
            note('a wikilink target with quote characters comes back unchanged from its attribute', !!link && link.getAttribute('data-wikilink') === 'Some "page" it\'s', link && link.outerHTML);
            note('a wikilink label is shown as text', !!link && link.textContent.includes('label <b>x</b>') && link.querySelectorAll('b').length === 0, link && link.outerHTML);
            const math = page.querySelector('.math-inline');
            note('inline math keeps its source, quote and backtick included, in its attribute', !!math && math.getAttribute('data-tex') === "a'+`b`", math && math.outerHTML.slice(0, 200));
            await new Promise(r => setTimeout(r, 300));
            note('nothing the hostile text carried ran', window.__pwn === 0, window.__pwn);
            return JSON.stringify(results);
            """#
}
