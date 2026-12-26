// BUG-103 in a real WebKit page: the page is served over HTTP and the application connection policy is installed as a content
// rule list, so a script of an SDK is blocked exactly as in a session; the runtime then stands in for the registered SDKs.
import Foundation
import XCTest

@testable import MarkView

/// Stand-ins for blocked SDK scripts: the run, and Stripe.js.
enum StudioStandInChecks: StudioWebChecks {
    @MainActor
    static func run(source: String) async {
        watchdog.reached("BUG-103 stand-ins for blocked SDK scripts")
        guard let server = try? LoopbackServer(), let port = await server.start() else {
            check("BUG-103 a loopback server starts", false)
            return
        }
        defer { server.stop() }
        let studio = UIStudioWebHarness(source: source, port: port, visible: false)
        defer { studio.close() }
        studio.server = server
        let identifier = "markview-ui-studio-standins-harness-" + UUID().uuidString
        let json = StudioConnectionPolicy.ruleListJSON(appOrigin: studio.origin, allowed: [])
        guard let list = await StudioConnectionPolicy.compile(identifier: identifier, json: json) else {
            check("BUG-103 the connection policy compiles", false, json)
            return
        }
        defer { StudioConnectionPolicy.remove(identifier: identifier) }
        studio.webView.configuration.userContentController.add(list)
        await stripeLoader(studio)
        await paymentElement(studio)
        await redirectReturn(studio)
        await otherStripeCalls(studio)
        await moreStripeElements(studio)
        await declinedPayment(studio)
        await StudioSDKStandInChecks.staticStripeTag(studio)
        await StudioSDKStandInChecks.allowedAddress(studio)
        await StudioSDKStandInChecks.mapsLoader(studio)
        await StudioSDKStandInChecks.mapsClassicAndCallback(studio)
        await StudioSDKStandInChecks.recaptcha(studio)
        await StudioSDKStandInChecks.analytics(studio)
        await StudioSDKStandInChecks.untouchedScripts(studio)
        await StudioSDKStandInChecks.unregisteredScripts(studio)
    }

