import Foundation
import MarkViewCore
import WebKit
import XCTest
@testable import MarkView

extension EditorHostTests {
    @MainActor
    func checkSystemOverlays(web: WKWebView, bridge: ArchitectureBridgeRecorder) async throws {
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Tests/Fixtures/OrganismSystems")
        let repo = FileManager.default.temporaryDirectory.appendingPathComponent("mv-systems-\(UUID().uuidString)")
        try await Task.detached { try FileManager.default.copyItem(at: fixture, to: repo) }.value
        defer { try? FileManager.default.removeItem(at: repo) }
        let host = OrganismTestHost(project: repo)
        let store = CodeOrganismStore(host: host)
        await store.build(root: repo)?.value
        XCTAssertNil(store.state.error)
        let snapshot = try XCTUnwrap(store.state.currentSnapshotId)
        let state = try organismStateJSON(store.state)
        let before = bridge.messages.count
        let result = try await organismScriptResult(web, organismSystemsScript, arguments: ["root": repo.path, "json": state], missing: "Missing systems result")
        XCTAssertEqual(result, "passed")
        guard result == "passed" else { return }
        checkSystemSources(organismSourceOpens(bridge, after: before), snapshotId: snapshot)
    }

    private func checkSystemSources(_ opens: [[String: Any]], snapshotId snapshot: String) {
        let expected = [("services/inventory/Bridge.swift", 9), ("services/inventory/Bridge.swift", 2),
                        ("services/inventory/receive.ts", 4), ("packages/contracts/order.ts", 1), ("services/checkout/send.ts", 6),
                        ("services/checkout/send.ts", 7), ("packages/shared/normalize.go", 3), ("services/inventory/event.go", 7),
                        ("packages/shared/normalize.go", 1)]
        XCTAssertEqual(opens.count, expected.count * 2)
        for (i, message) in opens.enumerated() {
            let site = expected[i % expected.count]
            XCTAssertEqual(message["snapshotId"] as? String, snapshot)
            XCTAssertEqual(message["path"] as? String, site.0)
            XCTAssertEqual(message["line"] as? Int, site.1)
        }
    }
}

