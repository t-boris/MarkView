// BUG-103: Google Maps, reCAPTCHA and analytics stand-ins, and the scripts that stay as they are.
import Foundation
import XCTest

@testable import MarkView

/// Stand-ins of the other SDKs and the addresses that get none.
enum StudioSDKStandInChecks: StudioWebChecks {
    @MainActor
    static func staticStripeTag(_ studio: UIStudioWebHarness) async {
        // A tag in the document: the global is there for the script that follows it, at DOMContentLoaded and at load.
        let mark = studio.events.count
        await studio.load(staticStripePage)
        await studio.waitUntil(3.0) { !studio.details(.standIn, since: mark).isEmpty }
        let staticSeen = await studio.text("return [window.seenAtOnce, window.seenLater, window.seenOnLoad].join(' ');")
        check("BUG-103 a <script src> tag of Stripe.js in the document has its global for the inline script that follows it",
              staticSeen == "function function function" && studio.details(.standIn, since: mark).first?.hasPrefix("stripe:") == true
              && studio.details(.blocked, since: mark).isEmpty, "\(staticSeen) \(studio.events.dropFirst(mark).map { "\($0.kind.rawValue): \($0.detail)" })")
    }

    @MainActor
    static func allowedAddress(_ studio: UIStudioWebHarness) async {
        // An address the person allowed is never replaced: the runtime is told the policy's own filters (the network is still cut here,
        // so the script fails and the page sees the failure itself).
        let allowedFilter = StudioConnectionPolicy.filter(forAllowed: "https://js.stripe.com/*") ?? ""
        let mark = studio.events.count
        await studio.load(stripePage, UIStudioPageSettings(allowedFilters: [allowedFilter]))
        await studio.waitUntil(3.0) { !studio.details(.blocked, since: mark).isEmpty }
        let allowedRun = await studio.text("""
            const outcome = await window.stripeReady.then(() => 'resolved', error => error.message);
            return outcome + ' ' + JSON.stringify(window.flags) + ' ' + typeof Stripe;
            """)
        check("BUG-103 an address the person allowed is not replaced: the page gets the script's own failure",
              allowedRun == #"Failed to load Stripe.js {"load":0,"error":1} undefined"# && studio.details(.standIn, since: mark).isEmpty
              && studio.details(.blocked, since: mark).first == "script https://js.stripe.com/v3",
              "\(allowedRun) \(studio.events.dropFirst(mark).map { "\($0.kind.rawValue): \($0.detail)" })")
        let sameRegex = await studio.js("""
            const re = new RegExp(filter, 'i');
            return [re.test('https://js.stripe.com/v3'), re.test('https://js.stripe.com.evil.test/v3'), re.test('http://js.stripe.com/v3')].join(' ');
            """, ["filter": allowedFilter]) as? String
        check("BUG-103 the policy's filter means the same in the page: its host and scheme, nothing look-alike", sameRegex == "true false false", sameRegex ?? "nil")
    }

    @MainActor
    static func mapsLoader(_ studio: UIStudioWebHarness) async {
        // Google Maps: Google's inline bootstrap loader and the callback form.
        let mark = studio.events.count
        await studio.load(mapsPage)
        await studio.waitUntil(3.0) { !studio.details(.standIn, since: mark).isEmpty }
        let map = await studio.text("""
            const { Map } = await google.maps.importLibrary('maps');
            const { Autocomplete } = await google.maps.importLibrary('places');
            const map = new Map(document.getElementById('map'), { center: { lat: 41.9, lng: -87.6 }, zoom: 10 });
            await new Promise(resolve => google.maps.event.addListenerOnce(map, 'idle', resolve));
            const root = document.querySelector('[data-markview-standin="google-maps"]').shadowRoot;
            const geo = await new google.maps.Geocoder().geocode({ address: 'Chicago' });
            return [root.textContent, typeof Autocomplete, geo.results[0].formatted_address].join(' | ');
            """)
        check("BUG-103 Google Maps: the inline loader's importLibrary gives a labelled placeholder map and the events pages wait for",
              map.contains("Simulated map") && map.contains("41.9000, -87.6000 \u{00b7} zoom 10") && map.contains("| function | Chicago"), map)
        check("BUG-103 Google Maps: reported as a stand-in", studio.details(.standIn, since: mark).first?.hasPrefix("google-maps:") == true
              && studio.details(.blocked, since: mark).isEmpty && studio.details(.runtimeError, since: mark).isEmpty,
              "\(studio.events.dropFirst(mark).map { "\($0.kind.rawValue): \($0.detail)" })")
    }

