import Foundation
import MarkViewCore
import WebKit
import XCTest
@testable import MarkView

/// What the timeline check needs from the execution run before it.
struct OrganismTimelineInput {
    let store: CodeOrganismStore
    let repo: URL
    let commit: String
    let recorded: String
}

extension EditorHostTests {
    @MainActor
    func checkScenarioTimeline(web: WKWebView, bridge: ArchitectureBridgeRecorder, input: OrganismTimelineInput) async throws {
        let store = input.store, repo = input.repo, commit = input.commit, recorded = input.recorded
        let path = "services/pricing/quote.ts"
        try await Task.detached {
            let file = repo.appendingPathComponent(path)
            let source = try String(contentsOf: file, encoding: .utf8)
            try ("// Working copy\n\n" + source).write(to: file, atomically: true, encoding: .utf8)
        }.value
        await store.build(mode: "live", gitRevision: nil, root: repo)?.value
        XCTAssertNil(store.state.error)
        let live = try organismStateJSON(store.editorState)
        let liveId = store.state.currentSnapshotId
        let before = bridge.messages.count
        let result = try await organismScriptResult(web, organismTimelineScript,
                                                    arguments: ["root": repo.path, "live": live, "commit": commit, "recorded": recorded], missing: "No result")
        XCTAssertEqual(result, "passed")
        let commitId = (try JSONSerialization.jsonObject(with: Data(commit.utf8)) as? [String: Any])?["currentSnapshotId"] as? String
        checkTimelineSources(organismSourceOpens(bridge, after: before), path: path, snapshots: (liveId, commitId))
    }

    private func checkTimelineSources(_ opens: [[String: Any]], path: String, snapshots: (live: String?, commit: String?)) {
        let liveId = snapshots.live, commitId = snapshots.commit
        XCTAssertEqual(opens.count, 4)
        for (i, message) in opens.enumerated() {
            XCTAssertEqual(message["path"] as? String, path)
            XCTAssertEqual(message["line"] as? Int, i.isMultiple(of: 2) ? 12 : 10)
            XCTAssertEqual(message["snapshotId"] as? String, i.isMultiple(of: 2) ? liveId : commitId)
        }
    }
}

