// The application server of the sign-in checks.
import AppKit
import WebKit
import MarkViewCore
import XCTest
@testable import MarkView

let authServer = #"""
import base64, hashlib, hmac, json, os, sys, urllib.error, urllib.parse, urllib.request
from http.server import BaseHTTPRequestHandler, HTTPServer
for line in open('.env.local'):
    line = line.strip()
    if line and not line.startswith('#') and '=' in line:
        key, value = line.split('=', 1)
        os.environ.setdefault(key.strip(), value.strip())
SUPABASE = os.environ.get('NEXT_PUBLIC_SUPABASE_URL', '').rstrip('/')
ANON = os.environ.get('NEXT_PUBLIC_SUPABASE_ANON_KEY', '')
SECRET = os.environ.get('SUPABASE_JWT_SECRET', '')
COOKIE = 'sb-api-auth-token'
CHUNK = 3180

def b64url(data):
    return base64.urlsafe_b64encode(data).rstrip(b'=').decode()

def unb64url(text):
    return base64.urlsafe_b64decode(text + '=' * (-len(text) % 4))

def cookies_of(header):
    found = {}
    for part in (header or '').split(';'):
        if '=' in part:
            name, value = part.strip().split('=', 1)
            found[name] = value
    return found

def session_from(cookies):
    # @supabase/ssr keeps the session in one cookie or in chunks NAME.0, NAME.1...
    raw = cookies.get(COOKIE)
    chunks = 1
    if raw is None:
        parts = []
        while '%s.%d' % (COOKIE, len(parts)) in cookies:
            parts.append(cookies['%s.%d' % (COOKIE, len(parts))])
        raw, chunks = ''.join(parts), len(parts)
    if not raw.startswith('base64-'):
        return None, 0
    try:
        return json.loads(unb64url(raw[len('base64-'):])), chunks
    except Exception:
        return None, 0

def session_cookies(session):
    value = 'base64-' + b64url(json.dumps(session).encode())
    if len(value) <= CHUNK:
        return ['%s=%s; Path=/; SameSite=Lax' % (COOKIE, value)]
    count = (len(value) + CHUNK - 1) // CHUNK
    return ['%s.%d=%s; Path=/; SameSite=Lax' % (COOKIE, i, value[i * CHUNK:(i + 1) * CHUNK]) for i in range(count)]

def verified(token):
    parts = token.split('.')
    if len(parts) != 3 or not SECRET:
        return False
    mac = hmac.new(SECRET.encode(), (parts[0] + '.' + parts[1]).encode(), hashlib.sha256).digest()
    return hmac.compare_digest(b64url(mac), parts[2])

def supabase(method, path, token=None, body=None):
    headers = {'apikey': ANON, 'Content-Type': 'application/json'}
    if token:
        headers['Authorization'] = 'Bearer ' + token
    data = json.dumps(body).encode() if body is not None else None
    request = urllib.request.Request(SUPABASE + '/auth/v1' + path, data=data, headers=headers, method=method)
    try:
        with urllib.request.urlopen(request, timeout=5) as answer:
            return answer.status, json.loads(answer.read() or b'null')
    except urllib.error.HTTPError as error:
        return error.code, None
    except Exception:
        return 0, None

LOGIN = '''<!doctype html><html><head><title>Sign in</title></head><body><p id="login">Sign in</p>
<button id="password" onclick="signIn()">Sign in</button> <button id="google" onclick="google()">Google</button>
<button id="external" onclick="external()">Example IdP</button>
<script>
const SUPABASE = %s, KEY = %s, COOKIE = 'sb-api-auth-token';
const next = new URLSearchParams(location.search).get('redirect') || '/account';
function b64url(text) { return btoa(unescape(encodeURIComponent(text))).replace(/\\+/g, '-').replace(/\\//g, '_').replace(/=+$/, ''); }
function store(session) {
  const value = 'base64-' + b64url(JSON.stringify(session)), size = 3180;
  if (value.length <= size) { document.cookie = COOKIE + '=' + value + '; path=/'; return; }
  for (let i = 0; i * size < value.length; i++) document.cookie = COOKIE + '.' + i + '=' + value.slice(i * size, (i + 1) * size) + '; path=/';
}
async function signIn() {
  // Like applications which validate Supabase's public configuration before invoking its SDK.
  const jwt = KEY.split('.');
  if (!(jwt.length === 3 && jwt.every(Boolean)) && !(KEY.startsWith('sb_publishable_') && KEY.length > 'sb_publishable_'.length)) {
    document.getElementById('login').textContent = 'Invalid public key'; return;
  }
  const answer = await fetch(SUPABASE + '/auth/v1/token?grant_type=password', { method: 'POST',
    headers: { 'content-type': 'application/json', apikey: KEY }, body: JSON.stringify({ email: 'nobody@nowhere.test', password: 'not-it' }) });
  if (answer.status !== 200) { document.getElementById('login').textContent = 'Refused ' + answer.status; return; }
  store(await answer.json());
  location.href = next;
}
function google() {
  document.cookie = COOKIE + '-code-verifier=fixture-verifier; path=/';
  const back = location.origin + '/auth/callback?redirect=' + encodeURIComponent(next);
  location.href = SUPABASE + '/auth/v1/authorize?provider=google&redirect_to=' + encodeURIComponent(back)
    + '&code_challenge=fixture-challenge&code_challenge_method=s256';
}
function external() {
  location.href = 'https://accounts.idp.example/authorize?response_type=code&client_id=fixture&state=st-42&redirect_uri='
    + encodeURIComponent(location.origin + '/oauth/callback');
}
</script></body></html>'''

