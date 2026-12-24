/// The page scripts that drive the shipping editor and report what it shows.
enum PRImpactPageScripts {
    static let processExplorerLinking = """
    const scenario = {
        id: 'wf-checkout',
        originalID: 'wf-checkout',
        createdAt: '2026-12-07T00:00:00Z',
        signatures: {},
        sourceHashes: {},
        graph: {
            version: 1,
            title: 'User Checkout',
            question: 'How does checkout work?',
            takeaway: 'Checkout steps',
            omitted: '',
            nodes: [
                { id: 'step-validate', parent: null, kind: 'entry', title: 'Validate order', symbol: 'Checkout.validate',
                  explanation: 'Validates amount', input: 'amount', output: 'ok',
                  sources: [{ path: 'Sources/Checkout.swift', line: 10, endLine: 15, note: 'Validation' }] },
                { id: 'step-charge', parent: null, kind: 'exit', title: 'Charge card', symbol: 'Checkout.charge',
                  explanation: 'Charges card', input: 'ok', output: 'receipt',
                  sources: [{ path: 'Sources/Checkout.swift', line: 20, endLine: 25, note: 'Charge' }] }
            ],
            edges: [
                { id: 'e1', from: 'step-validate', to: 'step-charge', kind: 'next', label: 'Proceed',
                  sources: [{ path: 'Sources/Checkout.swift', line: 15, endLine: 16, note: 'Next' }] }
            ]
        }
    };
    const basePayload = {
        root: '/tmp/wf-web',
        busy: false,
        prSources: [],
        filters: [],
        describing: [],
        outlining: [],
        searchSummaries: {},
        searchAnswers: {},
        understandingAnswers: {},
        edgeNotes: {},
        codeSequenceDiagrams: [],
        codeSequenceInfo: [],
        automaticState: { state: 'idle', detail: '' },
        automaticAnalysis: false,
        processLanguages: { document: 'Source language' },
        qaScenarios: [
            { id: 'qa-happy', title: 'Checkout Happy Path' },
            { id: 'qa-retry', title: 'Checkout Retry Recovery' }
        ],
        qaLinks: [],
        snapshot: {
            scannedAt: '2026-12-07T00:00:00Z',
            views: [{ id: 'modules', nodes: [
                { id: 'm:', kind: 'root', name: 'Repo' },
                { id: 'm:Sources/Checkout.swift', parent: 'm:', kind: 'file', name: 'Checkout.swift', path: 'Sources/Checkout.swift', language: 'swift' }
            ], edges: [] }],
            coverage: {},
            deploymentHints: [],
            processGraphs: [scenario],
            processCatalogs: []
        }
    };
    window.showArchitecture(basePayload);
    document.querySelector('[data-arch-view="process"]').click();
    window.setProcessState('/tmp/wf-web', {
        levels: { 'wf-checkout|': { nodes: scenario.graph.nodes, edges: scenario.graph.edges, boundary: [] } },
        snippets: {},
        errors: {}
    });
    const statusEl = document.querySelector('.process-qa-status');
    const selectEl = document.querySelector('.process-qa-select');
    const removeBtn = document.querySelector('.process-qa-remove');
    const openBtn = document.querySelector('.process-qa-open');
    const initial = { state: statusEl.dataset.qaState, text: statusEl.textContent, removeHidden: removeBtn.hidden, openHidden: openBtn.hidden };

    // Create link by selecting qa-happy
    selectEl.value = 'qa-happy';
    selectEl.dispatchEvent(new Event('change'));
    window.setProcessState('/tmp/wf-web', {
        levels: { 'wf-checkout|': { nodes: scenario.graph.nodes, edges: scenario.graph.edges, boundary: [] } },
        snippets: {},
        errors: {},
        qaScenarios: basePayload.qaScenarios,
        qaLinks: [{ workflowID: 'wf-checkout', stepID: 'step-validate', scenarioID: 'qa-happy', scenarioTitle: 'Checkout Happy Path' }]
    });
    const afterLink = { state: statusEl.dataset.qaState, text: statusEl.textContent, removeHidden: removeBtn.hidden, openHidden: openBtn.hidden };
    openBtn.click();

    // Replace link by selecting qa-retry
    selectEl.value = 'qa-retry';
    selectEl.dispatchEvent(new Event('change'));

    // Remove link by clicking Remove link
    removeBtn.click();

    // Deleted QA scenario state in Process Explorer
    window.setProcessState('/tmp/wf-web', {
        levels: { 'wf-checkout|': { nodes: scenario.graph.nodes, edges: scenario.graph.edges, boundary: [] } },
        snippets: {},
        errors: {},
        qaScenarios: [{ id: 'qa-happy', title: 'Checkout Happy Path' }],
        qaLinks: [{ workflowID: 'wf-checkout', stepID: 'step-validate', scenarioID: 'qa-gone', scenarioTitle: 'Removed Scenario' }]
    });
    const deletedState = { state: statusEl.dataset.qaState, text: statusEl.textContent, removeHidden: removeBtn.hidden, openHidden: openBtn.hidden };
    return JSON.stringify({ initial, afterLink, deletedState });
    """