/// Steps through source, live, simulated and recorded scenario timelines in both themes.
private let organismTimelineScript = """
    try {
        const require = (ok, label) => { if (!ok) throw new Error(label); };
        const view = document.getElementById('arch-organism');
        const body = view.querySelector('.organism-inspector-body');
        const at = sel => view.querySelector(sel);
        const control = id => at('[data-scenario-control="' + id + '"]');
        const rows = (kind = '') => Array.from(view.querySelectorAll('[data-scenario-row]' +
            (kind ? '[data-operation="' + kind + '"]' : '')));
        const row = (kind, label) => rows(kind).find(el => el.textContent.includes(label));
        const active = () => at('[data-scenario-row][aria-current="true"]');
        const selected = () => body.querySelector('[data-scenario-selected]');
        const payload = {root, snapshot: {views: [{id: 'modules', nodes: [{id: 'm:', kind: 'root', name: 'Execution'}],
            edges: []}], coverage: {}, metrics: {}, deploymentHints: [], scannedAt: new Date().toISOString()}};
        const choose = layer => {
            at('[data-organism-control="system-index"]').click();
            body.querySelector('[data-system-view="' + layer + '"]').click();
        };
        const open = (kind, label) => Array.from(body.querySelectorAll('[data-system-site][data-mechanism="' + kind + '"]'))
            .find(el => el.textContent.includes(label)).click();
        const model = JSON.parse(commit).model;
        const engine = window.MVOrganism;
        const idx = engine.indexModel(model);
        const index = engine.systemIndex(model, idx);
        const simulate = name => {
            const fnId = model.functions.find(fn => fn.name === name).id;
            const plan = engine.simulationPlan(model, idx, index, {fnId, label: name});
            return plan.run(plan.defaults).rows;
        };
        const effects = name => simulate(name).map(r => r.mechanism).filter(Boolean).join();
        require(effects('refresh') === 'Database,Database,Cache,File', 'Two independent reads and modeled local writes');
        require(effects('store') === 'Database,Database,Database', 'Modeled BEGIN, INSERT and COMMIT');
        require(effects('refreshQuote') === 'CLI,Process,Stream', 'Modeled arguments, launch and stream');
        require(effects('reload') === 'File', 'Modeled file read');
        for (const theme of ['light', 'dark']) {
            document.documentElement.dataset.theme = theme;
            window.MVArchitecture.organism.setTheme();
            window.setOrganismState(root, JSON.parse(live));
            choose('exchange');
            open('HTTP', 'In · POST /price');
            body.querySelector('[data-explore-source]').click();
            require(at('.organism-scenario-title').textContent.includes('Live local code'), 'Live source path');
            const decision = row('Decision', 'validatePayload');
            decision.click();
            const id = decision.dataset.scenarioRow;
            require(selected()?.dataset.scenarioSelected === id, 'Decision remains selected');
            const causes = selected().querySelector('[data-scenario-direction="causes"]');
            const effects = selected().querySelector('[data-scenario-direction="consequences"]');
            require(causes.querySelectorAll('button').length === 1 && effects.querySelectorAll('button').length === 2,
                'Independent causes and alternatives');
            selected().querySelector('[data-atlas-source$=":12"]').click();
            window.leaveArchitectureView();
            window.showArchitecture(payload);
            const guard = at('[data-system-marker="protection"].is-current');
            require(selected()?.dataset.scenarioSelected === id && guard?.textContent.includes('validatePayload'),
                'Return from source preserves the occurrence and map marker');
            selected().querySelector('[data-scenario-direction="consequences"] button').click();
            require(selected().textContent.includes('True') && active().closest('[data-scenario-lane]') !== decision.closest('[data-scenario-lane]'),
                'True alternative has its own lane');
            selected().querySelector('[data-scenario-direction="consequences"] button').click();
            require(selected().textContent.includes('HTTP 400'), 'Terminal boundary result');
            selected().querySelector('[data-scenario-direction="causes"] button').click();
            selected().querySelector('[data-scenario-direction="causes"] button').click();
            require(active().dataset.scenarioRow === id, 'Return to the decision');
            selected().querySelector('[data-scenario-direction="consequences"] button:last-child').click();
            require(selected().textContent.includes('False'), 'False alternative');
            control('previous').click();
            control('next').click();
            require(active().textContent.includes('False'), 'Occurrence-based navigation');
            control('play').click();
            require(control('play').textContent === 'Pause', 'Play');
            control('play').click();
            require(control('play').textContent === 'Play', 'Pause');
            decision.click();
            window.setOrganismState(root, JSON.parse(commit));
            require(active()?.textContent.includes('validatePayload') && !at('.organism-scenario-title').textContent.includes('Live local code'),
                'Selected route rebound to commit');
            selected().querySelector('[data-atlas-source$=":10"]').click();
            control('close').click();

            choose('exchange');
            open('HTTP', 'In · POST /price');
            body.querySelector('[data-explore-source]').click();
            control('simulate').click();
            const dialog = () => at('.organism-simulation[open]');
            const args = () => dialog().querySelector('[data-simulation-field="input"]');
            const edit = (el, value, action = 'input') => {
                el.value = value;
                el.dispatchEvent(new Event(action));
            };
            const outcome = label => dialog().querySelector('[data-simulation-choice*="' + label + '"]');
            const run = () => dialog().querySelector('[data-simulation-run]');
            edit(args(), '{"input":{"sku":1}}');
            require(run().disabled && dialog().textContent.includes('input.sku'), 'Field-specific error');
            edit(args(), '{"input":{"sku":"A"}}');
            for (const test of ['validatePayload', 'authenticate', 'authorize']) edit(outcome(test), 'False', 'change');
            const payloadField = () => outcome('quotes.example').closest('.organism-simulation-choice').querySelector('textarea');
            const quoteField = payloadField();
            edit(quoteField, '{"price":false}');
            require(run().disabled && dialog().textContent.includes('Quote.price'), 'Invalid response field');
            edit(quoteField, '{"price":19}');
            require(payloadField() === quoteField && !run().disabled, 'Editing a response keeps the active field');
            run().click();
            require(!dialog() && row('Receive', 'HTTP 200') && !rows('Error').length, 'Modeled quote');
            row('Boundary exit', 'Encode JSON').click();
            require(selected().textContent.includes('"price":19'), 'Quote sent to caller');
            control('simulate').click();
            require(args().value.includes('"A"') && payloadField().value.includes('19'), 'Edit preserves earlier inputs');
            edit(outcome('quotes.example'), 'Timeout', 'change');
            run().click();
            require(row('Error', 'Timeout') && rows('Send').length === 1 && !rows('Boundary exit').length &&
                !rows('Receive').length, 'Timeout drops the old continuation without a retry');
            control('simulate').click();
            edit(outcome('validatePayload'), 'True', 'change');
            run().click();
            row('Boundary exit', 'Send status').click();
            require(!rows('Send').length && selected().textContent.includes('400'), 'Rejected input does not call pricing');
            control('explore').click();
            require(rows('Alternative').length && !rows('Error').length, 'Source exploration has no fixture outcomes');
            control('close').click();

            choose('protection');
            open('Authentication', 'authenticate');
            body.querySelector('[data-explore-source]').click();
            require(active().textContent.includes('Decision') && active().textContent.includes('authenticate'),
                'An internal operation opens its own decision');
            control('close').click();

            choose('control');
            open('Registration', '/check');
            body.querySelector('[data-explore-source]').click();
            require(row('Join', 'Successful fulfillment') && row('Call', 'quote') && row('Call', 'reserve'), 'Parallel call lanes');
            require(row('Call', 'quote').closest('[data-scenario-lane]') !== row('Call', 'reserve').closest('[data-scenario-lane]'), 'Independent lanes');
            row('Call', 'quote').click();
            selected().querySelector('[data-collapse-call]').click();
            require(!row('Entry', 'quote'), 'Collapsed internal call');
            selected().querySelector('[data-collapse-call]').click();
            require(row('Entry', 'quote'), 'Expanded internal call');
            control('close').click();

            choose('control');
            open('Public method', 'Run');
            body.querySelector('[data-explore-source]').click();
            row('Dispatch', 'worker.Apply').click();
            const candidates = selected().querySelector('[data-scenario-direction="consequences"]').textContent;
            require(candidates.includes('Local.Apply') && candidates.includes('Remote.Apply') &&
                candidates.includes('unresolved') && !candidates.includes('Unrelated'), 'Dynamic dispatch evidence');
            control('close').click();
            window.setOrganismState(root, JSON.parse(recorded));
            require(at('.organism-scenario-title').textContent.includes('Recorded run'), 'Recorded occurrence adapter');
            const repeats = rows('Span').filter(el => el.textContent.includes('SELECT'));
            require(repeats.length === 3 && new Set(repeats.map(el => el.dataset.scenarioRow)).size === 3, 'Recorded repeats');
            repeats[2].click();
            require(selected().dataset.scenarioSelected.endsWith('0005') && at('.organism-inspector-body').textContent.includes('Timing'),
                'Occurrence selection uses the recorded span');
        }
        return 'passed';
    } catch (error) { return String(error) + ' · ' + error.stack; }
    """