    @MainActor
    static func mapsClassicAndCallback(_ studio: UIStudioWebHarness) async {
        let classic = await studio.text(#"""
            await google.maps.importLibrary('maps');
            function Overlay(map) { this.setMap(map); }
            Overlay.prototype = new google.maps.OverlayView();
            Overlay.prototype.onAdd = function () {};
            const map = new google.maps.Map(document.getElementById('map'), { center: { lat: 1, lng: 2 }, zoom: 3 });
            const overlay = new Overlay(map);
            const marker = new google.maps.Marker({ position: { lat: 5, lng: 6 } });
            marker.setPosition({ lat: 7, lng: 8 });
            const geo = await new google.maps.Geocoder().geocode({ address: 'x' });
            const country = geo.results[0].address_components.find(c => c.types.includes('country')).short_name;
            return [overlay.getMap() === map, marker.getPosition().lat(), marker.getPosition().lng(),
                    google.maps.MapTypeControlStyle.DROPDOWN_MENU, google.maps.DirectionsStatus.OK, country].join(' ');
            """#)
        check("BUG-103 Google Maps: a classic OverlayView subclass, a {lat, lng} position, the control and status enums and geocoded components work",
              classic == "true 7 8 2 OK US", classic)
        await studio.load(mapsCallbackPage)
        await studio.waitUntil(3.0) { await studio.text("return String(window.initialised);") == "function function" }
        let initialised = await studio.text("return String(window.initialised);")
        check("BUG-103 Google Maps: the callback parameter of the script's address is called", initialised == "function function", initialised)
    }

    @MainActor
    static func recaptcha(_ studio: UIStudioWebHarness) async {
        // reCAPTCHA.
        let mark = studio.events.count
        await studio.load(recaptchaPage)
        await studio.waitUntil(3.0) {
            guard !studio.details(.standIn, since: mark).isEmpty else { return false }
            return await studio.text("return String(!!window.solved && !!document.querySelector('[data-markview-standin=\"recaptcha\"]'));") == "true"
        }
        let captcha = await studio.text("""
            const root = document.querySelector('[data-markview-standin="recaptcha"]').shadowRoot;
            const token = await grecaptcha.execute('k', { action: 'login' });
            return [window.solved, token, root.textContent.includes('Simulated reCAPTCHA')].join(' ');
            """)
        check("BUG-103 reCAPTCHA: onload and render run, the widget is labelled and solved, execute answers a token",
              captcha == "markview-simulated-recaptcha-token markview-simulated-recaptcha-token true", captcha)
        check("BUG-103 reCAPTCHA: reported as a stand-in", studio.details(.standIn, since: mark).first?.hasPrefix("recaptcha:") == true && studio.details(.blocked, since: mark).isEmpty)

        await studio.load(recaptchaInvisiblePage)
        await studio.waitUntil(3.0) { await studio.text("return window.log.join(',');") == "checked" }
        let atLoad = await studio.text("return window.log.join(',') + ' ' + document.querySelector('#go [data-markview-standin]') + ' ' + document.querySelectorAll('[data-markview-standin=\"recaptcha\"]').length;")
        _ = await studio.text("document.getElementById('go').click(); return 'clicked';")
        await studio.waitUntil(2.0) { await studio.text("return window.log.join(',');") == "checked,submit" }
        let afterClick = await studio.text("return window.log.join(',') + ' ' + window.submitted;")
        _ = await studio.text("grecaptcha.execute(); return 'executed';")
        await studio.waitUntil(2.0) { await studio.text("return window.log.join(',');") == "checked,submit,submit" }
        let afterExecute = await studio.text("return window.log.join(',');")
        check("BUG-103 reCAPTCHA: a checkbox widget is solved when drawn, an invisible one calls its callback only when asked (click or execute)",
              atLoad == "checked null 1" && afterClick == "checked,submit 0" && afterExecute == "checked,submit,submit", "\(atLoad) | \(afterClick) | \(afterExecute)")
    }

    @MainActor
    static func analytics(_ studio: UIStudioWebHarness) async {
        // Analytics.
        let mark = studio.events.count
        await studio.load(analyticsPage)
        await studio.waitUntil(3.0) { studio.details(.standIn, since: mark).count >= 5 }
        let analytics = await studio.text("""
            const answers = await new Promise(resolve => analytics.ready(() => resolve('ready')));
            return [window.loaded.join(','), typeof gtag, Array.isArray(dataLayer), analytics.track('x') instanceof Promise, answers,
                    posthog.isFeatureEnabled('flag'), typeof mixpanel.track, typeof plausible].join(' ');
            """)
        check("BUG-103 analytics: Google, Segment, Mixpanel, PostHog and Plausible load as no-ops and their callbacks run",
              analytics == "load,load,load,load,load function true true ready false function function", analytics)
        let standIns = studio.details(.standIn, since: mark).map { String($0.prefix(while: { $0 != ":" })) }.sorted()
        check("BUG-103 analytics: each SDK is reported once as a stand-in",
              standIns == ["google-tag", "mixpanel", "plausible", "posthog", "segment"] && studio.details(.blocked, since: mark).isEmpty, standIns.joined(separator: ","))

        await studio.load(analyticsCallbackPage)
        await studio.waitUntil(3.0) { await studio.text("return String(typeof analytics === 'object' && typeof gtag === 'function' && typeof ga === 'function' && typeof mixpanel === 'object');") == "true" }
        let finished = await studio.text(#"""
            analytics.track('Click', {}, {}, () => done.push('segment'));
            const promised = analytics.track('x') instanceof Promise;
            mixpanel.track('Click', {}, () => done.push('mixpanel'));
            gtag('event', 'purchase', { event_callback: () => done.push('gtag') });
            dataLayer.push({ event: 'signup', eventCallback: () => done.push('gtm') });
            ga('send', 'event', 'x', 'y', { hitCallback: () => done.push('ga') });
            analytics.on('track', () => done.push('listener'));
            await new Promise(resolve => setTimeout(resolve, 250));
            return done.sort().join(',') + ' ' + promised;
            """#)
        check("BUG-103 analytics: the completion callbacks of a report run (track then navigate), a listener is not called", finished == "ga,gtag,gtm,mixpanel,segment true", finished)
    }

    /// `nomodule`, and a session without the connection policy.
    @MainActor
    static func untouchedScripts(_ studio: UIStudioWebHarness) async {
        var mark = studio.events.count
        await studio.load(nomodulePage)
        await studio.settle(0.2)
        let legacy = await studio.text("return window.seen;")
        check("BUG-103 a tag with nomodule never runs, so nothing stands in for it", legacy == "undefined" && studio.details(.standIn, since: mark).isEmpty, legacy)
        mark = studio.events.count
        await studio.load(stripePage, UIStudioPageSettings(standIns: ["enabled": false]))
        await studio.waitUntil(3.0) { await studio.text("return String(window.flags.error);") == "1" }
        let unprotected = await studio.text("return await window.stripeReady.then(() => 'resolved', error => error.message);")
        check("BUG-103 without the connection policy in force no stand-in is installed", unprotected == "Failed to load Stripe.js" && studio.details(.standIn, since: mark).isEmpty, unprotected)
    }

    /// What is not registered stays blocked; a look-alike address is not an SDK.
    @MainActor
    static func unregisteredScripts(_ studio: UIStudioWebHarness) async {
        // What is not registered stays blocked; a look-alike address is not an SDK.
        let mark = studio.events.count
        await studio.load(unregisteredPage)
        await studio.waitUntil(3.0) {
            guard studio.details(.blocked, since: mark).count >= 3 else { return false }
            return await studio.text("return String(window.outcome.length);") == "3"
        }
        let other = await studio.text("return window.outcome.join(',') + ' ' + typeof Stripe;")
        check("BUG-103 an unregistered script and look-alikes of Stripe's address stay blocked: the page's own error handlers run",
              other == "error,error,error undefined" && studio.details(.standIn, since: mark).isEmpty && studio.details(.blocked, since: mark).count == 3,
              "\(other) \(studio.events.dropFirst(mark).map { "\($0.kind.rawValue): \($0.detail)" })")
    }
}
