/// Page script of the Mermaid rendering and SVG sanitising checks; each block returns a JSON array of results.
enum MermaidPageScripts {
    static let realDiagram = #"""
            const results = [];
            const note = (name, ok, detail) => results.push({ name, ok: !!ok, detail: detail === undefined ? '' : String(detail) });
            const source = 'graph TD\n  A[Start] --> B{Choice}\n  B -->|yes| C[Done]\n  B -->|no| D[Retry]';
            window.mvSetDocument('mermaid-svg-test');
            window.setContent('# Diagram\n\n```mermaid\n' + source + '\n```\n');
            for (let i = 0; i < 100 && !document.querySelector('#editor-rendered .mermaid svg'); i++) await new Promise(r => setTimeout(r, 100));
            const shown = document.querySelector('#editor-rendered .mermaid svg');
            note('the page draws the diagram', !!shown);
            if (!shown) return JSON.stringify(results);
            function probe(svg) {
                const rect = svg.querySelector('.node rect, .node polygon');
                const label = svg.querySelector('.nodeLabel');
                const edge = svg.querySelector('.flowchart-link');
                return {
                    fill: rect ? getComputedStyle(rect).fill : 'none',
                    stroke: rect ? getComputedStyle(rect).stroke : 'none',
                    labelColor: label ? getComputedStyle(label).color : 'none',
                    edgeStroke: edge ? getComputedStyle(edge).stroke : 'none',
                    labels: Array.from(svg.querySelectorAll('.nodeLabel')).map(e => e.textContent.trim()).filter(Boolean)
                };
            }
            // The same source drawn by Mermaid and inserted with no sanitiser: this is what the theme looks like.
            const drawn = await mermaid.render('mermaid-svg-expected', source);
            const scratch = document.createElement('div');
            scratch.innerHTML = drawn.svg;
            document.body.appendChild(scratch);
            const expected = probe(scratch.querySelector('svg'));
            const actual = probe(shown);
            scratch.remove();
            note('Mermaid theme fill is not the default black', expected.fill !== 'rgb(0, 0, 0)' && expected.fill !== 'none', JSON.stringify(expected));
            note('the node fill on the page is the fill Mermaid drew', actual.fill === expected.fill, 'page ' + actual.fill + ' expected ' + expected.fill);
            note('the node outline on the page is the outline Mermaid drew', actual.stroke === expected.stroke && actual.stroke !== 'none', 'page ' + actual.stroke + ' expected ' + expected.stroke);
            note('the label colour on the page is the one Mermaid drew', actual.labelColor === expected.labelColor, 'page ' + actual.labelColor + ' expected ' + expected.labelColor);
            note('the edge colour on the page is the one Mermaid drew', actual.edgeStroke === expected.edgeStroke && actual.edgeStroke !== 'none', 'page ' + actual.edgeStroke + ' expected ' + expected.edgeStroke);
            note('every label of the diagram is on the page', expected.labels.length >= 4 && JSON.stringify(actual.labels) === JSON.stringify(expected.labels), 'page ' + JSON.stringify(actual.labels) + ' expected ' + JSON.stringify(expected.labels));
            const style = shown.querySelector('style');
            const id = shown.getAttribute('id');
            const sheet = style ? Array.from(document.styleSheets).find(s => s.ownerNode === style) : null;
            const rules = sheet ? Array.from(sheet.cssRules) : [];
            note('the diagram keeps its own stylesheet', rules.length > 10, 'rules: ' + rules.length);
            note('every rule of that stylesheet starts at the diagram id', rules.length > 0 && rules.every(r => r.type === 1 && r.selectorText.split(',').every(s => s.trim().indexOf('#' + id) === 0)), id);
            return JSON.stringify(results);
            """#

    static let diagramKinds = #"""
            const results = [];
            const note = (name, ok, detail) => results.push({ name, ok: !!ok, detail: detail === undefined ? '' : String(detail) });
            const kinds = {
              flowchart: 'graph TD\n A[Start]-->B{Choice}\n B-->|yes|C[Done]\n classDef big fill:#f9f,stroke:#333,stroke-width:4px\n class A big\n style C fill:#bbf,stroke:#f66,stroke-dasharray: 5 5',
              sequence: 'sequenceDiagram\n participant Alice\n Alice->>Bob: Hello\n Bob-->>Alice: Hi\n Note over Alice,Bob: note\n loop L\n Alice->>Bob: x\n end',
              class: 'classDiagram\n class Animal{+int age\n +eat()}\n Animal <|-- Dog\n Animal : +String name',
              state: 'stateDiagram-v2\n [*] --> Still\n Still --> Moving\n Moving --> [*]\n state Moving {\n  [*] --> A\n }',
              er: 'erDiagram\n CUSTOMER ||--o{ ORDER : places\n CUSTOMER { string name }',
              gantt: 'gantt\n title T\n dateFormat YYYY-MM-DD\n section S\n A :a1, 2024-01-01, 3d\n B :after a1, 2d',
              pie: 'pie title Pets\n "Dogs" : 386\n "Cats" : 85',
              mindmap: 'mindmap\n root((mind))\n  A\n  B',
              journey: 'journey\n title J\n section S\n  Task: 5: Me',
              git: 'gitGraph\n commit\n branch dev\n commit\n checkout main\n merge dev',
              timeline: 'timeline\n title T\n 2002 : A',
              quadrant: 'quadrantChart\n title Q\n x-axis Low --> High\n y-axis Low --> High\n quadrant-1 A\n Campaign A: [0.3, 0.6]',
              xy: 'xychart-beta\n title "S"\n x-axis [a, b]\n bar [1, 2]',
              c4: 'C4Context\n title T\n Person(a, "A")',
              sankey: 'sankey-beta\n a,b,1',
              requirement: 'requirementDiagram\n requirement test_req {\n id: 1\n text: the test text.\n risk: high\n verifymethod: test\n }'
            };
            const parser = document.implementation.createHTMLDocument('');
            function declarations(svgMarkup) {
                const doc = new DOMParser().parseFromString(svgMarkup, 'text/html');
                const list = [];
                doc.querySelectorAll('style').forEach(el => {
                    const s = parser.createElement('style');
                    s.textContent = el.textContent;
                    parser.head.appendChild(s);
                    Array.from(s.sheet.cssRules).forEach(rule => {
                        for (const property of rule.style) list.push(rule.selectorText.replace(/#[A-Za-z0-9_-]+/, '#ID') + '|' + property + ':' + rule.style.getPropertyValue(property));
                    });
                    s.remove();
                });
                return list;
            }
            function text(svgMarkup) {
                const doc = new DOMParser().parseFromString(svgMarkup, 'text/html');
                doc.querySelectorAll('style').forEach(s => s.remove());
                return doc.body.textContent.replace(/\s+/g, ' ').trim();
            }
            let serial = 0;
            for (const [kind, source] of Object.entries(kinds)) {
                let drawn;
                try { drawn = await mermaid.render('kind-' + (++serial), source); } catch (e) { note(kind + ': Mermaid draws the sample', false, e); continue; }
                const clean = window.mvKit.sanitizeMermaidSvg(drawn.svg);
                const before = declarations(drawn.svg), after = new Set(declarations(clean));
                // The two declarations the filter refuses on purpose: z-index, and position:absolute on the HTML overlays Mermaid adds
                // to the page body for click callbacks (tooltip, sequence-diagram popup menu), which never sit inside the returned SVG.
                const overlay = /\.(?:mermaidTooltip|actorPopupMenu|actorPopupMenuPanel)\|position:absolute$/;
                const lost = before.filter(d => !after.has(d)).filter(d => d.indexOf('|z-index:') < 0 && !overlay.test(d));
                note(kind + ': every label is kept', text(drawn.svg) === text(clean), text(drawn.svg).slice(0, 80) + ' / ' + text(clean).slice(0, 80));
                note(kind + ': every style declaration is kept', before.length > 0 && lost.length === 0, 'declarations ' + before.length + ', lost: ' + lost.slice(0, 3).join(' ; '));
            }
            return JSON.stringify(results);
            """#

    static let hostileSVG = #"""
            const results = [];
            const note = (name, ok, detail) => results.push({ name, ok: !!ok, detail: detail === undefined ? '' : String(detail) });
            window.__pwn = 0;
            const corpus = {
              'a script element': '<svg id="a1"><script>window.__pwn = 1</script><rect/></svg>',
              'event handlers': '<svg id="a2" onload="window.__pwn = 2"><rect onclick="window.__pwn = 2" onmouseover="window.__pwn = 2"/></svg>',
              'a script and a handler in foreignObject': '<svg id="a3"><foreignObject><script>window.__pwn = 3</script><div onclick="window.__pwn = 3">x</div></foreignObject></svg>',
              'an iframe, a form, an object and an embed in foreignObject': '<svg id="a4"><foreignObject><iframe srcdoc="<script>parent.__pwn = 4</script>"></iframe><form action="https://evil.invalid"></form><object data="x"></object><embed src="x"></foreignObject></svg>',
              'javascript: links': '<svg id="a5"><a href="javascript:window.__pwn = 5"><text>x</text></a><a xlink:href="javascript:window.__pwn = 5"><text>y</text></a></svg>',
              'an @import': '<svg id="a6"><style>@import url(https://evil.invalid/x.css); @import "https://evil.invalid/y.css";</style><rect/></svg>',
              'rules outside the diagram': '<svg id="a7"><style>body{display:none} p{color:red} #a7 rect{fill:red} #a7 ~ p{color:blue} #a7 + p{color:blue}</style><rect/></svg>',
              'remote loads from CSS': '<svg id="a8"><style>#a8 rect{background:url(https://evil.invalid/p.png);list-style-image:url(https://evil.invalid/q.png);cursor:url(https://evil.invalid/c.png),auto;filter:url(https://evil.invalid/f.svg#x)}</style><rect/></svg>',
              'CSS escapes and comments': '<svg id="a9"><style>#a9 rect{position:f\\69xed;background:\\75rl(https://evil.invalid/p.png);z-index:9;color:/**/red;-moz-binding:url(x);behavior:url(x)}</style><rect/></svg>',
              'a CSS expression': '<svg id="b1"><style>#b1 rect{width:expression(window.__pwn = 6);fill:red}</style><rect/></svg>',
              'markup in a CSS string': '<svg id="b2"><style>#b2 a{content:"</style><img src=x onerror=window.__pwn=7>"}</style></svg>',
              'a mutation payload with </p>': '<svg></p><style><a id="</style><img src=1 onerror=window.__pwn=8>">',
              'a mutation payload with mglyph': '<math><mtext><table><mglyph><style><!--</style><img title="--&gt;&lt;img src=1 onerror=window.__pwn=9&gt;">',
              'a mutation payload in foreignObject': '<svg id="b3"><foreignObject><p><svg><desc><style><a id="</style><img src=1 onerror=window.__pwn=10>"></style></desc></svg></p></foreignObject></svg>',
              'a style in foreignObject': '<svg id="b4"><foreignObject><style>body{display:none}</style><style><img src=x onerror=window.__pwn=11></style><div>y</div></foreignObject></svg>',
              'a comment that closes a style': '<svg id="b5"><style><!--</style><img src=x onerror=window.__pwn=12>--></style></svg>',
              'nested foreignObject': '<svg id="b6"><foreignObject><svg><foreignObject><img src=x onerror=window.__pwn=13></foreignObject></svg></foreignObject></svg>',
              'a hostile style attribute': '<svg id="b7"><rect style="position:fixed;background:url(https://evil.invalid/p.png);fill:blue" width="5" height="5"/></svg>'
            };
            const host = document.createElement('div');
            document.body.appendChild(host);
            const bodyBefore = getComputedStyle(document.body).display;
            for (const [name, raw] of Object.entries(corpus)) {
                const clean = window.mvKit.sanitizeMermaidSvg(raw);
                host.innerHTML = clean;
                const once = host.innerHTML;
                host.innerHTML = once;
                await new Promise(r => setTimeout(r, 40));
                const all = Array.from(host.querySelectorAll('*'));
                const handlers = all.filter(e => Array.from(e.attributes).some(a => /^on/i.test(a.name))).length;
                const jsLinks = all.filter(e => Array.from(e.attributes).some(a => /javascript:/i.test(a.value))).length;
                const imports = Array.from(document.styleSheets).filter(s => s.ownerNode && host.contains(s.ownerNode)).flatMap(s => Array.from(s.cssRules)).filter(r => r.type === 3).length;
                const outside = Array.from(document.styleSheets).filter(s => s.ownerNode && host.contains(s.ownerNode)).flatMap(s => Array.from(s.cssRules))
                    .filter(r => r.type === 1 && !r.selectorText.split(',').every(sel => /^#(a\d|b\d)(?![\w-])/.test(sel.trim()))).length;
                const loads = all.filter(e => /url\(\s*["']?https?:/i.test(e.getAttribute('style') || '')).length +
                    Array.from(document.styleSheets).filter(s => s.ownerNode && host.contains(s.ownerNode)).flatMap(s => Array.from(s.cssRules)).filter(r => /url\(\s*["']?https?:/i.test(r.cssText)).length;
                const fixed = all.filter(e => getComputedStyle(e).position === 'fixed').length;
                const rect = host.querySelector('rect');
                const background = rect ? getComputedStyle(rect).backgroundImage : 'none';
                note('hostile SVG neutralised: ' + name,
                     host.querySelectorAll('script').length === 0 && handlers === 0 && jsLinks === 0 && imports === 0 && outside === 0 && loads === 0 &&
                     fixed === 0 && background === 'none' && once === host.innerHTML && window.__pwn === 0 && getComputedStyle(document.body).display === bodyBefore,
                     JSON.stringify({ clean: clean.slice(0, 200), handlers, jsLinks, imports, outside, loads, fixed, background, pwn: window.__pwn }));
                host.innerHTML = '';
            }
            await new Promise(r => setTimeout(r, 300));
            note('nothing the hostile SVG carried ran', window.__pwn === 0, window.__pwn);
            host.remove();
            return JSON.stringify(results);
            """#

    static let otherProfiles = #"""
            const results = [];
            const note = (name, ok, detail) => results.push({ name, ok: !!ok, detail: detail === undefined ? '' : String(detail) });
            for (const profile of ['markdown', 'book', 'discussion', 'insight']) {
                const clean = window.mvKit.sanitizeHtml('<p>kept</p><style>body{display:none}</style><svg id="x"><style>#x rect{fill:red}</style><rect/></svg>', profile);
                note('the ' + profile + ' profile still drops <style>', clean.indexOf('kept') >= 0 && clean.toLowerCase().indexOf('<style') < 0, clean);
            }
            return JSON.stringify(results);
            """#
}
