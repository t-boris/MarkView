import AppKit
import Foundation
import WebKit
import XCTest
import MarkViewCore
@testable import MarkView

extension PrototypeRuntimeChecks {
    func checkLoadAndNavigation(_ browser: PrototypeRuntimeBrowser) {
        browser.load()
        check(browser.page.finished, "the page loads")

        check(browser.js("return location.hash") as? String == "#/tickets", "an empty route goes to the first screen")
        check(browser.js("return [].map.call(document.querySelectorAll('.app-nav a'), a => a.textContent).join(',')") as? String == "Tickets,Reports,Broken",
              "the navigation lists the plan's screens without parameters")
        check(browser.js("return document.querySelector('.app-nav a.is-active').textContent") as? String == "Tickets", "the current screen is highlighted")
        check(browser.text().contains("New laptop") && browser.text().contains("VPN drops"), "the screen renders the seeded records through App.load")
    }

    func checkRoles(_ browser: PrototypeRuntimeBrowser) {
        check(browser.js("return document.querySelectorAll('.can-delete').length") as? Int == 0, "the first role lacks a permission granted to another")
        check(browser.js("return document.querySelector('.app-role select').value") as? String == "Agent", "the role switch shows the first role")

        _ = browser.js("App.setRole('Admin')")
        browser.waitUntil(5) { (browser.js("return document.querySelectorAll('.can-delete').length") as? Int) == 3 }
        check(browser.js("return document.querySelectorAll('.can-delete').length") as? Int == 3, "switching the role re-renders with its permissions")
    }

    func checkQueryAndRouteParameters(_ browser: PrototypeRuntimeBrowser) {
        browser.go("/tickets?status=Closed") { browser.text().contains("VPN drops") && !browser.text().contains("New laptop") }
        check(browser.text().contains("VPN drops") && !browser.text().contains("New laptop"), "query parameters reach ctx.query")

        browser.go("/tickets/t-2") { (browser.js("return !!document.querySelector('select.status')") as? Bool) == true }
        check(browser.text().contains("VPN drops"), "route parameters reach ctx.params")
        check(browser.js("return document.querySelector('select.status').value") as? String == "Closed", "App.h sets a select's value after its options")
        check(browser.js("return document.querySelector('.app-nav a.is-active').textContent") as? String == "Tickets", "a detail route highlights its list")

        browser.go("/reports") { browser.text().contains("still being built") }
        check(browser.text().contains("still being built"), "a planned screen that is not written says so")
    }

    func checkBrokenAndUnknownRoutes(_ browser: PrototypeRuntimeBrowser) {
        let before = browser.page.messages.count
        browser.go("/broken") { browser.text().contains("failed to render") }
        check(browser.text().contains("failed to render"), "a screen that throws shows a failure card")
        let reported = browser.page.messages.dropFirst(before).joined(separator: " | ")
        print("     reported: \(reported)")
        check(reported.contains("missingHelper") && reported.contains("screens/broken.js:2"), "the error reaches the Studio with the screen's file and line")

        browser.go("/nowhere") { (browser.js("return location.hash") as? String) == "#/tickets" }
        check(browser.js("return location.hash") as? String == "#/tickets", "an unknown route goes to the first screen")
    }

    func checkDataStore(_ browser: PrototypeRuntimeBrowser) {
        let created = browser.js("var r = DB.create('Ticket', { title: 'Fresh', status: 'Open' }); return r.id + '|' + DB.count('Ticket')") as? String ?? ""
        check(created.hasSuffix("|4") && !created.hasPrefix("|"), "DB.create adds a record with an id: \(created)")
        browser.page.finished = false
        _ = browser.js("location.reload()")
        browser.waitUntil(10) { browser.page.finished && (browser.js("return typeof DB === 'object' ? DB.count('Ticket') : -1") as? Int) == 4 }
        check(browser.js("return DB.count('Ticket')") as? Int == 4, "changes survive a reload")
        check(browser.js("return localStorage.getItem('mv-proto-db:desk') !== null") as? Bool == true, "the data is stored under the prototype's key")
        _ = browser.js("DB.reset()")
        check(browser.js("return DB.count('Ticket')") as? Int == 3, "DB.reset restores the seed")
        check(browser.js("return DB.list('Ticket', { q: 'vpn' }).total") as? Int == 1, "text search")
        check(browser.js("return DB.list('Ticket', { sort: 'title', dir: 'desc', page: 2, pageSize: 2 }).items.map(t => t.title).join(',')") as? String == "New laptop",
              "sorting and pages")
    }