/// Walks the system overlays, routes and keyboard navigation of the systems fixture in both themes.
private let organismSystemsScript = """
    try {
        const require = (ok, label) => { if (!ok) throw new Error(label); };
        window.showArchitecture({root, snapshot: {views: [{id: 'modules', nodes: [{id: 'm:', kind: 'root', name: 'Shop'}], edges: []}],
            coverage: {}, metrics: {}, deploymentHints: [], scannedAt: new Date().toISOString()}});
        document.querySelector('[data-arch-view="organism"]').click();
        window.setOrganismState(root, JSON.parse(json));
        const view = document.getElementById('arch-organism');
        const body = view.querySelector('.organism-inspector-body');
        const get = selector => body.querySelector(selector);
        const marker = layer => view.querySelector('[data-system-marker="' + layer + '"].is-current');
        const row = (kind, text) => Array.from(body.querySelectorAll('[data-mechanism="' + kind + '"][data-system-site]'))
            .find(button => button.textContent.includes(text));
        const tap = element => {
            require(element && !element.hidden, 'Projected button');
            const b = element.getBoundingClientRect();
            require(element.contains(document.elementFromPoint(b.x + b.width / 2, b.y + b.height / 2)), 'Hit ' + element.title);
            element.click();
        };
        const index = () => view.querySelector('[data-organism-control="system-index"]').click();
        const transport = () => { index(); get('[data-system-view="transport"]').click(); };
        for (const theme of ['light', 'dark']) {
            document.documentElement.dataset.theme = theme;
            window.MVArchitecture.organism.setTheme();
            index();
            require(body.querySelectorAll('[data-system-view]').length === 6, 'Six views');
            require(body.querySelectorAll('[data-module-role]').length === 9, 'Nine roles');
            require(view.querySelector('.organism-arrange-select option[value="systems"]'), 'Systems arrangement');
            get('[data-system-view="transport"]').click();
            require(row('Bridge','addOrder') && row('IPC','receipt') && row('Queue','jobs') &&
                row('gRPC','Stock/Reserve') && row('Direct call','Normalize'), 'All mechanisms');
            const bundle = Array.from(view.querySelectorAll('[data-system-marker="transport"]'))
                .find(button => button.textContent.includes('4 × NATS'));
            require(bundle, 'Four NATS candidates bundled');
            bundle.click();
            require(body.querySelectorAll('[data-system-site="transport"]').length === 4, 'Each port pair in bundle');
            view.querySelector('[data-map-system="transport"]').click();
            row('Bridge', 'addOrder').click();
            require(get('[data-system-point="Registration"]') && get('[data-system-point="Handler"]') &&
                body.textContent.includes('AddOrder') && !body.textContent.includes('Encode JSON response'), 'Bridge only');
            get('[data-system-point="Handler"]').click();
            row('struct', 'AddOrder').click();
            require(body.textContent.includes('sku: String'), 'Swift bridge declaration');
            get('[data-system-point="Definition"]').click();
            transport();
            row('IPC', 'receipt').click();
            require(get('[data-system-point="Handler"]').textContent.includes('show') &&
                body.textContent.includes('Process boundary'), 'IPC endpoint');
            transport();
            row('Queue', 'jobs').click();
            require(get('[data-system-point="Handler"]').textContent.includes('work') &&
                body.textContent.includes('Routing rule unknown'), 'Queue endpoint');
            transport();
            index();
            get('[data-system-view="exchange"]').click();
            row('gRPC', 'Out · shop.Stock/Reserve').click();
            require(['opaque','SKU','Protobuf','Result'].every(s => body.textContent.includes(s)), 'External signature');
            get('[data-follow-operation^="In · Response"]').click();
            require(get('[data-exchange-direction="inbound"]').textContent.includes('Result'), 'RPC reply');
            index();
            get('[data-system-view="exchange"]').click();
            row('Bridge', 'addOrder').click();
            require(body.textContent.includes('Inline handler') && body.textContent.includes('AddOrder'), 'Bridge entry');
            transport();
            row('gRPC', 'Stock/Reserve').click();
            require(['SKU', 'Result', 'Unary', 'Implementation unknown'].every(s => body.textContent.includes(s)), 'RPC signature and gap');
            row('message', 'Result').click();
            require(get('[data-system-point="Consumes"]').textContent.includes('worker') &&
                body.textContent.includes('Producer unknown'), 'RPC client consumes the reply');
            get('[data-overlay="contracts"]').click();
            require(!marker('contracts') && get('[data-selected-site="transport"][data-mechanism="gRPC"]'),
                'Removing the reply joint retains its RPC');
            transport();
            row('Direct call', 'Normalize').click();
            require(get('[data-system-point="Callee"]') && body.textContent.includes('Return'), 'Direct call and return');
            transport();
            row('HTTP', '/inventory').click();
            require(body.textContent.includes('JSON.stringify(order)') && body.textContent.includes('Encode JSON response'), 'HTTP request and response');
            get('[data-system-point="Response"]').click();
            const location = () => marker('transport').style.transform;
            const original = location();
            get('[data-overlay="contracts"]').click();
            require(location() === original && marker('contracts'), 'Add contracts without moving HTTP');
            tap(marker('contracts'));
            require(get('[data-selected-site="contracts"]') && body.textContent.includes('sku: string') &&
                body.textContent.includes('count: number') && body.textContent.includes('Static dependency'), 'HTTP joint');
            get('[data-system-point="Definition"]').click();
            get('[data-system-point="Consumes"]').click();
            tap(marker('transport'));
            require(get('[data-selected-site="transport"]') && get('[data-mechanism="HTTP"]'), 'Transport selection');
            get('[data-system-point="Sender"]').click();
            get('[data-overlay="contracts"]').click();
            require(!marker('contracts') && location() === original && get('[data-selected-site="transport"]'), 'Retained crossing');
            transport();
            row('NATS','stock.new').click();
            get('[data-system-topic="stock.new"]').click();
            const routing = get('[data-routing]').textContent;
            for (const phrase of ['Publisher', 'Independent subscription', 'Exact subject', 'Pattern', 'stock.*',
                'Competing group jobs.fast', 'audit', 'reserve', 'backfill']) require(routing.includes(phrase), 'Missing ' + phrase);
            index();
            get('[data-system-view="structure"]').click();
            require(!row('interface', 'Footnote'), 'Type mention alone does not make a joint');
            get('[data-system-backbone]').click();
            require(body.textContent.includes('Foundation Backbone'), 'Backbone');
            row('Shared function', 'Normalize').click();
            require(body.querySelectorAll('[data-system-point="Uses"]').length === 2, 'Dependent organs');
            get('[data-system-point="Definition"]').click();
            get('[data-system-point="Uses"]').click();
            get('[data-full-anatomy]').click();
            require(!view.querySelector('[data-system-marker]') && get('[data-organ-id]'), 'Restored anatomy');
            transport();
            const checkout = Array.from(body.querySelectorAll('.organism-search-hit'))
                .find(item => item.textContent.includes('checkout') && item.textContent.includes('Organ'));
            checkout.click();
            get('[data-organism-control="open-cutaway"]').click();
            const cell = Array.from(view.querySelectorAll('[data-cell-systems]'))
                .find(item => item.textContent === 'send' && item.dataset.participating?.includes('Transport'));
            require(cell, 'Participating cell in checkout');
            cell.click();
            require(body.textContent.includes('Local type · Preview') && body.textContent.includes('label: Label'), 'Local type and fields');
            get('[data-full-anatomy]').click();
            // Exercise the same keydown handlers as the packaged inspector, without a map hit.
            const media = window.matchMedia;
            window.matchMedia = query => query.includes('prefers-reduced-motion') ?
                { matches: theme === 'dark' } : media.call(window, query);
            try {
                const press = (key, element = document.activeElement) => {
                    element.focus();
                    require(document.activeElement === element, 'Focus ' + key + ' on ' + element.className);
                    element.dispatchEvent(new KeyboardEvent('keydown', { key, bubbles: true, cancelable: true }));
                };
                const activate = (element, name) => {
                    require(element, 'Keyboard target ' + name);
                    press('Enter', element);
                };
                const outline = () => press('o', view.querySelector('[data-organism-control="outline"]'));
                const list = selector => Array.from(body.querySelectorAll(selector));
                const note = () => view.querySelector('.organism-navigation-note');
                const scope = folderScope => window.setOrganismState(root, { ...JSON.parse(json), folderScope });
                outline();
                press('ArrowDown');
                require(document.activeElement.dataset.organId, 'Arrow from group summary to organ');
                const home = list('[data-organ-id]').find(element => element.textContent.includes('checkout'));
                activate(home, 'checkout');
                const homeId = home.dataset.organId;
                const port = get('[data-member-kind="organPort"]');
                activate(port, 'port');
                const portId = port.dataset.memberId;
                require(get('[data-port-id]')?.dataset.portId === portId, 'Organ port selected');
                press('Escape');
                require(document.activeElement.dataset.memberId === portId &&
                    get('[data-organ-id]')?.dataset.organId === homeId, 'Return to the port in its organ');
                press('Escape');
                require(document.activeElement.dataset.organId === homeId, 'Return to outline');
                const aggregate = list('[data-route-count]').find(el => el.dataset.routeCount === '4' && el.textContent.includes('NATS'));
                activate(aggregate, 'aggregate');
                require(list('[data-system-site="transport"]').length === 4, 'Named aggregate members');
                press('Escape');
                activate(get('[data-system-view="transport"]'), 'transport');
                activate(row('HTTP', '/inventory'), 'HTTP');
                activate(row('interface', 'OrderRequest'), 'contract');
                require(get('[data-selected-site="contracts"]'), 'Contract via keyboard');
                press('Escape');
                require(get('[data-selected-site="transport"]') && document.activeElement.textContent.includes('OrderRequest'),
                    'Back to carrier and invoking control');
                activate(get('[data-explore-source]'), 'scenario');
                press('t');
                const firstStep = document.activeElement;
                require(firstStep.dataset.scenarioRow, 'Timeline shortcut');
                press('ArrowDown');
                const step = document.activeElement.dataset.scenarioRow;
                require(step && firstStep.dataset.scenarioRow !== step, 'Next row by keyboard');
                press('Enter');
                require(get('[data-scenario-selected]')?.dataset.scenarioSelected === step &&
                    view.querySelector('.organism-step-direction').textContent.includes('→') &&
                    view.querySelector('[data-scenario-control="play"]').textContent === 'Play', 'Paused direction and selection');
                press('Escape');
                require(document.activeElement.dataset.scenarioRow === step &&
                    firstStep.getAttribute('aria-current') === 'true', 'Back to current timeline');
                press('Enter');
                scope('packages/shared');
                require(!get('[data-scenario-selected]') && !note().hidden && note().textContent.includes('scenario step'),
                    'Filtering the active step does not select another row');
                scope(null);
                require(get('[data-scenario-selected]')?.dataset.scenarioSelected === step, 'Restore the previous timeline occurrence');
                view.querySelector('[data-scenario-control="close"]').click();
                outline();
                activate(list('[data-organ-id]').find(el => el.dataset.organId === homeId), 'home for focus');
                const camera = () => JSON.stringify(window.MVArchitecture.organism.getStats().camera);
                const beforeFocus = camera();
                press('/');
                const field = document.activeElement;
                require(field.classList.contains('organism-search-input'), 'Search shortcut');
                field.value = 'send';
                field.dispatchEvent(new Event('input'));
                press('ArrowDown');
                require(document.activeElement.classList.contains('organism-search-hit'), 'Reach results');
                press('Enter');
                const context = () => get('.organism-focus-homes')?.textContent.includes('checkout') &&
                    get('[data-continuations]')?.textContent.includes('inventory') &&
                    Array.from(view.querySelectorAll('.organism-label[data-organ-id]')).some(el =>
                        !el.hidden && el.dataset.organId === homeId) &&
                    Array.from(view.querySelectorAll('[data-system-marker]')).some(el => el.title.includes('to inventory'));
                require(context(), 'Search keeps the outline and named continuation');
                // Fit is synchronous even in an offscreen WebView without animation frames.
                view.querySelector('[data-organism-control="fit-all"]').click();
                require(camera() !== beforeFocus, 'Camera actually moved during focus');
                const tool = name => view.querySelector('[data-organism-control="' + name + '"]');
                tool('active-mark').click();
                tool('focus-clear').click();
                require(camera() === beforeFocus && get('[data-organ-id]')?.dataset.organId === homeId, 'Search restores camera and selection');
                tool('active-only').click();
                require(context(), 'Active set keeps the outline and continuation');
                view.querySelector('[data-organism-control="fit-all"]').click();
                require(camera() !== beforeFocus, 'Active camera is framed on the subset');
                tool('active-only').click();
                require(camera() === beforeFocus && get('[data-organ-id]')?.dataset.organId === homeId, 'Active restores camera and selection');
                tool('active-clear').click();

                activate(get('[data-member-kind="organPort"]'), 'port before scope');
                const selectedPort = get('[data-port-id]').dataset.portId;
                scope('services');
                require(get('[data-port-id]')?.dataset.portId === selectedPort, 'Filter keeps exact port');
                scope('packages/contracts');
                require(!get('[data-port-id]') && !note().hidden && note().textContent.includes('packages/contracts'),
                    'Unavailable selection is explained');
                scope(null);
                require(note().hidden && get('[data-port-id]')?.dataset.portId === selectedPort, 'Restore port by ID');
                const earlier = JSON.parse(json);
                earlier.model.snapshotId = earlier.currentSnapshotId = 'prior-snapshot';
                earlier.model.sourceKind = 'committed';
                window.setOrganismState(root, earlier);
                require(get('[data-port-id]')?.dataset.portId === selectedPort, 'Retain port on historical snapshot');
                scope('packages/shared');
                require(body.textContent.includes('No recording selected'), 'No recording still allows navigation');
                outline();
                activate(get('[data-system-view="transport"]'), 'empty transport');
                require(body.textContent.includes('No recognized transport'), 'Explain absent transport');
                const partial = JSON.parse(json);
                partial.folderScope = 'packages/shared';
                for (const file of partial.model.files) {
                    file.precision = 'filesOnly';
                    file.isParsed = false;
                }
                partial.model.functions = [];
                window.setOrganismState(root, partial);
                outline();
                const moduleRow = get('[data-module-id]');
                activate(moduleRow.closest('details').querySelector('summary'), 'modules');
                activate(moduleRow, 'module with partial analysis');
                require(body.textContent.includes('File precision'), 'Module gives actual coverage');
                activate(get('.organism-file-name'), 'file with partial analysis');
                require(body.textContent.includes('File precision') && body.textContent.includes('normalize.go'), 'File precision');
                activate(list('button').find(b => b.textContent === 'Open Source ↗'), 'partial source');
                const dense = JSON.parse(json);
                const ports = dense.model.anatomy.sites.ports;
                const request = ports.find(p => p.mechanism === 'HTTP' && p.direction === 'outbound');
                for (let i = 0; i < 75; ++i) ports.push({ ...request, destination: '/sample/' + i });
                window.setOrganismState(root, dense);
                outline();
                activate(get('[data-system-view="transport"]'), 'dense transport');
                activate(get('[data-show-more]'), 'second page');
                const member = document.activeElement.dataset.siteId;
                require(member && list('[data-system-site="transport"]').length > 60, 'Focus on the next page of routes');
                press('Enter');
                require(get('[data-selected-site="transport"]'), 'Open a route beyond the first page');
                press('Escape');
                require(document.activeElement.dataset.siteId === member, 'Return to the same route beyond the first page');
                scope(null);
                outline();
                view.querySelector('.organism-inspector-head-actions button[title*="overview"]').click();
            } finally {
                window.matchMedia = media;
            }
        }
        return "passed";
    } catch (error) {
        return String(error) + " · " + error.stack;
    }
    """