    static let prWorkflowImpact = """
    const makePRPayload = function(workflowImpact) {
        return {
            mode: 'pr',
            root: '/tmp/wf-web',
            busy: false,
            prSources: [{ id: 'local', title: 'All local changes' }],
            filters: [],
            describing: [],
            outlining: [],
            searchSummaries: {},
            searchAnswers: {},
            understandingAnswers: {},
            edgeNotes: {},
            codeSequenceDiagrams: [],
            codeSequenceInfo: [],
            automaticState: { state: 'idle', detail: '' },
            automaticAnalysis: false,
            processLanguages: { document: 'Source language' },
            qaScenarios: [{ id: 'qa-happy', title: 'Checkout Happy Path' }],
            qaLinks: [],
            pr: {
                source: { id: 'local', title: 'All local changes' },
                files: [
                    { path: 'Sources/Checkout.swift', additions: 1, deletions: 1, ranges: [[12, 12]] },
                    { path: 'Sources/Tax.swift', additions: 1, deletions: 1, ranges: [[5, 5]] }
                ],
                reviewed: false,
                dependencies: [],
                chat: [],
                workflowImpact: workflowImpact
            },
            snapshot: {
                scannedAt: '2026-12-07T00:00:00Z',
                views: [{ id: 'modules', nodes: [
                    { id: 'm:', kind: 'root', name: 'Repo' },
                    { id: 'm:Sources/Checkout.swift', parent: 'm:', kind: 'file', name: 'Checkout.swift', path: 'Sources/Checkout.swift', language: 'swift' },
                    { id: 'm:Sources/Tax.swift', parent: 'm:', kind: 'file', name: 'Tax.swift', path: 'Sources/Tax.swift', language: 'swift' }
                ], edges: [] }],
                coverage: {},
                deploymentHints: []
            }
        };
    };

    // 1. Mixed hits + incomplete coverage + all 3 QA states
    window.showArchitecture(makePRPayload({
        coverageComplete: false,
        evaluatedWorkflowCount: 2,
        directHits: [
            {
                id: 'd1', kind: 'direct', workflowID: 'wf-checkout', workflowTitle: 'User Checkout',
                stepID: 'step-validate', stepTitle: 'Validate order', stepSymbol: 'Checkout.validate',
                citedPath: 'Sources/Checkout.swift', citedLine: 10, citedEndLine: 15,
                verification: 'mappedBase', isStale: true,
                evidenceNote: 'Stale source evidence: reliably mapped across line movement.',
                diff: { path: 'Sources/Checkout.swift', line: 12, endLine: 12, baseLine: 12, baseEndLine: 12, hunkHeader: '@@ -10,5 +10,5 @@', deleted: false },
                chain: [],
                qaScenario: { state: 'linked', scenarioID: 'qa-happy', scenarioTitle: 'Checkout Happy Path' }
            },
            {
                id: 'd2', kind: 'direct', workflowID: 'wf-checkout', workflowTitle: 'User Checkout',
                stepID: 'step-charge', stepTitle: 'Charge card', stepSymbol: 'Checkout.charge',
                citedPath: 'Sources/Checkout.swift', citedLine: 20, citedEndLine: 25,
                verification: 'verifiedBase', isStale: false,
                diff: { path: 'Sources/Checkout.swift', line: 22, endLine: 22, deleted: false },
                chain: [],
                qaScenario: { state: 'noLink' }
            }
        ],
        indirectHits: [
            {
                id: 'i1', kind: 'indirect', workflowID: 'wf-checkout', workflowTitle: 'User Checkout',
                stepID: 'step-submit', stepTitle: 'Submit order', stepSymbol: 'Checkout.submit',
                citedPath: 'Sources/Checkout.swift', citedLine: 4, citedEndLine: 8,
                verification: 'verifiedBoth', isStale: false,
                diff: { path: 'Sources/Tax.swift', line: 5, endLine: 5, baseLine: 5, baseEndLine: 5, hunkHeader: '@@ -3,5 +3,5 @@', deleted: false },
                chain: [
                    { fromSymbol: 'Checkout.submit', fromPath: 'Sources/Checkout.swift', fromLine: 6, toSymbol: 'Pricing.total', toPath: 'Sources/Pricing.swift', toLine: 10, kind: 'call', expression: 'Pricing.total(...)' },
                    { fromSymbol: 'Pricing.total', fromPath: 'Sources/Pricing.swift', fromLine: 12, toSymbol: 'Tax.compute', toPath: 'Sources/Tax.swift', toLine: 4, kind: 'call', expression: 'Tax.compute(...)' }
                ],
                qaScenario: { state: 'deleted', scenarioID: 'qa-old', scenarioTitle: 'Removed Tax QA' }
            }
        ],
        incompleteWorkflows: [
            {
                workflowID: 'wf-stale', workflowTitle: 'Stale Billing',
                gaps: [{ stepID: 's1', stepTitle: 'Bill', path: 'Sources/Billing.swift', line: 1, endLine: 10, reason: 'Unverified source hash.' }]
            }
        ],
        staleEvidence: [
            { workflowID: 'wf-checkout', workflowTitle: 'User Checkout', stepID: 'step-validate', stepTitle: 'Validate order',
              path: 'Sources/Checkout.swift', line: 10, endLine: 15, verification: 'mappedBase', reason: 'Mapped across line movement.' }
        ],
        emptyStateMessage: null
    }));

    const section = document.querySelector('[data-wf-impact="true"]');
    const mixed = {
        directCount: section.querySelectorAll('[data-wf-group="direct"] [data-wf-hit-kind="direct"]').length,
        indirectCount: section.querySelectorAll('[data-wf-group="indirect"] [data-wf-hit-kind="indirect"]').length,
        chainLinks: section.querySelectorAll('[data-wf-chain-link="true"]').length,
        staleBadges: section.querySelectorAll('[data-wf-stale-hit="true"]').length,
        incompletePresent: !!section.querySelector('[data-wf-coverage="incomplete"]'),
        qaStates: Array.from(section.querySelectorAll('[data-qa-state]')).map(el => el.dataset.qaState),
        hasEmptyText: section.textContent.includes('No affected workflows found')
    };
    section.querySelector('[data-wf-group="direct"] [data-wf-action="open-diff"]').click();
    section.querySelector('[data-wf-group="direct"] [data-wf-action="open-qa"]').click();

    // 2. Incomplete coverage with zero hits MUST NOT show "No affected workflows found"
    window.showArchitecture(makePRPayload({
        coverageComplete: false,
        evaluatedWorkflowCount: 1,
        directHits: [],
        indirectHits: [],
        incompleteWorkflows: [
            { workflowID: 'wf-stale', workflowTitle: 'Stale Billing',
              gaps: [{ path: 'Sources/Billing.swift', line: 1, endLine: 10, reason: 'Unverified.' }] }
        ],
        staleEvidence: [],
        emptyStateMessage: null
    }));
    const incompleteEmpty = {
        incompletePresent: !!document.querySelector('[data-wf-coverage="incomplete"]'),
        hasEmptyText: document.querySelector('[data-wf-impact="true"]').textContent.includes('No affected workflows found')
    };

    // 3. Complete coverage with zero hits MUST show "No affected workflows found"
    window.showArchitecture(makePRPayload({
        coverageComplete: true,
        evaluatedWorkflowCount: 1,
        directHits: [],
        indirectHits: [],
        incompleteWorkflows: [],
        staleEvidence: [],
        emptyStateMessage: 'No affected workflows found'
    }));
    const completeEmpty = {
        hasEmptyEl: !!document.querySelector('[data-wf-empty="complete"]'),
        emptyText: (document.querySelector('[data-wf-empty="complete"]') || {}).textContent || ''
    };
    return JSON.stringify({ mixed, incompleteEmpty, completeEmpty });
    """
}
