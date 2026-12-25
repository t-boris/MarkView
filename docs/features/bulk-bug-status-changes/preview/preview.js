const $ = id => document.getElementById(id);
const bugs = [
  ['142','Preview clips the footer','fixed'],
  ['141','Status menu opens offscreen','fixed'],
  ['140','Preview scroll position resets','fixed'],
  ['139','Preview loses the active tab','open'],
  ['138','Sync stalls on a renamed issue','fixing'],
  ['137','Preview keyboard focus gets stuck','fixed'],
  ['136','Editor loses the caret on reload','open'],
  ['135','Broken link warning repeats','closed'],
  ['134','Preview pane width resets','fixed'],
  ['133','Filter field keeps old text','open'],
  ['134','Exporter writes an empty file','fixed'],
  ['131','Preview shows a blank diagram','fixed']
];
const nine = [0,1,2,4,5,7,8,10,11];
const reasons = {
  blocked: 'Workflow requires a cancellation reason.',
  stale: 'The report changed during the batch.',
  failed: 'Could not write the report file.'
};
let statuses, selected, descending, fixedOnly;

function reportFile(index) {
  const [id, title] = bugs[index];
  return 'BUG-' + id + '-' + title.toLowerCase().replaceAll(' ', '-') + '.md';
}

function visible() {
  const query = $('query').value.trim().toLowerCase();
  const indices = bugs.map((bug, index) => index).filter(index =>
    (!fixedOnly || statuses[index] === 'fixed') &&
    ('BUG-' + bugs[index][0] + ' ' + bugs[index][1]).toLowerCase().includes(query)
  );
  return descending ? indices : indices.reverse();
}

function render() {
  const indices = visible();
  $('rows').innerHTML = indices.map(index => {
    const [id, title] = bugs[index];
    const status = statuses[index];
    const marked = selected.has(index);
    return '<label class="bug ' + (marked ? 'marked' : '') + '" title="' + reportFile(index) + '">' +
      '<input type="checkbox" data-row="' + index + '" aria-label="Select BUG-' + id + ' ' + title + '"' + (marked ? ' checked' : '') + '>' +
      '<svg class="icon bug-icon" aria-hidden="true"><use href="#bug-icon"/></svg><code>BUG-' + id + '</code>' +
      '<span class="bug-title ' + (status === 'open' ? '' : 'dim') + '">' + title + '</span>' +
      '<span class="badge ' + status + '">' + status + '</span><span class="basket-icon ' + (index === 3 ? 'in-basket' : '') + '">' +
      (status === 'open' ? '<svg class="icon" aria-hidden="true"><use href="#basket-icon"/></svg>' : '') + '</span></label>';
  }).join('');
  $('features').hidden = fixedOnly || $('query').value.trim() !== '';
  $('count').textContent = indices.length;
  $('selected').textContent = selected.size + ' selected';
  $('select-all').disabled = indices.length === 0 || selected.size === indices.length;
  $('clear').disabled = selected.size === 0;
  $('change').disabled = selected.size === 0;
  $('empty').hidden = indices.length > 0;
  $('filter').setAttribute('aria-pressed', fixedOnly);
  $('filter-note').hidden = !fixedOnly;
  $('sort').title = descending ? 'Sort: newest first' : 'Sort: oldest first';
  $('sort').setAttribute('aria-label', $('sort').title);
  $('sort').setAttribute('aria-pressed', !descending);
  if (!selected.size) closePicker();
}

function closePicker() {
  $('picker').hidden = true;
  $('change').setAttribute('aria-expanded', 'false');
}

function openPicker() {
  $('picker').hidden = false;
  $('change').setAttribute('aria-expanded', 'true');
  $('target').value = '';
  $('apply').disabled = true;
  $('target').focus();
}

function prune() {
  const indices = new Set(visible());
  selected = new Set([...selected].filter(index => indices.has(index)));
  render();
}

function outcome(index, target) {
  const status = statuses[index];
  if (status === target) return 'same';
  if (index === 8) return 'stale';
  if (index === 10) return 'failed';
  if ((status === 'fixed' && target === 'closed') || (status === 'fixing' && target === 'open')) return 'changed';
  return 'blocked';
}

function blockedReason(index, target) {
  if (target === 'closed') return reasons.blocked;
  if (target === 'fixed') return 'Required delivery evidence is missing.';
  if (target === 'fixing' && statuses[index] === 'open') return 'Required start evidence is missing.';
  if (target === 'open') return 'Workflow requires a reopening reason.';
  return 'This transition is unavailable in the report’s workflow.';
}

function apply(target) {
  const results = {changed: 0, same: 0, unsuccessful: []};
  [...selected].forEach(index => {
    const result = outcome(index, target);
    if (result === 'changed') {
      statuses[index] = target;
      results.changed++;
    } else if (result === 'same') {
      results.same++;
    } else {
      results.unsuccessful.push({index, result, reason: result === 'blocked' ? blockedReason(index, target) : reasons[result]});
    }
  });
  $('to-status').textContent = target[0].toUpperCase() + target.slice(1);
  $('changed').textContent = results.changed;
  $('same').textContent = results.same;
  $('unsuccessful').textContent = results.unsuccessful.length;
  $('exceptions').hidden = !results.unsuccessful.length;
  $('exceptions').innerHTML = results.unsuccessful.map(({index, result, reason}) =>
    '<li><div class="exception-title"><code>BUG-' + bugs[index][0] + '</code> <strong>' + bugs[index][1] +
    '</strong><span class="reason ' + result + '">' + result + '</span></div><div class="reason-text">' + reason +
    '</div><small>' + reportFile(index) + '</small></li>'
  ).join('');
  selected.clear();
  render();
  $('result').showModal();
}

function scene(name) {
  if ($('result').open) $('result').close();
  closePicker();
  statuses = bugs.map(bug => bug[2]);
  selected = new Set();
  fixedOnly = false;
  descending = true;
  $('query').value = '';
  if (['selected','picker','result'].includes(name)) selected = new Set(nine);
  if (name === 'filtered') {
    $('query').value = 'Preview';
    selected = new Set(visible());
  }
  if (name === 'empty') $('query').value = 'offline import';
  render();
  if (name === 'picker') openPicker();
  if (name === 'result') apply('closed');
}

$('rows').addEventListener('change', event => {
  const index = Number(event.target.dataset.row);
  if (event.target.checked) selected.add(index);
  else selected.delete(index);
  render();
  $('rows').querySelector('[data-row="' + index + '"]').focus();
});
$('query').addEventListener('input', prune);
$('select-all').onclick = () => { selected = new Set(visible()); render(); $('clear').focus(); };
$('clear').onclick = () => { selected.clear(); render(); $('select-all').focus(); };
$('filter').onclick = () => { fixedOnly = !fixedOnly; prune(); };
$('sort').onclick = () => { descending = !descending; render(); };
$('reset').onclick = () => { fixedOnly = false; $('query').value = ''; prune(); $('query').focus(); };
$('change').onclick = () => { if ($('picker').hidden) openPicker(); else closePicker(); };
$('cancel').onclick = () => { closePicker(); $('change').focus(); };
$('target').onchange = () => { $('apply').disabled = !$('target').value; };
$('apply').onclick = () => apply($('target').value);
$('result').addEventListener('close', () => $('query').focus());
$('picker').addEventListener('keydown', event => {
  if (event.key === 'Escape') { closePicker(); $('change').focus(); }
});
document.querySelectorAll('[data-scene]').forEach(button => {
  button.onclick = () => scene(button.dataset.scene);
});
scene('selected');
