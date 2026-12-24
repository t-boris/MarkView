// The pages that load third-party SDKs the runtime stands in for, or must leave blocked (BUG-103).
import Foundation

// MARK: - Stand-ins for blocked SDK scripts (BUG-103)

/// The loader of @stripe/stripe-js, as it is written there: inject https://js.stripe.com/v3, resolve on load when `window.Stripe`
/// exists, reject on error. Nobody catches the promise, as in react-stripe-js's <Elements stripe={promise}>.
let stripePage = #"""
<!doctype html><html><head><meta charset="utf-8"><title>Pay</title></head><body><div id="pay"></div>
<script>
window.flags = { load: 0, error: 0 };
window.changes = [];
window.stripeReady = new Promise(function (resolve, reject) {
  var s = document.createElement('script'); s.src = 'https://js.stripe.com/v3';
  s.addEventListener('load', function () { flags.load++; window.Stripe ? resolve(window.Stripe('pk_test_markview')) : reject(new Error('Stripe.js not available')); });
  s.addEventListener('error', function () { flags.error++; reject(new Error('Failed to load Stripe.js')); });
  document.head.appendChild(s);
});
</script></body></html>
"""#

/// A tag in the document. WebKit raises its `error` event only after the page's `load`, so the global has to be there when the tag
/// is inserted: the inline script that follows it, DOMContentLoaded and load all see it.
let staticStripePage = #"""
<!doctype html><html><head><meta charset="utf-8"><title>Static</title>
<script src="https://js.stripe.com/v3"></script>
<script>window.seenAtOnce = typeof Stripe; document.addEventListener('DOMContentLoaded', function () { window.seenLater = typeof Stripe; });
window.addEventListener('load', function () { window.seenOnLoad = typeof Stripe; });</script>
</head><body></body></html>
"""#

/// Google's inline bootstrap loader for the Maps JavaScript API (the official snippet), then the dynamic import of a library.
let mapsPage = #"""
<!doctype html><html><head><meta charset="utf-8"><title>Map</title></head><body><div id="map" style="height:240px"></div>
<script>
(g=>{var h,a,k,p="The Google Maps JavaScript API",c="google",l="importLibrary",q="__ib__",m=document,b=window;b=b[c]||(b[c]={});var d=b.maps||(b.maps={}),r=new Set,e=new URLSearchParams,u=()=>h||(h=new Promise(async(f,n)=>{await (a=m.createElement("script"));e.set("libraries",[...r]+"");for(k in g)e.set(k.replace(/[A-Z]/g,t=>"_"+t[0].toLowerCase()),g[k]);e.set("callback",c+".maps."+q);a.src=`https://maps.${c}apis.com/maps/api/js?`+e;d[q]=f;a.onerror=()=>h=n(Error(p+" could not load."));a.nonce=m.querySelector("script[nonce]")?.nonce||"";m.head.append(a)}));d[l]?console.warn(p+" only loads once. Ignoring:",g):d[l]=(f,...n)=>r.add(f)&&u().then(()=>d[l](f,...n))})({key:"AIzaTEST",v:"weekly"});
</script></body></html>
"""#

/// The older form: a script tag with `callback=initMap`.
let mapsCallbackPage = #"""
<!doctype html><html><head><meta charset="utf-8"><title>Map</title></head><body><div id="map" style="height:200px"></div>
<script>
window.initMap = function () { window.initialised = typeof google.maps.places.Autocomplete + ' ' + typeof google.maps.Map; };
var s = document.createElement('script'); s.src = 'https://maps.googleapis.com/maps/api/js?key=k&callback=initMap&libraries=places'; s.async = true;
document.head.appendChild(s);
</script></body></html>
"""#

let recaptchaPage = #"""
<!doctype html><html><head><meta charset="utf-8"><title>Captcha</title></head><body><div id="box"></div>
<script>
window.onRecaptcha = function () { grecaptcha.render('box', { sitekey: 'k', callback: function (token) { window.solved = token; } }); };
var v2 = document.createElement('script'); v2.src = 'https://www.google.com/recaptcha/api.js?onload=onRecaptcha&render=explicit';
document.head.appendChild(v2);
</script></body></html>
"""#

let analyticsPage = #"""
<!doctype html><html><head><meta charset="utf-8"><title>Analytics</title></head><body>
<script>
window.dataLayer = window.dataLayer || []; function gtag() { dataLayer.push(arguments); } gtag('js', new Date());
window.analytics = [];
window.loaded = [];
['https://www.googletagmanager.com/gtag/js?id=G-TEST', 'https://cdn.segment.com/analytics.js/v1/KEY/analytics.min.js',
 'https://cdn.mxpnl.com/libs/mixpanel-2-latest.min.js', 'https://us-assets.i.posthog.com/static/array.js', 'https://plausible.io/js/script.js'].forEach(function (src) {
  var s = document.createElement('script'); s.src = src;
  s.addEventListener('load', function () { loaded.push('load'); });
  s.addEventListener('error', function () { loaded.push('error'); });
  document.head.appendChild(s);
});
</script></body></html>
"""#

/// An invisible reCAPTCHA button (Google's own snippet) beside a checkbox widget.
let recaptchaInvisiblePage = #"""
<!doctype html><html><head><meta charset="utf-8"><title>Captcha</title></head><body>
<form id="f"><button id="go" class="g-recaptcha" data-sitekey="k" data-callback="onSubmit" data-size="invisible">Send</button></form>
<div id="checkbox" class="g-recaptcha" data-sitekey="k" data-callback="onChecked"></div>
<script>
window.log = []; window.submitted = 0;
document.getElementById('f').addEventListener('submit', function () { window.submitted++; });
function onSubmit(token) { log.push('submit'); }
function onChecked(token) { log.push('checked'); }
</script>
<script src="https://www.google.com/recaptcha/api.js" async defer></script>
</body></html>
"""#

/// The "track, then navigate" pattern of every analytics SDK: the page waits for the completion callback.
let analyticsCallbackPage = #"""
<!doctype html><html><head><meta charset="utf-8"><title>Analytics</title></head><body>
<script>
window.dataLayer = window.dataLayer || []; function gtag() { dataLayer.push(arguments); }
window.done = [];
['https://www.googletagmanager.com/gtag/js?id=G-TEST', 'https://www.google-analytics.com/analytics.js',
 'https://cdn.segment.com/analytics.js/v1/KEY/analytics.min.js', 'https://cdn.mxpnl.com/libs/mixpanel-2-latest.min.js'].forEach(function (src) {
  var s = document.createElement('script'); s.src = src; document.head.appendChild(s);
});
</script></body></html>
"""#

/// A tag a modern browser skips never runs, so nothing stands in for it.
let nomodulePage = #"""
<!doctype html><html><head><meta charset="utf-8"><title>Legacy</title></head><body>
<script nomodule src="https://js.stripe.com/v3"></script>
<script>window.seen = typeof Stripe;</script></body></html>
"""#

/// Scripts the runtime has no stand-in for, and look-alikes of an address it has one for.
let unregisteredPage = #"""
<!doctype html><html><head><meta charset="utf-8"><title>Other</title></head><body>
<script>
window.outcome = [];
['https://cdn.example.org/widget.js', 'https://js.stripe.com.evil.test/v3', 'https://evil.test/js.stripe.com/v3'].forEach(function (src) {
  var s = document.createElement('script'); s.src = src;
  s.addEventListener('error', function () { outcome.push('error'); });
  s.addEventListener('load', function () { outcome.push('LOAD ' + src); });
  document.head.appendChild(s);
});
</script></body></html>
"""#
