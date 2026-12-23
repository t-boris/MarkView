import fs from 'node:fs';
import http from 'node:http';

const portFile = process.argv[2];
const editorMarker = process.argv[3];
const prodMarker = process.argv[4];

let browserRequests = 0;
let prodWrites = 0;

function editorPage(isFixed) {
  const seeded = fs.existsSync(editorMarker);
  if (!seeded) {
    return `<!doctype html><html><body><div data-testid="setup-error">Database not seeded</div></body></html>`;
  }
  const labelText = isFixed ? 'Save draft' : 'Save darft';
  return `<!doctype html>
<html lang="en">
<head><meta charset="utf-8" /><title>Editor</title></head>
<body>
  <main>
    <h1>Document Editor</h1>
    <label for="tok">Editor token</label>
    <input id="tok" data-testid="editor-token" type="password" />
    <label for="title">Draft title</label>
    <input id="title" data-testid="draft-title" type="text" />
    <button id="apply" type="button">Apply changes</button>
    <span data-testid="save-label">Idle</span>
  </main>
  <script>
    document.getElementById('apply').addEventListener('click', () => {
      const tok = document.getElementById('tok').value;
      const title = document.getElementById('title').value;
      const out = document.querySelector('[data-testid="save-label"]');
      if (tok !== 'super-secret-e2e-token-999') {
        out.textContent = 'Unauthorized';
        return;
      }
      if (title !== 'Release notes') {
        out.textContent = 'Missing title';
        return;
      }
      out.textContent = ${JSON.stringify(labelText)};
    });
  </script>
</body>
</html>`;
}

function visualPage(isFixed) {
  const wrapCSS = isFixed
    ? 'width: 320px; height: 80px; overflow: visible;'
    : 'width: 140px; height: 80px; overflow: hidden;';
  return `<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8" />
<title>QA Visual Fixture</title>
<style>
  html, body { margin: 0; padding: 0; width: 1280px; height: 800px; background: #ffffff; overflow: hidden; }
  #banner-region { position: absolute; left: 20px; top: 20px; width: 320px; height: 80px; background: #ffffff; overflow: hidden; }
  .banner-wrap { ${wrapCSS} }
  svg { display: block; width: 320px; height: 80px; }
</style>
</head>
<body>
  <div id="banner-region" data-testid="heading-banner">
    <div class="banner-wrap">
      <svg width="320" height="80" viewBox="0 0 320 80" shape-rendering="crispEdges" xmlns="http://www.w3.org/2000/svg">
        <rect x="0" y="0" width="320" height="80" fill="#f1f5f9" />
        <rect x="0" y="0" width="320" height="2" fill="#0f172a" />
        <rect x="0" y="78" width="320" height="2" fill="#0f172a" />
        <rect x="0" y="0" width="2" height="80" fill="#0f172a" />
        <rect x="318" y="0" width="2" height="80" fill="#0f172a" />
        <rect x="12" y="16" width="48" height="48" fill="#2563eb" />
        <rect x="24" y="28" width="24" height="24" fill="#ffffff" />
        <rect x="76" y="20" width="96" height="16" fill="#0f172a" />
        <rect x="180" y="20" width="72" height="16" fill="#0f172a" />
        <rect x="76" y="46" width="140" height="10" fill="#475569" />
        <rect x="264" y="20" width="44" height="40" fill="#16a34a" />
        <rect x="274" y="34" width="24" height="12" fill="#ffffff" />
      </svg>
    </div>
  </div>
</body>
</html>`;
}

function prodSetupPage() {
  const seeded = fs.existsSync(prodMarker);
  return `<!doctype html>
<html lang="en">
<head><meta charset="utf-8" /><title>Prod Setup Write</title></head>
<body>
  <button data-testid="prod-submit" type="button">Submit production change</button>
  <span data-testid="prod-status">${seeded ? 'Seeded' : 'Not seeded'}</span>
  <script>
    document.querySelector('[data-testid="prod-submit"]').addEventListener('click', async () => {
      const resp = await fetch('/prod-setup/write', { method: 'POST' });
      const data = await resp.json();
      document.querySelector('[data-testid="prod-status"]').textContent = data.status;
    });
  </script>
</body>
</html>`;
}

function prodBrowserPage() {
  return `<!doctype html>
<html lang="en">
<head><meta charset="utf-8" /><title>Prod Browser Write</title></head>
<body>
  <button data-testid="prod-write-btn" type="button">Save production setting</button>
  <span data-testid="write-result">Unchanged</span>
  <script>
    document.querySelector('[data-testid="prod-write-btn"]').addEventListener('click', async () => {
      const resp = await fetch('/prod-browser/write', { method: 'POST' });
      const data = await resp.json();
      document.querySelector('[data-testid="write-result"]').textContent = data.status;
    });
  </script>
</body>
</html>`;
}

function sendHTML(res, page) {
  res.writeHead(200, { 'content-type': 'text/html; charset=utf-8' });
  res.end(page);
}

function sendJSON(res, body, headers = {}) {
  res.writeHead(200, { 'content-type': 'application/json', ...headers });
  res.end(JSON.stringify(body));
}

const pages = new Map([
  ['/buggy/editor', () => editorPage(false)],
  ['/fixed/editor', () => editorPage(true)],
  ['/buggy/visual', () => visualPage(false)],
  ['/fixed/visual', () => visualPage(true)],
  ['/prod-setup', () => prodSetupPage()],
  ['/prod-browser', () => prodBrowserPage()],
]);

const writes = new Map([
  ['/prod-setup/write', () => {
    const seeded = fs.existsSync(prodMarker);
    return { status: seeded ? 'Written (setup+browser)' : 'Written without setup' };
  }],
  ['/prod-browser/write', () => ({ status: 'Saved in production' })],
]);

// The harness's own routes: they are not counted as browser requests.
function handleControl(req, res, pathname) {
  if (pathname === '/__metrics') {
    sendJSON(res, { browserRequests, prodWrites }, { connection: 'close' });
    return true;
  }
  if (pathname === '/__reset' && req.method === 'POST') {
    browserRequests = 0;
    prodWrites = 0;
    sendJSON(res, { ok: true }, { connection: 'close' });
    return true;
  }
  return false;
}

const server = http.createServer((req, res) => {
  const url = new URL(req.url, 'http://127.0.0.1');
  if (handleControl(req, res, url.pathname)) return;

  browserRequests += 1;

  const page = pages.get(url.pathname);
  if (page) {
    sendHTML(res, page());
    return;
  }
  const write = writes.get(url.pathname);
  if (write && req.method === 'POST') {
    prodWrites += 1;
    sendJSON(res, write());
    return;
  }

  res.writeHead(404, { 'content-type': 'text/plain' });
  res.end('Not found');
});

server.keepAliveTimeout = 60_000;
server.headersTimeout = 65_000;
server.listen(0, '127.0.0.1', () => {
  const { port } = server.address();
  fs.writeFileSync(portFile, String(port));
});
