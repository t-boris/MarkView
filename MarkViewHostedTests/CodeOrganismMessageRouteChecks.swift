import Foundation
import MarkViewCore
import WebKit
import XCTest
@testable import MarkView

extension EditorHostTests {
    @MainActor
    func checkMessageRoute(web: WKWebView, bridge: ArchitectureBridgeRecorder) async throws {
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Tests/Fixtures/OrganismOrders")
        let repo = FileManager.default.temporaryDirectory.appendingPathComponent("mv-route-\(UUID().uuidString)")
        try await Task.detached { try FileManager.default.copyItem(at: fixture, to: repo) }.value
        defer { try? FileManager.default.removeItem(at: repo) }
        let host = OrganismTestHost(project: repo)
        let store = CodeOrganismStore(host: host)
        await store.build(root: repo)?.value
        XCTAssertNil(store.state.error)
        let snapshot = try XCTUnwrap(store.state.currentSnapshotId)
        let state = try organismStateJSON(store.state)
        let before = bridge.messages.count
        let result = try await organismScriptResult(web, organismRouteScript, arguments: ["root": repo.path, "json": state], missing: "Missing route result")
        XCTAssertEqual(result, "passed")
        guard result == "passed" else { return }
        checkRouteSources(organismSourceOpens(bridge, after: before), snapshotId: snapshot)
        try await checkProjectBoundaries(web: web, bridge: bridge, repo: repo, store: store)
    }

    private func checkRouteSources(_ opens: [[String: Any]], snapshotId snapshot: String) {
        let expected = Array(repeating: ("services/orders/main.go", 15), count: 4) + [
            ("packages/types/order.go", 5), ("services/risk/main.go", 11), ("services/risk/main.go", 14),
            ("services/risk/main.go", 20), ("services/risk/ledger/book.go", 6), ("services/risk/ledger/book.go", 6)
        ]
        XCTAssertEqual(opens.count, expected.count * 2)
        for (i, message) in opens.enumerated() {
            let site = expected[i % expected.count]
            XCTAssertEqual(message["snapshotId"] as? String, snapshot)
            XCTAssertEqual(message["path"] as? String, site.0)
            XCTAssertEqual(message["line"] as? Int, site.1)
        }
    }
}

