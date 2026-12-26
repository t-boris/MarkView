const get = id => document.getElementById(id);
const reports = [
  ['142', 'Preview clips the footer', 'fixed', 'history'],
  ['141', 'Status menu opens offscreen', 'fixed'],
  ['140', 'Preview scroll position resets', 'fixed'],
  ['139', 'Preview loses the active tab', 'open'],
  ['138', 'Sync stalls on a renamed issue', 'fixing'],
  ['137', 'Preview keyboard focus gets stuck', 'fixed'],
  ['136', 'Editor loses the caret on reload', 'open'],
  ['135', 'Broken link warning repeats', 'closed'],
  ['134', 'Preview pane width resets', 'fixed', 'stale'],
  ['133', 'Filter field keeps old text', 'open'],
  ['134', 'Exporter writes an empty file', 'fixed', 'failed'],
  ['131', 'Preview shows a blank diagram', 'fixed']
].map(([id, title, initial, example]) => ({
  id: 'BUG-' + id, title, initial, status: initial, example,
  file: 'BUG-' + id + '-' + title.toLowerCase().replaceAll(' ', '-') + '.md'
}));
const nine = [0, 1, 2, 4, 5, 7, 8, 10, 11];
const labels = {open: 'Open', fixing: 'Fixing', fixed: 'Fixed', closed: 'Closed'};
const selected = new Set();
let fixedOnly = false;
let newestFirst = true;
let focusAfterResult = false;

function visible() {
  const query = get('query').value.trim().toLowerCase();
  const matches = reports.filter(report =>
    (!fixedOnly || report.status === 'fixed') &&
    (report.id + ' ' + report.title).toLowerCase().includes(query));
  return newestFirst ? matches : matches.reverse();
}

function render({prune = false} = {}) {
  const rows = visible();
  if (prune) {
    for (const report of selected) {
      if (!rows.includes(report)) selected.delete(report);
    }
  }
  get('rows').innerHTML = rows.map(report => {
    const checked = selected.has(report);
    const inBasket = report === reports[3];
    return `<div class="bug ${checked ? 'marked' : ''}" title="${report.file}">
      <input type="checkbox" data-file="${report.file}" aria-label="Select ${report.id} ${report.title}" ${checked ? 'checked' : ''}>
      <svg class="icon bug-icon" aria-hidden="true"><use href="#bug"/></svg>
      <code>${report.id}</code><span class="bug-title ${report.status === 'open' ? '' : 'dim'}">${report.title}</span>
      <span class="badge ${report.status}">${report.status}</span>
      <span class="basket-icon ${inBasket ? 'in-basket' : ''}" aria-hidden="true">${report.status === 'open' || inBasket ? '<svg class="icon"><use href="#basket"/></svg>' : ''}</span>
    </div>`;
  }).join('');
  const filtering = fixedOnly || get('query').value.trim() !== '';
  get('features').hidden = filtering;
  get('bugs').hidden = filtering && rows.length === 0;
  get('empty').hidden = !get('bugs').hidden;
  get('count').textContent = rows.length;
  get('selected').textContent = selected.size + ' selected';
  get('select-all').disabled = !rows.length || selected.size === rows.length;
  get('clear').disabled = get('change').disabled = !selected.size;
  get('filter').setAttribute('aria-pressed', fixedOnly);
  get('filter-note').hidden = !fixedOnly;
  get('sort').title = newestFirst ? 'Sort: newest first' : 'Sort: oldest first';
  get('sort').setAttribute('aria-label', get('sort').title);
  get('sort').setAttribute('aria-pressed', !newestFirst);
  if (!selected.size) closePicker();
}

function closePicker() {
  get('picker').hidden = true;
  get('change').setAttribute('aria-expanded', 'false');
}

function openPicker() {
  get('picker').hidden = false;
  get('change').setAttribute('aria-expanded', 'true');
  get('target').value = '';
  get('shared-reason').value = '';
  get('apply').disabled = true;
  get('target').focus();
}

function outcome(report, target, reason) {
  const {status, example} = report;
  if (status === target) return {kind: 'same'};
  const cancellation = target === 'closed' && (status === 'open' || status === 'fixing');
  const reopening = target === 'open' && (status === 'fixed' || status === 'closed');
  if ((cancellation || reopening) && !reason.trim()) {
    const action = cancellation ? 'cancel this report' : 'reopen this report';
    return {kind: 'blocked', detail: reason ? 'Enter a reason with text to ' + action + '.' : 'A reason is required to ' + action + '.'};
  }
  if (target === 'fixing' && status === 'open') return {kind: 'blocked', detail: 'Start evidence is missing.'};
  if (target === 'fixed' && (status === 'open' || status === 'fixing')) return {kind: 'blocked', detail: 'Delivery evidence is missing.'};
  const allowed = cancellation || reopening ||
    (status === 'fixed' && target === 'closed') || (status === 'fixing' && target === 'open');
  if (!allowed) return {kind: 'blocked', detail: 'This transition is unavailable in the report’s workflow.'};
  if (example === 'stale') return {kind: 'stale', detail: 'The report changed during the batch.'};
  if (example === 'failed') return {kind: 'failed', detail: 'Could not write the report file.'};
  return {kind: 'changed', pending: example === 'history'};
}