    func checkForcedStates(_ browser: PrototypeRuntimeBrowser) {
        _ = browser.js("document.querySelector('.app-proto-empty').click()")
        browser.waitUntil(5) { browser.text().contains("No tickets") }
        check(browser.text().contains("No tickets"), "Force empty state empties the lists")
        _ = browser.js("document.querySelector('.app-proto-empty').click(); document.querySelector('.app-proto-error').click()")
        browser.waitUntil(5) { (browser.js("return !!document.querySelector('.app-main [role=alert]')") as? Bool) == true }
        check(browser.js("return !!document.querySelector('.app-main [role=alert]')") as? Bool == true && browser.text().contains("Retry"), "Force error state shows the error card")
        _ = browser.js("document.querySelector('.app-proto-error').click()")
        browser.waitUntil(5) { (browser.js("return !!document.querySelector('.app-main [role=alert]')") as? Bool) == false }
    }

    func checkScreensAndOverlays(_ browser: PrototypeRuntimeBrowser) {
        check(browser.js("var e = App.renderScreen('ticket', { params: { id: 't-1' } }); return e instanceof Element") as? Bool == true, "renderScreen returns an element")
        check(browser.js("return App.renderScreen('reports').textContent") as? String == "ReportsThis part is still being built.", "renderScreen of a missing screen is a panel")

        _ = browser.js("App.toast('Saved', 'success')")
        check(browser.js("return !!document.querySelector('.app-toasts .toast.toast-success')") as? Bool == true, "toasts use the documented classes")
        let confirmed = browser.js("var p = App.confirm('Delete?', { danger: true }); document.querySelector('.modal .btn-danger').click(); return await p") as? Bool
        check(confirmed == true && browser.js("return document.querySelectorAll('.modal').length") as? Int == 0, "confirm resolves and closes")
    }

    func checkAudit(_ browser: PrototypeRuntimeBrowser) {
        browser.go("/tickets") { browser.text().contains("New laptop") }
        let audit = browser.js("return await window.__mvAudit()") as? [String: Any]
        let report = PrototypeAudit.report(from: audit)
        let kinds = Dictionary(uniqueKeysWithValues: (report?.findings ?? []).map { ($0.id, $0.kind) })
        print("     audit: \(String(describing: report))")
        check(report?.checked == 3, "the audit opens the three routes without parameters")
        check(kinds["tickets"] == nil, "the audit finds the working screen fine (the shell is chrome)")
        check(kinds["reports"] == .unbuilt, "the audit reports the unwritten screen")
        check(kinds["broken"] == .error, "the audit reports the failing screen")
    }

    func checkSeedProblems() {
        check(PrototypeRuntime.seedProblem("DB.seed({ \"A\": [{ id: \"a\", note: \"say \"hi\"\" }] });")?.contains("does not run") == true,
              "an unescaped quote in seed.js is caught")
        check(PrototypeRuntime.seedProblem("DB.seed({ \"A\": [{ id: \"a\", at: DB.days(-1) }] });") == nil, "a valid seed passes")
        check(PrototypeRuntime.seedProblem("DB.seed({});")?.contains("no entity") == true, "an empty seed is refused")
        check(PrototypeRuntime.seedProblem("var x = 1;")?.contains("must call") == true, "a file without DB.seed is refused")
    }
}
