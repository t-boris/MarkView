// The pages and scripts the Studio session checks serve.
import AppKit
import WebKit
import MarkViewCore
import XCTest
@testable import MarkView

let indexHTML = """
<!doctype html>
<html>
<head><meta charset="utf-8"><title>Items</title><link rel="stylesheet" href="app.css"></head>
<body>
<h1 class="title">Items</h1>
<p class="intro">Everything the team is working on.</p>
<ul id="list"></ul>
<section class="filler">
  <p>One</p>
  <p>Two</p>
  <p>Three</p>
  <p>Four</p>
</section>
<button id="add" class="primary">Add item</button>
<script src="app.js"></script>
</body>
</html>

"""
/// BUG-069: a page built like Next.js 16 with Turbopack: the element is made by a bundled chunk under /_next/, its React
/// fiber carries only the stack captured where its JSX ran (line 3 of the chunk), and the chunk's indexed source map leads
/// that line to web/src/Card.tsx line 6.

let chunkHTML = """
<!doctype html><html><head><title>Chunk</title></head><body><div id="root"></div>
<script src="/_next/static/chunks/app_0abc._.js"></script></body></html>
"""

let chunkJS = """
(function () {
  function Card() {
    var stack = new Error('react-stack-top-frame');
    var el = document.createElement('div');
    el.className = 'card';
    el.textContent = 'Plan';
    el['__reactFiber$test'] = { type: 'div', _debugStack: stack, return: { type: Card } };
    return el;
  }
  document.getElementById('root').appendChild(Card());
})();
"""

let cardTSX = """
import React from 'react';

export function Card() {
  const title = 'Plan';
  return (
    <div className="card">
      {title}
    </div>
  );
}
"""

/// BUG-071: two pages joined by a plain link, so recording and replaying have to follow a full page load.
let recordHTML = """
<!doctype html><html><head><title>Start</title></head><body>
<button id="go" onclick="document.body.dataset.went = 'yes'">Go</button>
<a id="next" href="/rec-next.html">Next page</a>
</body></html>
"""

let recordNextHTML = """
<!doctype html><html><head><title>Next</title></head><body>
<input id="q"><button id="done" onclick="document.body.dataset.done = document.getElementById('q').value">Done</button>
</body></html>
"""

/// BUG-068: a page whose consent banner (kept in localStorage) is inserted before the content until it is accepted, so a
/// positional path to the card's button points at the banner's button once storage is cleared.
let consentHTML = """
<!doctype html>
<html>
<head><meta charset="utf-8"><title>Consent</title></head>
<body>
<section class="cards"><div class="card"><button class="cta">Plan with us</button></div></section>
<script>
if (!localStorage.getItem('consent')) {
  const banner = document.createElement('section');
  banner.className = 'consent';
  banner.innerHTML = '<div class="note"><button class="accept">Accept all</button></div>';
  document.body.insertBefore(banner, document.body.firstChild);
  banner.querySelector('.accept').addEventListener('click', () => { localStorage.setItem('consent', 'yes'); banner.remove(); });
}
</script>
</body>
</html>

"""

let appJS = """
async function render() {
  const items = await (await fetch('/api/items')).json();
  document.getElementById('list').innerHTML = items.map(i => '<li>' + i.name + '</li>').join('');
}
document.getElementById('add').addEventListener('click', async () => {
  await fetch('/api/items', { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ name: 'New' }) });
  await render();
});
render();

"""

/// The loader of @stripe/stripe-js as it is written there, on a page of the project's own folder.
let sdkHTML = """
<!doctype html><html><head><meta charset="utf-8"><title>Pay</title></head><body><div id="pay"></div>
<script>
window.stripeReady = new Promise(function (resolve, reject) {
  var s = document.createElement('script'); s.src = 'https://js.stripe.com/v3';
  s.addEventListener('load', function () { window.Stripe ? resolve(window.Stripe('pk_test_markview')) : reject(new Error('Stripe.js not available')); });
  s.addEventListener('error', function () { reject(new Error('Failed to load Stripe.js')); });
  document.head.appendChild(s);
});
</script></body></html>
"""

let keepSessionID = "4f9a1c2e8b7d6a5f3e2d1c0b9a8f7e6d"
/// REQ-008: a consent banner shown until the answer is stored; accepting also stores a session cookie and a token, which
/// must not be kept.

let keepHTML = """
<!doctype html><html><head><meta charset="utf-8"><title>Keep</title></head><body>
<p class="content">Content</p>
<script>
window.consentAtStart = localStorage.getItem('consent');
if (!localStorage.getItem('consent')) {
  const banner = document.createElement('section');
  banner.className = 'consent';
  banner.innerHTML = '<button class="accept">Accept all</button>';
  document.body.insertBefore(banner, document.body.firstChild);
  banner.querySelector('.accept').addEventListener('click', () => {
    localStorage.setItem('consent', 'yes');
    localStorage.setItem('auth-token', 'eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiJ0ZXN0In0.c2lnbmF0dXJlLXZhbHVlLWhlcmU');
    document.cookie = 'cookie_consent=accepted; path=/; max-age=31536000';
    document.cookie = 'session_id=\(keepSessionID); path=/';
    banner.remove();
  });
}
</script></body></html>
"""