function listItem(report, kind, detail = '') {
  return `<li><div class="report-line"><code>${report.id}</code> <strong>${report.title}</strong>
    ${kind ? '<span class="reason ' + kind + '">' + kind + '</span>' : ''}</div>
    ${detail ? '<p>' + detail + '</p>' : ''}<small>${report.file}</small></li>`;
}

function apply(target, reason) {
  if (!target || !selected.size) return;
  let changed = 0;
  let same = 0;
  const pending = [];
  const exceptions = [];
  for (const report of selected) {
    const result = outcome(report, target, reason);
    if (result.kind === 'changed') {
      report.status = target;
      changed++;
      if (result.pending) pending.push(report);
    } else if (result.kind === 'same') {
      same++;
    } else {
      exceptions.push(listItem(report, result.kind, result.detail));
    }
  }
  get('to-status').textContent = labels[target];
  get('changed').textContent = changed;
  get('same').textContent = same;
  get('unsuccessful').textContent = exceptions.length;
  get('history').hidden = !pending.length;
  get('history-title').textContent = pending.length + (pending.length === 1 ? ' report has pending history' : ' reports have pending history');
  get('history-list').innerHTML = pending.map(report => listItem(report, '')).join('');
  get('failed-reports').hidden = !exceptions.length;
  get('exceptions').innerHTML = exceptions.join('');
  selected.clear();
  render();
  focusAfterResult = true;
  get('result').showModal();
}

function scene(name) {
  focusAfterResult = false;
  if (get('result').open) get('result').close();
  closePicker();
  for (const report of reports) report.status = report.initial;
  selected.clear();
  fixedOnly = name === 'filtered';
  newestFirst = true;
  get('query').value = name === 'empty' ? 'offline import' : '';
  if (name === 'filtered') {
    for (const report of visible()) selected.add(report);
  } else if (name === 'clean') {
    selected.add(reports[1]);
    selected.add(reports[2]);
  } else if (name !== 'idle' && name !== 'empty') {
    for (const index of nine) selected.add(reports[index]);
  }
  render();
  if (name === 'picker' || name === 'reason') openPicker();
  const exampleReason = 'The sync issue was superseded by the new importer.';
  if (name === 'reason') {
    get('target').value = 'closed';
    get('shared-reason').value = exampleReason;
    get('apply').disabled = false;
  }
  if (name === 'mixed' || name === 'clean') apply('closed', exampleReason);
  if (name === 'missing') apply('closed', '');
  if (name === 'invalid') apply('closed', ' ');
}

get('rows').addEventListener('change', ({target}) => {
  const report = reports.find(item => item.file === target.dataset.file);
  if (!report) return;
  if (target.checked) selected.add(report);
  else selected.delete(report);
  render();
  get('rows').querySelector('[data-file="' + report.file + '"]').focus();
});
get('query').addEventListener('input', () => render({prune: true}));
get('select-all').onclick = () => {
  for (const report of visible()) selected.add(report);
  render();
  get('clear').focus();
};
get('clear').onclick = () => {
  selected.clear();
  render();
  get('select-all').focus();
};
function setFilter(active) {
  fixedOnly = active;
  render({prune: true});
}
get('filter').onclick = () => setFilter(!fixedOnly);
get('clear-filter').onclick = () => { setFilter(false); get('filter').focus(); };
get('sort').onclick = () => { newestFirst = !newestFirst; render(); };
get('reset').onclick = () => { get('query').value = ''; setFilter(false); get('query').focus(); };
get('change').onclick = () => {
  if (get('picker').hidden) openPicker();
  else closePicker();
};
get('cancel').onclick = () => { closePicker(); get('change').focus(); };
get('target').onchange = () => { get('apply').disabled = !get('target').value; };
get('picker').addEventListener('submit', event => {
  event.preventDefault();
  apply(get('target').value, get('shared-reason').value);
});
get('picker').addEventListener('keydown', event => {
  if (event.key === 'Escape') { closePicker(); get('change').focus(); }
});
get('result').addEventListener('close', () => {
  if (focusAfterResult && !get('result').open) get('query').focus();
});
document.querySelectorAll('[data-scene]').forEach(button => {
  button.onclick = () => scene(button.dataset.scene);
});
scene('selected');