/// Follows one message from publisher to subscriber on the orders fixture, with its example and evidence.
private let organismRouteScript = """
    try {
    const require = (ok, label) => { if (!ok) throw new Error(label); };
    const payload = {root, snapshot: {views: [{id: 'modules', nodes: [{id: 'm:', kind: 'root', name: 'Orders'}], edges: []}],
        coverage: {}, metrics: {}, deploymentHints: [], scannedAt: new Date().toISOString()}};
    window.showArchitecture(payload);
    document.querySelector('[data-arch-view="organism"]').click();
    const state = JSON.parse(json);
    window.setOrganismState(root, state);
    const view = document.getElementById('arch-organism');
    const body = view.querySelector('.organism-inspector-body');
    const route = name => body.querySelector('[data-route-subject="' + name + '"]');
    const control = name => body.querySelector('[data-route-control="' + name + '"]');
    const marker = name => view.querySelector('[data-route-marker="' + name + '"]');
    const group = state.model.anatomy.organGroups.find(g => g.name === 'orders');
    const outline = () => body.querySelector('[data-organ-id="' + group.id + '"]');
    const overview = () => view.querySelector('.organism-inspector-head-actions button:last-child').click();
    const visible = el => {
        const b = el.getBoundingClientRect();
        return el.contains(document.elementFromPoint(b.x + b.width / 2, b.y + b.height / 2));
    };
    const details = async el => {
        const ready = new Promise(resolve => el.addEventListener('toggle', resolve, { once: true }));
        el.open = true;
        await ready;
    };
    for (const theme of ['light', 'dark']) {
        document.documentElement.dataset.theme = theme;
        window.MVArchitecture.organism.setTheme();
        require(outline(), 'Orders is selectable');
        outline().click();
        require(route('orders.rejected'), 'Unmatched publication listed on organ');
        body.querySelector('[data-organism-control="open-cutaway"]').click();
        view.querySelector('.organism-cut-cell[title="services/orders/main.go"]').click();
        require(route('orders.created').textContent.includes('submit'), 'Sender in file cell');
        route('orders.created').click();
        require(body.textContent.includes('Possible delivery') && body.textContent.includes('exact subject') &&
            !body.textContent.includes('0x34'), 'Static routes carry no example values');
        const location = () => marker('transport').style.transform;
        const original = location();
        require(visible(marker('transport')) && visible(marker('contracts')), theme + ' two reachable map markers');
        control('contracts').click();
        require(!marker('contracts') && location() === original, 'Remove joint in place');
        control('contracts').click();
        require(location() === original && marker('possible'), 'Restore joint without moving route');
        for (const layer of ['transport', 'contracts']) {
            marker(layer).click();
            body.querySelector('[data-route-layer="' + layer + '"]').click();
        }
        require(visible(marker('possible')), 'Receiver hit area');
        marker('possible').click();
        require(document.activeElement.dataset.routeSource === 'services/risk/main.go:11', 'Map to registration');
        control('example').click();
        const timeline = view.querySelector('.organism-scenario');
        require(timeline.querySelector('.organism-scenario-title').textContent.includes('Simulation') &&
            Array.from(timeline.querySelectorAll('[data-operation="Transform"]')).some(el => el.textContent.includes('Message bytes → string')),
            'The modeled example shares the causal timeline');
        for (const value of ['Supplied input', 'ID: "42"', 'Cents: 1500', '[]byte(order.ID)', '0x34 0x32 · 2 bytes',
            'Cents is omitted', 'Assumed delivery', 'Derived receiver string · "42"', 'ledger.Record(string(msg.Data))',
            'approve(msg)', 'Reuses message data', 'No known subscriber']) {
            require(body.textContent.includes(value), 'Missing ' + value);
        }
        const exampleWhy = body.querySelector('[data-atlas-why]');
        await details(exampleWhy);
        require(exampleWhy.textContent.includes('Simulation input') && exampleWhy.textContent.includes('Heuristic') &&
            exampleWhy.textContent.includes('Source code'), 'Independent evidence labels');
        const addresses = Array.from(body.querySelectorAll('[data-route-source]'), el => el.dataset.routeSource);
        for (const address of ['services/orders/main.go:14', 'packages/types/order.go:5', 'packages/subjects/subjects.go:4',
            'services/risk/main.go:11', 'services/risk/main.go:14', 'services/risk/main.go:15',
            'services/risk/ledger/book.go:5', 'services/risk/main.go:16', 'services/risk/main.go:19', 'services/risk/main.go:20']) {
            require(addresses.includes(address), 'Missing source ' + address);
        }
        body.querySelector('[data-route-source="packages/types/order.go:5"]').click();
        window.leaveArchitectureView();
        window.showArchitecture(payload);
        require(body.textContent.includes('Derived receiver string'), 'Return to the same example');
        control('example').click();
        require(!body.textContent.includes('0x34'), 'Clear example');
        control('example').click();
        const step = name => timeline.querySelector('[data-scenario-control="' + name + '"]');
        const write = () => timeline.querySelector('[data-operation="Write"]');
        const frameText = () => body.querySelector('[data-simulation-memory]').textContent;
        require(write() && write().textContent.includes('exposure'), 'Modeled ledger write');
        write().click();
        require(frameText().includes('"42":1') && body.textContent.includes('Missing → 1'), 'Default update');
        step('previous').click();
        require(frameText().includes('Missing') && !frameText().includes('"42":1'), 'Rewind restores missing counter');
        step('next').click();
        require(frameText().includes('"42":1'), 'Forward navigation has no duplicate effect');
        step('simulate').click();
        const field = name => view.querySelector('dialog[open] [data-simulation-field="' + name + '"]');
        const run = () => view.querySelector('dialog[open] [data-simulation-run]');
        field('memory').value = '{"exposure":{"42":5}}';
        run().click();
        write().click();
        require(frameText().includes('"42":6'), 'Supplied memory');
        step('simulate').click();
        const delivery = view.querySelector('dialog[open] [data-simulation-choice*="orders.created"]');
        delivery.value = 'No delivery';
        delivery.dispatchEvent(new Event('change'));
        run().click();
        require(!write() && !timeline.querySelector('[data-operation="Receive"]'), 'Delivery disabled');
        step('close').click();
        overview();
        outline().click();
        route('orders.created').click();
        route('risk.approved').click();
        require(body.textContent.includes('No known subscriber') && body.textContent.includes('risk.approved'), 'Terminal route');
        overview();
        require(!marker('transport') && !marker('contracts'), 'Clear overlays');
        outline().click();
        route('orders.rejected').click();
        require(body.textContent.includes('No known subscriber'), 'Unmatched rejection');
        overview();
        const metric = name => body.querySelector('[data-metric="' + name + '"]');
        const participants = () => Array.from(body.querySelectorAll('.organism-count-disclosure [data-participant]'),
            row => row.dataset.participant);
        require(body.textContent.includes('Tests and docs excluded') && body.textContent.includes('Partial analysis'),
            'Coverage and file-only precision');
        metric('Lines').click();
        require(participants().length === state.model.files.length &&
            new Set(participants()).size === state.model.files.length, 'One contribution per file');
        const riskFiles = state.model.files.filter(f => f.filePath.startsWith('services/risk/'));
        const risk = state.model.anatomy.organGroups.find(g => g.name === 'risk');
        body.querySelector('[data-organ-id="' + risk.id + '"]').click();
        metric('Files').click();
        require(participants().length === 2 && riskFiles.every(f => participants().includes(f.id)),
            'Risk owns its two files despite multiple roles');
        metric('Lines').click();
        require(metric('Lines').querySelector('.organism-kpi-val').textContent ===
            String(riskFiles.reduce((n, f) => n + f.loc, 0)), 'Risk sums unique file lines');
        const consumers = metric('Event consumers');
        await details(consumers.parentElement.parentElement);
        await details(consumers);
        const consumer = consumers.querySelector('[data-participant]');
        require(consumer?.textContent.includes('orders.created'), 'Resolved event consumer');
        await details(consumer);
        require(consumer.textContent.includes('services/orders/main.go:15') &&
            consumer.textContent.includes('services/risk/main.go:11'), 'Counter exposes sender and receiver');
        body.querySelector('[data-organism-control="open-cutaway"]').click();
        const plane = view.querySelector('.organism-cutaway');
        const riskFile = () => plane.querySelector('.organism-cut-cell[title="services/risk/main.go"]');
        const role = name => body.querySelector('[data-atlas-role="' + name + '"]');
        for (const [name, line] of [['Registration', 11], ['Input handler', 14], ['Publication', 20]]) {
            riskFile().click();
            require(role(name), 'File role ' + name);
            role(name).click();
            const address = 'services/risk/main.go:' + line;
            const selected = () => body.querySelector('[data-selected-role="' + name + '"]');
            require(selected()?.querySelector('[data-atlas-source]')?.dataset.atlasSource.split('–')[0] === address,
                name + ' selection');
            const why = body.querySelector('[data-atlas-why]');
            await details(why);
            require(why.textContent.includes('Source code') && why.textContent.includes(address), 'Site evidence');
            if (line === 11) require(why.textContent.includes('services/orders/main.go:15') &&
                why.textContent.includes('services/risk/main.go:14'), 'Registration links both sides');
            if (line === 20) require(role('Wire contract') && why.textContent.includes('unresolved'), 'Publication and wire roles');
            selected().querySelector('[data-atlas-source]').click();
            window.leaveArchitectureView();
            window.showArchitecture(payload);
            require(!plane.hidden && selected(), 'Return to ' + name);
        }
        body.querySelector('.organism-cell-back').click();
        const cell = () => body.querySelector('[data-atlas-cell]');
        require(cell()?.textContent.includes('services/risk/ledger/book.go') &&
            cell().textContent.includes('services/risk/main.go') && role('Registration') && role('Publication') &&
            role('Public method') && role('Mutation'), 'Multi-file membrane, method and state');
        body.querySelector('[data-atlas-job="Update exposure"]').click();
        const job = () => body.querySelector('[data-selected-job="Update exposure"]');
        require(job() && body.textContent.includes('onOrderCreated') && body.textContent.includes('Record') &&
            body.textContent.includes('Message bytes → string') && body.textContent.includes('exposure[id]++'),
            'Functions, conversion and write');
        body.querySelector('[data-atlas-source="services/risk/ledger/book.go:6"]').click();
        window.leaveArchitectureView();
        window.showArchitecture(payload);
        require(!plane.hidden && job(), 'Restore group and Risk cutaway');
        body.querySelector('.organism-cell-back').click();
        require(cell()?.textContent.includes('onOrderCreated'), 'Restore behavioral cell');
        riskFile().click();
        require(route('orders.created').textContent.includes('onOrderCreated') &&
            route('risk.approved').textContent.includes('approve'), 'Both directions in Risk');
        route('orders.created').click();
        require(body.querySelector('[data-route-source="services/risk/main.go:11"]'), 'Registration from Risk');
        body.querySelector('.organism-organ-back').click();
        require(body.querySelector('[data-organ-id="' + risk.id + '"]'), 'Return to Risk');
        view.querySelector('[data-organism-control="system-index"]').click();
        body.querySelector('[data-system-view="control"]').click();
        body.querySelector('[data-system-site][data-mechanism="Callback"]').click();
        require(body.textContent.includes('Possible invocation'), 'Registration alone is not an invocation');
        const follow = name => body.querySelector('[data-follow-operation="' + name + '"]').click();
        follow('onOrderCreated');
        require(body.textContent.includes('ledger.Record') && body.textContent.includes('Inside cell'), 'Control reaches the Risk cell');
        follow('Record');
        follow('exposure');
        const memory = view.querySelector('[data-system-marker="state"].is-current');
        require(memory?.textContent.includes('Write → exposure') && !memory.hidden, 'State marker stays selected');
        require(body.textContent.includes('Process memory') && body.textContent.includes('Owner · risk') &&
            !body.textContent.includes('Database'), 'Process-local exposure');
        body.querySelector('[data-state-operation="exposure[id]++"]').click();
        window.leaveArchitectureView();
        window.showArchitecture(payload);
        body.querySelector('.organism-path-back').click();
        body.querySelector('.organism-path-back').click();
        require(body.querySelector('[data-follow-operation="Record"]'), 'Back to handler');
        view.querySelector('[data-organism-control="system-index"]').click();
        body.querySelector('[data-system-view="exchange"]').click();
        Array.from(body.querySelectorAll('[data-system-site="exchange"]')).find(el =>
            el.textContent.includes('subscribe · orders.created')).click();
        require(body.textContent.includes('onOrderCreated') && body.textContent.includes('External broker') &&
            body.textContent.includes('localhost:4222'), 'Risk broker entry');
        body.querySelector('[data-project-bus]').click();
        require(body.textContent.includes('Project bus') && body.textContent.includes('External broker connections'), 'Logical hub');
        body.querySelector('[data-full-anatomy]').click();
    }
    window.setOrganismState(root, { ...state, folderScope: 'services/risk' });
    const files = body.querySelector('[data-metric="Files"]');
    require(files.querySelector('.organism-kpi-val').textContent === '2 / ' + state.model.files.length,
        'Folder keeps the repository denominator');
    files.click();
    const rows = Array.from(body.querySelectorAll('.organism-count-disclosure [data-participant]'));
    require(rows.length === state.model.files.length && rows.filter(r => r.textContent.includes('Visible')).length === 2,
        'Filtered list accounts for every file');
    return "passed";
    } catch (error) {
        return String(error) + " · " + error.stack;
    }
    """