    /// The policy's block ends in a stand-in; the loader gets `load`, not `error`.
    @MainActor
    static func stripeLoader(_ studio: UIStudioWebHarness) async {
        // Stripe.js: the policy's block ends in a stand-in; the loader gets `load`, not `error`; nothing is reported as a failure.
        let mark = studio.events.count
        await studio.load(stripePage)
        await studio.waitUntil(3.0) { !studio.details(.standIn, since: mark).isEmpty }
        let ready = await studio.text("""
            const stripe = await window.stripeReady;
            const duck = ['elements', 'createToken', 'createPaymentMethod', 'confirmCardPayment'].every(name => typeof stripe[name] === 'function');
            return [duck, Stripe.version, JSON.stringify(window.flags)].join(' ');
            """)
        check("BUG-103 Stripe.js: the loader of @stripe/stripe-js gets the global and a load event, not the error", ready == #"true 3 {"load":1,"error":0}"#, ready)
        check("BUG-103 Stripe.js: reported as a stand-in, not as a blocked script or an unhandled rejection",
              studio.details(.standIn, since: mark).first?.hasPrefix("stripe: Stripe.js") == true && studio.details(.blocked, since: mark).isEmpty
              && studio.details(.runtimeError, since: mark).isEmpty, "\(studio.events.dropFirst(mark).map { "\($0.kind.rawValue): \($0.detail)" })")
        check("BUG-103 the stand-in event passes the bridge's validation", studio.rejected.isEmpty && !studio.details(.standIn, since: mark).isEmpty,
              studio.rejected.joined(separator: "; "))
    }

    @MainActor
    static func paymentElement(_ studio: UIStudioWebHarness) async {
        let paymentLabel = "Simulated payment \u{2014} no card is charged"
        let shown = await studio.text(#"""
            const stripe = await window.stripeReady;
            window.elements = stripe.elements({ clientSecret: 'pi_77_secret_abc' });
            const element = window.elements.create('payment');
            element.on('change', e => window.changes.push(e.elementType + ':' + (e.value && e.value.type) + ':' + e.complete));
            element.mount('#pay');
            await new Promise(resolve => element.on('ready', resolve));
            const root = document.querySelector('[data-markview-standin="stripe-payment"]').shadowRoot;
            return root.textContent.includes('Simulated payment — no card is charged') + ' ' + [...root.querySelectorAll('input')].map(i => i.value).join(',');
            """#)
        check("BUG-103 the Payment Element is a labelled placeholder offering the payment methods", shown == "true card,blik,p24,ideal,sepa_debit,paypal", shown)
        _ = paymentLabel
        let card = await studio.text("""
            const stripe = await window.stripeReady;
            const r = await stripe.confirmPayment({ elements: window.elements, redirect: 'if_required', confirmParams: { return_url: location.origin + '/done' } });
            return r.paymentIntent.status + ' ' + r.paymentIntent.id + ' ' + (r.error ? 'error' : 'no-error');
            """)
        check("BUG-103 confirmPayment with a card succeeds, stays on the page and names the intent of the client secret", card == "succeeded pi_77 no-error", card)
        let changes = await studio.text(#"""
            document.querySelector('[data-markview-standin="stripe-payment"]').shadowRoot.querySelector('input[value=p24]').click();
            return window.changes.join(' ');
            """#)
        check("BUG-103 the page hears the chosen method as the Payment Element's change event", changes == "payment:card:true payment:p24:true", changes)
    }

    @MainActor
    static func redirectReturn(_ studio: UIStudioWebHarness) async {
        _ = await studio.text("""
            const stripe = await window.stripeReady;
            stripe.confirmPayment({ elements: window.elements, redirect: 'if_required', confirmParams: { return_url: location.origin + '/done' } });
            return 'sent';
            """)
        await studio.waitUntil(3.0) { await studio.text("return location.pathname;") == "/done" }
        let returned = await studio.text("return location.pathname + location.search;")
        check("BUG-103 a method that leaves the page returns to return_url with the query Stripe adds",
              returned == "/done?payment_intent=pi_77&payment_intent_client_secret=pi_77_secret_abc&redirect_status=succeeded", returned)
        let retrieved = await studio.text("""
            const stripe = await window.stripeReady;
            const done = await stripe.retrievePaymentIntent('pi_77_secret_abc');
            const other = await stripe.retrievePaymentIntent('pi_99_secret_zzz');
            return done.paymentIntent.status + ' ' + other.paymentIntent.status;
            """)
        check("BUG-103 the page the customer returned to reads the outcome of its intent; another intent is not paid", retrieved == "succeeded requires_payment_method", retrieved)
    }

    @MainActor
    static func otherStripeCalls(_ studio: UIStudioWebHarness) async {
        let others = await studio.text("""
            const stripe = await window.stripeReady;
            const elements = stripe.elements({ clientSecret: 'seti_5_secret_q' });
            const setup = await stripe.confirmSetup({ elements, redirect: 'if_required', confirmParams: { return_url: location.origin + '/done' } });
            const old = await stripe.confirmCardPayment('pi_88_secret_k', { payment_method: { card: {} } });
            const method = await stripe.createPaymentMethod({ type: 'card', card: {} });
            const token = await stripe.createToken('card');
            return [setup.setupIntent.status, old.paymentIntent.status, method.paymentMethod.id, token.token.id].join(' ');
            """)
        check("BUG-103 confirmSetup, confirmCardPayment, createPaymentMethod and createToken answer", others == "succeeded succeeded pm_markview_simulated tok_markview_simulated", others)
        let unsupported = await studio.text("""
            const stripe = await window.stripeReady;
            const r = await stripe.collectBankAccountForPayment({ clientSecret: 'x' });
            return r.error.code;
            """)
        check("BUG-103 a Stripe method that is not simulated answers an error instead of throwing", unsupported == "markview_not_simulated", unsupported)
    }

    @MainActor
    static func moreStripeElements(_ studio: UIStudioWebHarness) async {
        let mark = studio.events.count
        let moreElements = await studio.text(#"""
            const stripe = await window.stripeReady;
            const elements = stripe.elements({ clientSecret: 'pi_11_secret_a' });
            const seen = [];
            const link = elements.create('linkAuthentication');
            link.on('change', e => seen.push('link:' + e.value.email));
            link.mount('#pay');
            const address = elements.create('address', { mode: 'billing' });
            address.on('change', e => seen.push('address:' + e.value.address.country));
            address.mount('#pay');
            await new Promise(resolve => setTimeout(resolve, 250));
            const value = await address.getValue();
            return seen.join(' ') + ' ' + value.complete + ' ' + value.value.name;
            """#)
        check("BUG-103 the Link authentication and Address Elements raise change with the value the real ones carry; Address has getValue",
              moreElements == "link:test@example.com address:US true Test Customer" && studio.details(.runtimeError, since: mark).isEmpty,
              "\(moreElements) \(studio.details(.runtimeError, since: mark))")
        let unsafeReturn = await studio.text(#"""
            const stripe = await window.stripeReady;
            const elements = stripe.elements({ clientSecret: 'pi_12_secret_b' });
            elements.create('payment').mount('#pay');
            window.ranScript = false;
            const r = await stripe.confirmPayment({ elements, confirmParams: { return_url: 'javascript:window.ranScript=true//' } });
            await new Promise(resolve => setTimeout(resolve, 400));
            return (r.error ? r.error.code : 'no-error') + ' ' + window.ranScript;
            """#)
        check("BUG-103 a return_url that is not a web address is refused, never run as script", unsafeReturn == "parameter_invalid_empty false", unsafeReturn)
    }

    /// An error scenario declines the card.
    @MainActor
    static func declinedPayment(_ studio: UIStudioWebHarness) async {
        // An error scenario declines the card.
        await studio.load(stripePage, UIStudioPageSettings(standIns: ["payment": "decline"]))
        await studio.waitUntil(3.0) { await studio.text("return typeof Stripe;") == "function" }
        let declined = await studio.text("""
            const stripe = await window.stripeReady;
            const elements = stripe.elements({ clientSecret: 'pi_66_secret_abc' });
            elements.create('payment').mount('#pay');
            const r = await stripe.confirmPayment({ elements, redirect: 'if_required', confirmParams: { return_url: location.origin + '/done' } });
            return r.error.type + ' ' + r.error.code + ' ' + r.error.payment_intent.status + ' ' + (r.paymentIntent ? 'intent' : 'no-intent');
            """)
        check("BUG-103 in an error scenario a card payment is declined as Stripe reports it", declined == "card_error card_declined requires_payment_method no-intent", declined)
        await studio.load(stripePage, UIStudioPageSettings(standIns: ["payment": "decline"]))
        await studio.waitUntil(3.0) { await studio.text("return typeof Stripe;") == "function" }
        _ = await studio.text("""
            const stripe = await window.stripeReady;
            const elements = stripe.elements({ clientSecret: 'pi_66_secret_abc' });
            elements.create('payment').mount('#pay');
            for (let i = 0; i < 40; i++) {
              const host = document.querySelector('[data-markview-standin="stripe-payment"]');
              if (host && host.shadowRoot && host.shadowRoot.querySelector('input[value=p24]')) break;
              await new Promise(resolve => setTimeout(resolve, 10));
            }
            document.querySelector('[data-markview-standin="stripe-payment"]').shadowRoot.querySelector('input[value=p24]').click();
            stripe.confirmPayment({ elements, redirect: 'if_required', confirmParams: { return_url: location.origin + '/done' } });
            return 'sent';
            """)
        await studio.waitUntil(3.0) { await studio.text("return location.pathname;") == "/done" }
        let failedReturn = await studio.text("return location.search;")
        check("BUG-103 in an error scenario a bank method comes back with redirect_status=failed",
              failedReturn == "?payment_intent=pi_66&payment_intent_client_secret=pi_66_secret_abc&redirect_status=failed", failedReturn)
    }
}
