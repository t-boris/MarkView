import AppKit
import Foundation
import WebKit
import XCTest
import MarkViewCore
@testable import MarkView

extension PrototypeRuntimeChecks {
    func writeSite(at site: URL) {
        let plan = try! PrototypePlan(structured: [
            "title": "Help desk", "summary": "", "assumptions": [], "gaps": [], "roles": ["Agent — answers tickets", "Admin: everything"],
            "entities": [], "styles": [], "themes": [], "defaultTheme": "",
            "screens": [
                ["id": "tickets", "name": "Tickets", "route": "/tickets", "purpose": ""],
                ["id": "ticket", "name": "Ticket", "route": "/tickets/:id", "purpose": ""],
                ["id": "reports", "name": "Reports", "route": "/reports", "purpose": ""],
                ["id": "broken", "name": "Broken", "route": "/broken", "purpose": ""],
            ]] as [String: Any])
        let roles = PrototypeRuntime.roleNames(["Agent — answers tickets", "Admin: everything"])
        check(roles == ["Agent", "Admin"], "role names are cut from the plan's descriptions: \(roles)")
        for file in PrototypeRuntime.files(plan: plan, key: "desk", roles: roles) { write(file.path, file.content, at: site) }
        write("seed.js", seedScript, at: site)
        write("screens/tickets.js", ticketsScript, at: site)
        write("screens/ticket.js", ticketScript, at: site)
        write("screens/broken.js", brokenScript, at: site)
        // screens/reports.js is not written: its route must say it is still being built.
    }

    private func write(_ path: String, _ text: String, at site: URL) {
        let url = site.appendingPathComponent(path)
        try! FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try! text.write(to: url, atomically: true, encoding: .utf8)
    }

    private var seedScript: String {
        """
        DB.seed({ "Ticket": [
          { id: "t-1", title: "Printer jams", status: "Open", opened: DB.days(-2) },
          { id: "t-2", title: "VPN drops", status: "Closed", opened: DB.days(-9) },
          { id: "t-3", title: "New laptop", status: "Open", opened: DB.days(-1) }
        ] });
        """
    }

    private var ticketsScript: String {
        """
        App.allow('Admin', ['ticket.delete']);
        App.register({ id: 'tickets', route: '/tickets', title: 'Tickets', render: function (ctx) {
          return App.load(function () {
            var page = DB.list('ticket', { filter: { status: ctx.query.status || '' }, sort: 'title' });
            if (!page.total) return App.empty({ title: 'No tickets' });
            return App.h('table', { class: 'table' }, page.items.map(function (t) {
              return App.h('tr', null, App.h('td', null, App.h('a', { href: '#/tickets/' + t.id }, t.title)), App.h('td', null, t.status),
                App.can('ticket.delete') ? App.h('td', { class: 'can-delete' }, 'x') : null);
            }));
          });
        } });
        """
    }

    private var ticketScript: String {
        """
        App.register({ id: 'ticket', route: '/tickets/:id', render: function (ctx) {
          var t = DB.get('Ticket', ctx.params.id);
          return App.h('div', { class: 'card' }, App.h('h1', null, t ? t.title : 'Missing'), App.h('select', { class: 'status', value: t && t.status },
            App.h('option', { value: 'Open' }, 'Open'), App.h('option', { value: 'Closed' }, 'Closed')));
        } });
        """
    }

    private var brokenScript: String {
        """
        App.register({ id: 'broken', route: '/broken', render: function () {
          return missingHelper();
        } });
        """
    }
}