# A page the server rendered for React: the button is there at once; React's property and the listener come 1.5 s later.
HYDRATES = '''<!doctype html><html><head><title>Hydrates</title></head><body>
<button id="send" type="button">Send</button><p id="out"></p>
<script>
window.__next_f = [];
setTimeout(function () {
  var send = document.getElementById('send');
  send['__reactProps$fixture'] = {};
  send.addEventListener('click', function () { document.getElementById('out').textContent = 'heard'; });
}, 1500);
</script></body></html>'''

class Handler(BaseHTTPRequestHandler):
    def send(self, status, body=b'', location=None, cookies=()):
        self.send_response(status)
        if location:
            self.send_header('Location', location)
        for cookie in cookies:
            self.send_header('Set-Cookie', cookie)
        self.send_header('Content-Type', 'text/html; charset=utf-8')
        self.send_header('Content-Length', str(len(body)))
        self.end_headers()
        self.wfile.write(body)
    def do_GET(self):
        url = urllib.parse.urlparse(self.path)
        query = dict(urllib.parse.parse_qsl(url.query))
        cookies = cookies_of(self.headers.get('Cookie'))
        if url.path == '/account':
            # The middleware: no session, or one the auth server does not know, goes to the sign-in page.
            session, chunks = session_from(cookies)
            token = (session or {}).get('access_token', '')
            status, user = supabase('GET', '/user', token) if token else (0, None)
            if status != 200 or not user:
                return self.send(307, location='/auth/login?redirect=/account')
            role = (user.get('app_metadata') or {}).get('role', '')
            body = '<!doctype html><title>Account</title><p id="email">%s</p><p id="verified">%s</p><p id="role">%s</p><p id="chunks">%d</p>' % (
                user.get('email', ''), verified(token), role, chunks)
            return self.send(200, body.encode())
        if url.path == '/auth/login':
            return self.send(200, (LOGIN % (json.dumps(SUPABASE), json.dumps(ANON))).encode())
        if url.path == '/auth/server-oauth':
            # A server action's signInWithOAuth: the verifier cookie, then a redirect to /authorize.
            back = 'http://%s/auth/callback?redirect=/account' % self.headers.get('Host')
            target = SUPABASE + '/auth/v1/authorize?provider=github&code_challenge=c&code_challenge_method=s256&redirect_to=' + urllib.parse.quote(back, safe='')
            return self.send(307, location=target, cookies=[COOKIE + '-code-verifier=server-verifier; Path=/'])
        if url.path == '/auth/callback':
            verifier = cookies.get(COOKIE + '-code-verifier', '')
            with open('callbacks.log', 'a') as log:
                log.write(json.dumps({'code': query.get('code', ''), 'verifier': verifier}) + '\n')
            status, session = supabase('POST', '/token?grant_type=pkce', body={'auth_code': query.get('code', ''), 'code_verifier': verifier})
            if not verifier or status != 200 or not session:
                return self.send(307, location='/auth/login?error=exchange')
            expired = COOKIE + '-code-verifier=; Path=/; Max-Age=0'
            return self.send(307, location=query.get('redirect', '/account'), cookies=session_cookies(session) + [expired])
        if url.path == '/oauth/callback':
            body = '<!doctype html><title>Callback</title><p id="code">%s</p><p id="state">%s</p>' % (query.get('code', ''), query.get('state', ''))
            return self.send(200, body.encode())
        if url.path == '/hydrates':
            return self.send(200, HYDRATES.encode())
        if url.path == '/signout':
            session, _ = session_from(cookies)
            supabase('POST', '/logout', (session or {}).get('access_token'))
            gone = ['%s=; Path=/; Max-Age=0' % name for name in cookies if name.startswith(COOKIE)]
            return self.send(307, location='/auth/login', cookies=gone)
        self.send(200, b'<!doctype html><title>Home</title><p id="home">Home</p>')
    def log_message(self, *args):
        pass
import socketserver
class FastHTTPServer(HTTPServer):
    def server_bind(self):
        socketserver.TCPServer.server_bind(self)
        self.server_name, self.server_port = '127.0.0.1', self.server_address[1]
port = int(sys.argv[1])
server = FastHTTPServer(('127.0.0.1', port), Handler)
print('http://127.0.0.1:%d' % port, flush=True)
server.serve_forever()
"""#

/// The fixture's real values in its `.env.local`: they must reach no prompt or log.
let authFixtureAnonKey = "fixture-anon-key-do-not-leak-5523"

let authFixtureJWTSecret = "fixture-jwt-secret-do-not-leak-9031"
