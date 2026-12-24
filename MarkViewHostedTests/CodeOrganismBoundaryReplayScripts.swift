/// Moves the Encode cell from Orders to Risk and asks for the preview.
let moveCellScript = """
    overview();
    body.querySelector('[data-organ-id="' + orders + '"]').click();
    control('edit').click();
    control('kind').value = 'cell';
    control('kind').dispatchEvent(new Event('change'));
    control('target').value = risk;
    const choice = name => Array.from(body.querySelectorAll('input[data-cell]')).find(el => el.dataset.cell.includes(name));
    must(choice('Inspect') && choice('Encode'), 'Individual cells from one file');
    choice('Encode').click();
    control('preview').click();
    return 'sent';
    """

/// Applies the previewed cell move.
let applyCellScript = """
    must(body.querySelector('.organism-boundary-result').textContent.includes('Encode'), 'Named cell preview');
    control('apply').click();
    return 'apply';
    """

/// Checks that only the moved cell changed its home.
let movedCellScript = """
    const names = id => {
        overview();
        body.querySelector('[data-organ-id="' + id + '"]').click();
        return Array.from(body.querySelectorAll('[data-member-kind="atlasCell"]')).map(el => el.textContent).join(' ');
    };
    const left = names(orders), right = names(risk);
    must(left.includes('Inspect') && !left.includes('Encode') && right.includes('Encode') &&
        !right.includes('Inspect'), 'A single cell changes home');
    return 'moved';
    """

/// Replays a recorded run in both themes: boundaries, payload fields, gaps, errors, waits and retries.
let replayScript = """
    const row = op => view.querySelector('[data-scenario-row][data-operation="' + op + '"]');
    const current = () => body.querySelector('[data-scenario-selected]');
    const field = key => body.querySelector('[data-payload-field="' + key + '"]');
    const modern = st.activeRecording.recordingId === 'modern';
    for (const theme of ['light','dark']) {
        document.documentElement.dataset.theme = theme;
        const child = Array.from(view.querySelectorAll('.organism-span-bar')).find(b => b.textContent.includes('Encode'));
        must(child?.textContent.includes(modern ? 'Crossing · Orders (Project-defined) → risk (Project-defined)' :
            'Internal · Orders (Project-defined)'), 'Wrong timeline boundary');
        child.click();
        const map = view.querySelector('.organism-call-boundary');
        must(!map.hidden && map.textContent === child.dataset.boundaryLabel, 'Wrong map boundary');
        must(body.textContent.includes(map.textContent), 'Different selection boundary');
        const selected = view.querySelector('[data-scenario-row][aria-current="true"]');
        must(selected.textContent.includes(map.textContent) && current().textContent.includes('10 ms → 40 ms'),
            'Wrong common timeline selection');
        Array.from(body.querySelectorAll('button')).find(b => b.textContent === 'Open Snapshot Source').click();
        overview();
        body.querySelector('[data-organ-id="' + orders + '"]').click();
        const sender = Array.from(body.querySelectorAll('[data-member-kind="atlasCell"]')).find(
            el => el.textContent.includes('orders.created'));
        must(sender, 'Sender cell');
        sender.click();
        const picker = view.querySelector('[data-occurrences]');
        const audit = Array.from(picker?.options || []).find(o => o.text.includes('audit'));
        must(audit && picker.options.length >= 2, 'All occurrences of the selected cell');
        picker.value = audit.value;
        picker.dispatchEvent(new Event('change'));
        must(current().textContent.includes('46 ms') && current().textContent.includes('audit'), 'Individual send selection');
        row('Send').click();
        must(current().textContent.includes('45 ms') && current().textContent.includes('No confirmed receive') &&
            !row('Receive') && current().textContent.includes('orders.created'), 'Missing receive invented');
        must(field('id')?.dataset.capture === 'captured' && field('id').textContent.includes('42') &&
            field('id').textContent.includes(modern ? 'Producer annotation' : 'Project mapping'), 'Field binding');
        const metadata = body.querySelector('[data-recorded-metadata]').textContent;
        must(metadata.includes('order.cents') && metadata.includes('1500') && !field('order.cents') &&
            !json.includes('private-body-marker') && !json.includes('credential-marker'), 'Unbound data and privacy');
        if (modern) {
            must(field('body')?.dataset.capture === 'redacted' && field('price')?.dataset.capture === 'unavailable',
                'Missing and redacted values');
            must(field('memo')?.dataset.capture === 'conflict' && field('note')?.dataset.capture === 'conflict',
                'Both claims remain visible');
        }
        view.querySelector('[aria-label="Step to next event"]').click();
        must(current().textContent.includes('audit-1') && current().textContent.includes('46 ms'), 'Next event');
        view.querySelector('[aria-label="Step to previous event"]').click();
        must(field('id') && current().textContent.includes('45 ms'), 'Back to captured ID');
        view.querySelectorAll('[data-message-event]')[1].click();
        must(current().textContent.includes('46 ms') && current().textContent.includes('audit-1') &&
            current().textContent.includes('Unavailable · metadata only') && !field('id'), 'Metadata-only tick');
        view.querySelector('.organism-gap-bar').click();
        must(current().textContent.includes('Unobserved interval') && !body.querySelector('[data-explore-source]'),
            'Gap must not invent source');
        row('Error').click();
        must(current().textContent.includes('Observed · no unique source') &&
            current().textContent.includes('50 ms → 54 ms') && current().textContent.includes('0003'), 'Unmapped error');
        row('Wait').click();
        must(current().textContent.includes('54 ms → 62 ms') && current().textContent.includes('retry_backoff'), 'Wait');
        row('Retry').click();
        must(current().textContent.includes('62 ms → 76 ms') && current().textContent.includes('0003') &&
            current().textContent.includes('0005') && row('Retry').textContent.includes('Attempt 2'), 'Retry');
    }
    return 'ok';
    """

