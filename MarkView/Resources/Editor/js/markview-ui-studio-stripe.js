// UI Studio page runtime: the Stripe.js stand-in (BUG-103).
(function (A, config) {
  'use strict';
  if (!A.ready) return;   // no configuration, already installed, or no bridge to MarkView (the first part returned early)
  const { report, surface } = A;
  const {
    answer: sdkAnswer, box: sdkBox, later: sdkLater, node: sdkNode, register: sdkRegister, target: sdkTarget
  } = A.sdk;

  // MARK: Stripe.js stand-in

  var STRIPE_DEFAULT_METHODS = ['card', 'blik', 'p24', 'ideal', 'sepa_debit', 'paypal'];
  var STRIPE_METHOD_LABELS = { card: 'Card', blik: 'BLIK', p24: 'Przelewy24', ideal: 'iDEAL', sepa_debit: 'SEPA Direct Debit', paypal: 'PayPal' };
  // Methods Stripe finishes on another page (a bank, a wallet): the customer comes back to `return_url` afterwards.
  var STRIPE_REDIRECT = /^(ideal|p24|bancontact|sofort|giropay|eps|klarna|affirm|afterpayclearpay|alipay|paypal)$/;
  // stripe.confirm<Name>Payment(clientSecret, data) of the methods that have their own function.
  var STRIPE_PAYMENT_METHODS = ['AcssDebit', 'Affirm', 'AfterpayClearpay', 'Alipay', 'AuBecsDebit', 'BacsDebit', 'Bancontact', 'Blik', 'Boleto',
    'Cashapp', 'Eps', 'Fpx', 'Giropay', 'GrabPay', 'Ideal', 'Klarna', 'Konbini', 'Oxxo', 'P24', 'PayNow', 'PayPal', 'Pix', 'PromptPay',
    'SepaDebit', 'Sofort', 'UsBankAccount', 'WechatPay', 'Zip'];
  var STRIPE_NOT_SIMULATED = ['createSource', 'retrieveSource', 'collectBankAccountForPayment', 'collectBankAccountForSetup',
    'collectBankAccountToken', 'verifyMicrodepositsForPayment', 'verifyMicrodepositsForSetup', 'handleNextAction', 'handleURLAction'];

  var SDK_BADGE_PAYMENT = 'Simulated payment — no card is charged';
  // What a payment does in this scenario: an `error` scenario declines the card, any other scenario succeeds.
  var sdkPayment = config.standIns && config.standIns.payment === 'decline' ? 'decline' : 'succeed';
  var stripeCounter = 0;
  var stripeConfirmed = Object.create(null);   // intent id → the status the stand-in gave it
  var stripeStates = new WeakMap();            // an Elements object → { method, secret, options, made }

  function stripeIntentId(kind, secret) {
    // pi_123_secret_abc names the intent pi_123
    var match = /^((?:pi|seti)_[A-Za-z0-9]+)_secret_/.exec(String(secret || ''));
    return match ? match[1] : (kind === 'setup' ? 'seti' : 'pi') + '_markview_simulated_' + (++stripeCounter);
  }
  function stripeIntent(kind, id, secret, method, status) {
    return { id: id, object: kind === 'setup' ? 'setup_intent' : 'payment_intent', client_secret: secret || null, status: status,
      livemode: false, created: Math.floor(Date.now() / 1000), payment_method: 'pm_markview_simulated', payment_method_types: [method] };
  }
  function stripeResultKey(kind) { return kind === 'setup' ? 'setupIntent' : 'paymentIntent'; }
  function stripeDeclined(kind, made) {
    var error = { type: 'card_error', code: 'card_declined', decline_code: 'generic_decline',
      message: 'Your card was declined. (Simulated payment: this scenario simulates a card decline.)' };
    error[kind === 'setup' ? 'setup_intent' : 'payment_intent'] = made;
    return error;
  }

  // Goes to return_url with the query Stripe adds; the promise never settles. An address that cannot be used answers an error.
  function stripeReturn(kind, id, secret, failed, returnUrl) {
    try {
      var target = new URL(returnUrl, location.href);
      // Stripe only returns to a web address; a javascript: or data: address would run script in the page.
      if (target.protocol !== 'http:' && target.protocol !== 'https:') throw new Error('Not a web address');
      target.searchParams.set(kind === 'setup' ? 'setup_intent' : 'payment_intent', id);
      target.searchParams.set(kind === 'setup' ? 'setup_intent_client_secret' : 'payment_intent_client_secret', secret || '');
      target.searchParams.set('redirect_status', failed ? 'failed' : 'succeeded');
      sdkLater(function () { window.location.assign(target.href); }, 120);
      return new Promise(function () {});
    } catch (error) {
      return sdkAnswer({ error: { type: 'invalid_request_error', code: 'parameter_invalid_empty', message: 'The return_url is not a valid URL.' } });
    }
  }

  // What stripe.confirm* does: the scenario decides success or a card decline; a method that leaves the page, or a
  // confirmation that asks for redirect, goes to return_url.
  function stripeConfirm(kind, secret, method, redirect, returnUrl) {
    var failed = sdkPayment === 'decline';
    var id = stripeIntentId(kind, secret);
    var made = stripeIntent(kind, id, secret, method, failed ? 'requires_payment_method' : 'succeeded');
    stripeConfirmed[id] = made.status;
    var leaves = STRIPE_REDIRECT.test(String(method).replace(/_/g, ''));
    if (returnUrl && (leaves || (redirect !== 'if_required' && !failed))) return stripeReturn(kind, id, secret, failed, returnUrl);
    var result = {};
    if (failed) result.error = stripeDeclined(kind, made); else result[stripeResultKey(kind)] = made;
    return sdkAnswer(result);
  }

  function stripeRetrieve(kind, secret) {
    var id = stripeIntentId(kind, secret);
    var query = new URLSearchParams(location.search);
    var status = stripeConfirmed[id];
    if (!status) {
      // The page the customer returned to: the redirect says how it went.
      var returned = query.get(kind === 'setup' ? 'setup_intent' : 'payment_intent') === id;
      status = returned && query.get('redirect_status') !== 'failed' ? 'succeeded' : 'requires_payment_method';
    }
    var result = {};
    result[stripeResultKey(kind)] = stripeIntent(kind, id, secret, 'card', status);
    return sdkAnswer(result, 60);
  }

  function stripePaymentMethod(type) {
    return { id: 'pm_markview_simulated', object: 'payment_method', type: type || 'card', livemode: false,
      card: { brand: 'visa', last4: '4242', exp_month: 12, exp_year: 2034, funding: 'credit', country: 'US' }, billing_details: {} };
  }

  // MARK: Elements

  // What the Link authentication and Address Elements hand to the page in `value`.
  function stripeFilled(type) {
    if (type === 'linkAuthentication') return { email: 'test@example.com' };
    if (type === 'address') {
      return { name: 'Test Customer', firstName: 'Test', lastName: 'Customer',
        address: { line1: '1 Test Street', line2: null, city: 'Test City', state: 'CA', postal_code: '94000', country: 'US' } };
    }
    return undefined;
  }

  function stripeChangeEvent(type, state) {
    var event = { elementType: type, empty: false, complete: true, collapsed: false };
    if (type === 'payment') event.value = { type: state.method };
    else if (/^card/.test(type)) event.brand = 'visa';
    else if (stripeFilled(type)) event.value = stripeFilled(type);
    return event;
  }

  function stripeDescribe(method) {
    return method === 'card' ? 'Test card 4242 4242 4242 4242 · 12/34 · 123'
      : STRIPE_REDIRECT.test(method.replace(/_/g, '')) ? 'A simulated bank page opens after you pay.' : 'Confirmed with a simulated code.';
  }

  // The radio buttons of the payment placeholder and the note on the chosen method.
  function stripeMethodChoices(spec, changed) {
    var state = spec.state;
    var methods = (spec.settings.paymentMethodTypes || state.options.paymentMethodTypes || STRIPE_DEFAULT_METHODS)
      .filter(function (m) { return typeof m === 'string'; });
    if (methods.indexOf(state.method) < 0) state.method = methods[0] || 'card';
    var detail = sdkNode('div', { 'class': 'note', text: stripeDescribe(state.method) });
    var children = methods.map(function (method) {
      var radio = sdkNode('input', { type: 'radio', name: 'method', value: method });
      if (method === state.method) radio.checked = true;
      radio.addEventListener('change', function () { state.method = method; detail.textContent = stripeDescribe(method); changed(); });
      return sdkNode('label', {}, [radio, sdkNode('span', { text: STRIPE_METHOD_LABELS[method] || method })]);
    });
    children.push(detail);
    return children;
  }

  function stripePlaceholder(spec, changed) {
    if (spec.type === 'payment') return stripeMethodChoices(spec, changed);
    if (/^card/.test(spec.type)) return [sdkNode('div', { text: 'Test card 4242 4242 4242 4242 · 12/34 · 123' })];
    return [sdkNode('div', { text: 'Simulated ' + spec.type + ' element' })];
  }

  // A listener of the page that throws surfaces as the page's own error; the other listeners are still called.
  function stripeNotify(fn, payload) {
    try { fn(payload || {}); } catch (error) { surface(error); }
  }

  // The listeners of one Element's events.
  function stripeListeners() {
    var handlers = Object.create(null);
    return {
      emit: function (name, payload) {
        (handlers[name] || []).slice().forEach(function (fn) { stripeNotify(fn, payload); });
      },
      add: function (name, fn) { (handlers[name] = handlers[name] || []).push(fn); },
      remove: function (name, fn) { handlers[name] = fn ? (handlers[name] || []).filter(function (h) { return h !== fn; }) : []; },
      clear: function () { handlers = Object.create(null); }
    };
  }

  // An Element: a labelled placeholder that raises the events the page listens to. The payment placeholder offers the
  // payment methods (the page's own `paymentMethodTypes`, or the usual ones) and reports the one chosen as `value.type`.
  function stripeElement(type, settings, state) {
    var listeners = stripeListeners();
    var host = null;
    var spec = { type: type, settings: settings, state: state };
    function changed() { listeners.emit('change', stripeChangeEvent(type, state)); }
    function announce(name) { listeners.emit(name, { elementType: type }); }
    var self = {
      mount: function (target) {
        var node = sdkTarget(target);
        self.unmount();
        host = sdkNode('div', { 'data-markview-standin': 'stripe-' + type });
        sdkBox(host, SDK_BADGE_PAYMENT, stripePlaceholder(spec, changed));
        node.appendChild(host);
        sdkLater(function () { announce('loaderstart'); }, 20);
        sdkLater(function () { announce('ready'); changed(); }, 60);
        return self;
      },
      unmount: function () { if (host && host.parentNode) host.parentNode.removeChild(host); host = null; },
      destroy: function () { self.unmount(); listeners.clear(); },
      update: function (next) { if (next) spec.settings = Object.assign({}, spec.settings, next); return self; },
      on: function (name, fn) { listeners.add(name, fn); return self; },
      once: function (name, fn) { var once = function (payload) { self.off(name, once); fn(payload); }; return self.on(name, once); },
      off: function (name, fn) { listeners.remove(name, fn); return self; },
      focus: function () { var first = host && host.shadowRoot && host.shadowRoot.querySelector('input'); if (first) first.focus(); },
      blur: function () {}, clear: function () {}, collapse: function () {}
    };
    if (type === 'address') self.getValue = function () { return sdkAnswer({ complete: true, isNewAddress: true, value: stripeFilled(type) }, 20); };
    return self;
  }

  function stripeElements(options) {
    var state = { method: 'card', secret: options && options.clientSecret || null, options: options || {}, made: Object.create(null) };
    var elements = {
      create: function (type, settings) { var made = stripeElement(type, settings || {}, state); state.made[type] = made; return made; },
      getElement: function (type) { return state.made[type] || null; },
      update: function (settings) { if (settings && settings.clientSecret) state.secret = settings.clientSecret; },
      fetchUpdates: function () { return sdkAnswer({}, 40); },
      submit: function () { return sdkAnswer({ selectedPaymentMethod: state.method }, 40); }
    };
    stripeStates.set(elements, state);
    return elements;
  }

  // MARK: The Stripe object

  function stripeStateFor(args) { return args.elements && stripeStates.get(args.elements) || {}; }

  function stripeConfirmElements(kind, args) {
    args = args || {};
    var state = stripeStateFor(args);
    return stripeConfirm(kind, args.clientSecret || state.secret, state.method || 'card', args.redirect, (args.confirmParams || {}).return_url);
  }

  function stripeConfirmations() {
    return {
      confirmPayment: function (args) { return stripeConfirmElements('payment', args); },
      confirmSetup: function (args) { return stripeConfirmElements('setup', args); },
      confirmCardPayment: function (secret) { return stripeConfirm('payment', secret, 'card', 'if_required', null); },
      confirmCardSetup: function (secret) { return stripeConfirm('setup', secret, 'card', 'if_required', null); },
      handleCardAction: function (secret) { return stripeConfirm('payment', secret, 'card', 'if_required', null); },
      retrievePaymentIntent: function (secret) { return stripeRetrieve('payment', secret); },
      retrieveSetupIntent: function (secret) { return stripeRetrieve('setup', secret); }
    };
  }

  function stripeCreatePaymentMethod(args) {
    args = args || {};
    var state = stripeStateFor(args);
    return sdkAnswer({ paymentMethod: stripePaymentMethod(args.type || state.method) }, 60);
  }

  function stripeCreateToken() {
    var card = stripePaymentMethod('card').card;
    return sdkAnswer({ token: { id: 'tok_markview_simulated', object: 'token', type: 'card', livemode: false, used: false, card: card } }, 60);
  }

  function stripeCreateConfirmationToken(args) {
    var state = stripeStateFor(args || {});
    return sdkAnswer({ confirmationToken: { id: 'ctoken_markview_simulated', object: 'confirmation_token', livemode: false,
      payment_method_preview: { type: state.method || 'card' } } }, 60);
  }

  function stripeTokens() {
    return {
      createPaymentMethod: stripeCreatePaymentMethod,
      createToken: stripeCreateToken,
      createConfirmationToken: stripeCreateConfirmationToken
    };
  }

  function stripeEmbeddedCheckout() {
    var host = null;
    var checkout = {
      mount: function (target) {
        var node = sdkTarget(target);
        checkout.unmount();
        host = sdkNode('div', { 'data-markview-standin': 'stripe-embedded-checkout' });
        sdkBox(host, SDK_BADGE_PAYMENT, [sdkNode('div', { text: 'Simulated Stripe Checkout' })]);
        node.appendChild(host);
      },
      unmount: function () { if (host && host.parentNode) host.parentNode.removeChild(host); host = null; },
      destroy: function () { checkout.unmount(); }
    };
    return sdkAnswer(checkout, 60);
  }

  // No wallet is offered.
  function stripePaymentRequest() {
    return { canMakePayment: function () { return sdkAnswer(null, 20); }, on: function () {}, off: function () {}, show: function () {},
      update: function () {}, abort: function () {}, isShowing: function () { return false; } };
  }

  function stripeRedirectToCheckout(options) {
    var session = options && options.sessionId ? String(options.sessionId) : 'markview_simulated';
    sdkLater(function () { window.location.assign('https://checkout.stripe.com/c/pay/' + encodeURIComponent(session)); }, 120);
    return new Promise(function () {});
  }

  function stripeCheckouts() {
    return {
      paymentRequest: stripePaymentRequest,
      redirectToCheckout: stripeRedirectToCheckout,
      initEmbeddedCheckout: stripeEmbeddedCheckout
    };
  }

  function stripeNotSimulated(name) {
    return function () {
      report('unsupported', 'stripe.' + name + '() is not simulated by UI Studio.');
      return sdkAnswer({ error: { type: 'invalid_request_error', code: 'markview_not_simulated', message: 'UI Studio does not simulate stripe.' + name + '().' } });
    };
  }

  function stripeClient() {
    var stripe = Object.assign({ elements: stripeElements }, stripeConfirmations(), stripeTokens(), stripeCheckouts(),
      { registerAppInfo: function () {}, _registerWrapper: function () {} });
    STRIPE_PAYMENT_METHODS.forEach(function (name) {
      stripe['confirm' + name + 'Payment'] = function (secret, data) {
        return stripeConfirm('payment', secret, name.toLowerCase(), 'if_required', data && data.return_url);
      };
    });
    STRIPE_NOT_SIMULATED.forEach(function (name) { stripe[name] = stripeNotSimulated(name); });
    return stripe;
  }

  function installStripe(url) {
    var Stripe = function Stripe() { return stripeClient(); };
    // Stripe.js@v3 reports 3; the release trains (js.stripe.com/basil/stripe.js) report their name. @stripe/stripe-js warns when
    // the loaded version is not the one it expects.
    Stripe.version = /^\/v3(\/|$)/.test(url.pathname) ? 3 : (url.pathname.split('/')[1] || 3);
    if (window.Stripe === undefined) window.Stripe = Stripe;
  }

  sdkRegister('stripe', 'Stripe.js — payments are simulated, no card is charged',
    function (url) { return url.hostname === 'js.stripe.com' && /^\/(v3|[a-z0-9]+\/stripe\.js)\/?$/.test(url.pathname); }, installStripe);
})(window.__markviewStudioParts, __MARKVIEW_STUDIO_CONFIG__);
