/// Page script of the editor baseline security checks.
enum BaselineSecurityPageScripts {
    static let markdownSanitising = #"""
                (function() {
                    window.__xssFired = false;
                    window.setContent(
                        '# &lt;img id="toc-evil" src="x"&gt;SafeHeading\n\n' +
                        '<style>body { background: url(https://evil.example/leak); }</style>' +
                        '<div id="styled-bad" style="position:fixed;z-index:9999;background-image:url(https://evil.example/s.png);color:red">styled</div>' +
                        '<span class="katex-like" style="height:1.5em;top:-0.2em">math</span>' +
                        '<script>window.__xssFired = true;</script>' +
                        '<img src=x onerror="window.__xssFired=true">' +
                        '<a href="javascript:window.__xssFired=true">js</a>' +
                        '<a href="file:///etc/passwd">f</a>' +
                        '<a href="data:text/html,<script>1</script>">dh</a>' +
                        '<img src="data:image/svg+xml,<svg onload=1>">' +
                        '<img src="data:image/png;base64,AAA=">',
                        'preview'
                    );
                    var rendered = document.getElementById('editor-rendered').innerHTML;
                    var lower = rendered.toLowerCase();
                    var styledBad = document.getElementById('styled-bad');
                    var mathEl = document.querySelector('.katex-like');
                    var tocImgCount = document.querySelectorAll('#toc-status img').length;
                    var tocText = (document.getElementById('toc-status') || {}).textContent || '';

                    var svgClean = window.mvKit.sanitizeMermaidSvg('<svg id="s1" viewBox="0 0 10 10"><style>body{display:none} #s1 rect{fill:red}</style><script>evil()</script><rect width="10" height="10" onclick="evil()"/></svg>');

                    var savedPurify = window.DOMPurify;
                    var stripWhenMissing = '';
                    try {
                        window.DOMPurify = undefined;
                        stripWhenMissing = window.sanitizeMarkdownHTML('<img src=x onerror=alert(1)>');
                    } finally {
                        window.DOMPurify = savedPurify;
                    }
                    return JSON.stringify({
                        xssFired: window.__xssFired,
                        hasScript: lower.indexOf('<script') >= 0,
                        hasStyleTag: lower.indexOf('<style') >= 0,
                        hasOnerror: lower.indexOf('onerror') >= 0,
                        hasJavascriptHref: lower.indexOf('javascript:') >= 0,
                        hasFileScheme: lower.indexOf('file:///') >= 0,
                        hasDataHTML: lower.indexOf('data:text/html') >= 0,
                        hasDataSVG: lower.indexOf('data:image/svg+xml') >= 0,
                        hasPngData: lower.indexOf('data:image/png;base64,aaa=') >= 0,
                        hasHeading: rendered.indexOf('SafeHeading') >= 0,
                        badStyleStripped: !!styledBad && styledBad.style.position === '' && styledBad.style.zIndex === '' && styledBad.style.backgroundImage === '' && styledBad.style.color === 'red',
                        mathStyleKept: !!mathEl && mathEl.style.height === '1.5em' && mathEl.style.top === '-0.2em',
                        tocEscaped: tocImgCount === 0 && tocText.indexOf('SafeHeading') >= 0,
                        svgSafe: svgClean.indexOf('<svg') >= 0 && svgClean.indexOf('<rect') >= 0 && svgClean.indexOf('<script') < 0 && svgClean.indexOf('onclick') < 0 && svgClean.indexOf('body{') < 0 && svgClean.indexOf('#s1 rect{fill') >= 0,
                        failClosed: stripWhenMissing.indexOf('sanitization-error') >= 0 && stripWhenMissing.indexOf('<img') < 0,
                        cdnStripped: window.stripCDNTags('<canvas data-chart=\'{"type":"bar"}\'></canvas><style>p{color:red}</style><script>evil()</script><img src=x onerror=alert(1)>')
                    });
                })()
            """#

    static let insightSrcdoc = #"""
                (function() {
                    window.__srcdocCheckResult = null;
                    Promise.resolve().then(async function() {
                        var parser = new DOMParser();
                        function extractScriptSrc(html) {
                            var doc = parser.parseFromString(html, 'text/html');
                            var m = doc.querySelector('meta[http-equiv="Content-Security-Policy"]');
                            var content = m ? (m.getAttribute('content') || '') : '';
                            var match = content.match(/(?:^|;)\s*(script-src\s+[^;]+)/i);
                            return match ? match[1].trim() : '';
                        }
                        var withNonceHtml = await window.buildInsightSrcdoc({ title: 'T', sections: [] }, '');
                        var savedNonce = window.__markviewInsightNonce;
                        var withoutNonceHtml = '';
                        try {
                            window.__markviewInsightNonce = undefined;
                            withoutNonceHtml = await window.buildInsightSrcdoc({ title: 'T', sections: [] }, '');
                        } finally {
                            window.__markviewInsightNonce = savedNonce;
                        }
                        window.__srcdocCheckResult = JSON.stringify({
                            withNonceScriptSrc: extractScriptSrc(withNonceHtml),
                            withoutNonceScriptSrc: extractScriptSrc(withoutNonceHtml)
                        });
                    }).catch(function(err) {
                        window.__srcdocCheckResult = JSON.stringify({ error: String(err) });
                    });
                })()
            """#
}