/// Checks that exploring from source leaves no recorded evidence behind.
let exploredSourceScript = """
    must(view.querySelector('.organism-scenario-title').textContent.includes('Explore from source'),
        'Mode switch to source');
    must(!view.querySelector('[data-message-event]') && !body.querySelector('[data-payload-field]') &&
        !view.querySelector('.organism-scenario').textContent.includes('Observation gap'), 'Recorded evidence leaked');
    view.querySelector('[data-scenario-control="close"]').click();
    return 'source';
    """

/// Compares two recorded runs occurrence by occurrence in both themes.
let comparedRunsScript = """
    const button = text => Array.from(body.querySelectorAll('button')).find(b => b.textContent.includes(text));
    const occurrence = () => view.querySelector('[data-scenario-row][aria-current="true"]');
    const current = () => body.querySelector('[data-scenario-selected]');
    const side = s => body.querySelector('[data-comparison-side="' + s + '"]');
    const field = (s, key) => side(s)?.querySelector('[data-payload-field="' + key + '"]');
    for (const theme of ['light','dark']) {
        document.documentElement.dataset.theme = theme;
        window.MVArchitecture.organism.setTheme();
        const lane = s => view.querySelector('.organism-lane.is-run-' + s);
        for (const s of ['b', 'a']) {
            const bar = Array.from(lane(s).querySelectorAll('.organism-span-bar')).find(b => b.textContent.includes('Encode'));
            bar.click();
            const boundary = bar.dataset.boundaryLabel;
            must(boundary.startsWith(s === 'b' ? 'Crossing · Orders' : 'Internal · Orders') &&
                occurrence().textContent.includes(boundary) &&
                view.querySelector('.organism-call-boundary').textContent === boundary,
                'Run-specific boundary in the track, timeline and map');
        }
        must(lane('a').textContent.includes('Run A: orders') && lane('b').textContent.includes('Run B: modern') &&
            getComputedStyle(lane('a').querySelector('.organism-span-bar')).borderTopStyle === 'solid' &&
            getComputedStyle(lane('b').querySelector('.organism-span-bar')).borderTopStyle === 'dashed', 'Text and patterns');
        view.querySelector('[title="Jump to first supported divergence"]').click();
        must(body.textContent.includes('statusMismatch') && body.textContent.includes('0 ms'), 'First observed divergence');
        button('Inspect Run A Span').click();
        must(current().textContent.includes('submit') && occurrence().textContent.includes('submit'), 'Run A sequence');
        lane('a').querySelector('[data-message-event]').click();
        must(side('A').textContent.includes('45 ms') && side('B').textContent.includes('45 ms') &&
            side('A').textContent.includes('ok') && side('B').textContent.includes('unset') &&
            side('A').textContent.includes('no confirmed receive') && side('B').textContent.includes('no confirmed receive'),
            'Independent statuses and recording starts');
        must(field('A','id').dataset.payloadComparison === 'unchanged' && field('A','id').textContent.includes('Project mapping') &&
            field('B','id').textContent.includes('Producer annotation') && field('B','id').textContent.includes('42'), 'Two bindings');
        must(field('A','version').dataset.payloadComparison === 'changed' && field('A','version').textContent.includes('v1') &&
            field('B','version').textContent.includes('v2'), 'Actual changed field');
        must(['body', 'price', 'memo', 'note'].every(name => field('A', name).dataset.payloadComparison === 'unavailable' &&
            field('B', name).dataset.payloadComparison === 'unavailable') &&
            field('B','memo').dataset.capture === 'conflict' && field('B','body').dataset.capture === 'redacted', 'Inconclusive evidence');
        must(side('A').querySelector('[data-recorded-metadata]').textContent.includes('order.cents') &&
            side('B').querySelector('[data-recorded-metadata]').textContent.includes('order.cents') &&
            !json.includes('private-body-marker') && !json.includes('credential-marker'), 'Metadata and privacy');
        side('B').querySelector('button').click();
        must(view.querySelector('.organism-scenario-title').textContent.includes('modern') &&
            occurrence().dataset.operation === 'Send' && button('Open Snapshot Source'), 'Run B occurrence and mapped participant');
        side('A').querySelector('button').click();
        must(view.querySelector('.organism-scenario-title').textContent.includes('orders') &&
            occurrence().dataset.operation === 'Send' && button('Open Snapshot Source'), 'Return to Run A participant');
        lane('b').querySelectorAll('[data-message-event]')[1].click();
        must(side('A').textContent.includes('Unavailable · metadata only') && side('B').textContent.includes('Unavailable · metadata only') &&
            !body.querySelector('[data-payload-comparison="changed"]'), 'Empty paired crossing');
        view.querySelector('[data-unpaired-occurrences]').click();
        must(body.textContent.includes('Missing step key or attempt') && body.textContent.includes('Retry once more · attempt 3') &&
            body.textContent.includes('76 ms · 3 ms duration · error'), 'Unpaired coverage, retry interval and status');
        button('Retry once more').click();
        must(current().textContent.includes('76 ms → 79 ms') && occurrence().textContent.includes('Retry once more'),
            'Retry in its own sequence');
        must(view.querySelector('[data-organism-control="compare-revision-select"]'), 'Separate structural comparison');
    }
    return 'compared';
    """
