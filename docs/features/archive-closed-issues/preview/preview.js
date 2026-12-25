'use strict';

const $ = (id) => document.getElementById(id);
const icon = (name) => '<svg aria-hidden="true"><use href="#i-' + name + '"></use></svg>';
const fixtures = [
  {id:'archive-closed-issues', title:'Archive Closed Issues', status:'Backlog', tone:'open', progress:0},
  {id:'project-reader', title:'Project Reader', status:'Implementing', tone:'active', progress:72},
  {id:'feature-navigation', title:'Feature Navigation', status:'Verified', tone:'done', issue:105},
  {id:'legacy-outline', title:'Legacy Outline', status:'Archived', tone:'dropped', issue:98},
  {id:'document-contents', title:'Document Contents', status:'Implemented', tone:'done', issue:84, archived:true},
  {id:'editor-search', title:'Editor Search', status:'Verified', tone:'done', issue:77, archived:true},
  {id:'BUG-031', title:'Sidebar loses focus', status:'open', tone:'open', issue:121},
  {id:'BUG-028', title:'Tab title clips', status:'fixing', tone:'active', issue:116},
  {id:'BUG-024', title:'Filter resets on switch', status:'fixed', tone:'done', issue:104},
  {id:'BUG-019', title:'Sort direction resets', status:'closed', tone:'done', issue:93},
  {id:'BUG-017', title:'Date sort shuffles rows', status:'fixed', tone:'done', issue:82, archived:true},
  {id:'BUG-012', title:'Heading jumps on reopen', status:'closed', tone:'done', issue:69, archived:true}
];
const isBug = (item) => item.id.startsWith('BUG-');
const isClosed = (item) => item.tone === 'done' || item.tone === 'dropped';
const byId = (id) => items.find((item) => item.id === id);
const path = (item) => isBug(item) ? 'docs/bugs/' + item.id + '.md' : 'docs/features/' + item.id + '/overview.md';
let items, view, choosing, selected, navigator, active, linked, sortField, descending, priority;

function button(label, symbol, attributes = '') {
  return '<button type="button" class="icon" title="' + label + '" aria-label="' + label + '" ' + attributes + '>' + icon(symbol) + '</button>';
}
function badge(item) {
  return '<span class="badge ' + item.tone + '">' + item.status + '</span>';
}
function link(item) {
  return item.issue ? '<a class="issue-link" href="#github-' + item.issue + '" data-link="' + item.id + '" title="Open GitHub issue #' + item.issue + '">#' + item.issue + '</a>' : '';
}
function row(item) {
  const picked = selected.has(item.id);
  const checkbox = choosing ? '<input type="checkbox" data-pick="' + item.id + '" aria-label="Select ' + item.title + '"' +
    (picked ? ' checked' : '') + (!isClosed(item) ? ' disabled title="Only closed issues can be archived"' : '') + '>' : '';
  const action = view === 'archive' ? button('Restore ' + item.title, 'restore', 'data-restore="' + item.id + '"') :
    isClosed(item) ? button('Archive ' + item.title, 'archive', 'data-archive="' + item.id + '"') : '<span class="action-space"></span>';
  return '<li class="row' + (picked ? ' picked' : '') + '">' + checkbox +
    '<button type="button" class="record" title="' + item.title + ' · ' + item.id + '" data-open="' + item.id + '">' +
    '<span class="' + (isBug(item) ? 'bug' : 'feature') + '">' + icon(isBug(item) ? 'bug' : 'stack') + '</span>' +
    (isBug(item) ? '<code>' + item.id + '</code>' : '') + '<span class="ellipsis">' + item.title + '</span></button>' +
    link(item) + (item.progress !== undefined ? '<code>' + item.progress + '%</code>' : '') + badge(item) + action + '</li>';
}
function section(title, records) {
  if (!records.length) return '';
  return '<details class="section" open><summary>' + title + ' <code>' + records.length + '</code></summary><ul>' +
    records.map(row).join('') + '</ul></details>';
}
function setView(next) {
  view = next;
  navigator = null;
  choosing = false;
  selected.clear();
  $('filterMenu').open = false;
  $('sortMenu').open = false;
  renderList();
}
function resetFilters() {
  $('query').value = '';
  document.querySelectorAll('[data-filter]').forEach((input) => { input.checked = false; });
}
function filterValues(group) {
  return Array.from(document.querySelectorAll('[data-filter="' + group + '"]:checked'), (input) => input.value);
}
function renderList() {
  $('issueList').hidden = Boolean(navigator);
  $('featureNav').hidden = !navigator;
  if (navigator) {
    $('featureNav').innerHTML = '<div class="back"><button data-back>‹ Issues</button><span aria-hidden="true">⌃ &nbsp; ⌄</span></div>' +
      '<div class="feature-head"><strong>' + navigator.title + '</strong><div>' + link(navigator) + '</div>' + badge(navigator) +
      '</div><div class="navitem">' + icon('doc') + ' Overview</div><div class="navlabel">DOCUMENTS</div>' +
      '<div class="navitem">Implementation</div><div class="navitem">Discussion</div>';
    return;
  }
  const archive = view === 'archive';
  $('currentTab').setAttribute('aria-pressed', String(!archive));
  $('archiveTab').setAttribute('aria-pressed', String(archive));
  $('choose').hidden = archive;
  $('choose').setAttribute('aria-pressed', String(choosing));
  const status = archive ? [] : filterValues('status');
  const type = archive ? [] : filterValues('type');
  const implementation = archive ? [] : filterValues('implementation');
  const filters = [status, type, implementation].filter((group) => group.length);
  $('filterMenu').hidden = archive;
  $('filterMenu').classList.toggle('on', filters.length > 0);
  $('filterSummary').hidden = filters.length === 0;
  $('filterText').textContent = filters.map((group) => group.join(', ')).join(' · ');
  const query = $('query').value.trim().toLowerCase();
  const pool = items.filter((item) => Boolean(item.archived) === archive);
  const visible = pool.filter((item) =>
    (item.title + ' ' + item.id).toLowerCase().includes(query) &&
    (status.length !== 1 || isClosed(item) === (status[0] === 'Closed')) &&
    (type.length !== 1 || isBug(item) === (type[0] === 'Bugs')) &&
    (!implementation.length || (!isBug(item) && (implementation.length === 2 || (item.tone === 'done') === (implementation[0] === 'Implemented'))))
  );
  visible.sort((a, b) => {
    const order = sortField === 'Priority' ? (priority.get(b.id) - priority.get(a.id)) : (items.indexOf(a) - items.indexOf(b));
    return order * (descending ? 1 : -1);
  });
  for (const id of selected) {
    if (!visible.some((item) => item.id === id && isClosed(item))) selected.delete(id);
  }
  $('selection').hidden = archive || !choosing;
  $('count').textContent = selected.size + ' selected';
  $('archiveSelected').disabled = selected.size === 0;
  $('rows').innerHTML = visible.length ? section('Features', visible.filter((item) => !isBug(item))) +
    section('Bugs', visible.filter(isBug)) : archive && !pool.length ?
      '<div class="empty">' + icon('archive') + '<strong>No archived issues</strong><span>Archive closed issues from Current.</span><button data-view="current" class="small">Show Current</button></div>' :
      '<div class="empty">No matching items<button data-reset class="small">Reset Filters</button></div>';
  $('oldest').textContent = sortField === 'Date' ? 'Oldest First' : 'Lowest First';
  $('newest').textContent = sortField === 'Date' ? 'Newest First' : 'Highest First';
  $('sortMenu').querySelector('summary').title = 'Sort: ' + sortField + ', ' + (descending ? $('newest') : $('oldest')).textContent;
}

function showDocument(item, github = false) {
  active = item;
  linked = github;
  $('fileTab').textContent = github ? 'GitHub #' + item.issue : isBug(item) ? item.id + '.md' : 'overview.md';
  $('path').textContent = github ? 'GitHub Issues / #' + item.issue : path(item);
  $('docTitle').textContent = item.title;
  $('contextTitle').textContent = item.title;
  $('docStatus').innerHTML = '<code>' + item.id + '</code>' + badge(item) + (github ? '' : link(item));
  const overview = item.id === 'archive-closed-issues';
  $('headingOne').textContent = overview ? 'Idea' : isBug(item) ? 'Problem' : 'Overview';
  $('paragraphOne').textContent = overview ? 'Let users move selected closed issues out of the main list and find or restore them in a dedicated Archive view.' :
    isBug(item) ? 'The issue was reported while working in the project sidebar.' : 'This feature record documents the project’s sidebar workflow.';
  $('headingTwo').textContent = overview ? 'Problem' : isBug(item) ? 'Expected behavior' : 'Acceptance Criteria';
  $('paragraphTwo').textContent = overview ? 'As closed issues accumulate, browsing the Issues sidebar takes longer. The Closed filter still shows the entire closed backlog, including records the user rarely needs.' :
    isBug(item) ? 'The sidebar preserves the current view while the document is open.' : 'The overview remains accessible from the workspace.';
  $('scope').hidden = !overview;
  $('criteria').hidden = !overview;
  $('docMode').hidden = github;
  $('paper').scrollTop = 0;
}
function openRecord(item, fromList) {
  navigator = fromList && !isBug(item) ? item : null;
  showDocument(item);
  renderList();
}
function move(ids, archived) {
  const changed = ids.map(byId).filter((item) => item && isClosed(item));
  changed.forEach((item) => { item.archived = archived; selected.delete(item.id); });
  $('announcement').textContent = changed.length + (archived ? ' archived' : ' restored to Current');
  renderList();
}
function scenario(name) {
  items = fixtures.map((item) => ({...item}));
  priority = new Map(items.map((item, index) => [item.id, (index + 2) % 4]));
  selected = new Set();
  sortField = 'Date';
  descending = true;
  $('dateSort').checked = true;
  $('descSort').checked = true;
  resetFilters();
  showDocument(items[0]);
  const archiveScenes = ['archive', 'empty', 'no-match', 'direct'];
  setView(archiveScenes.includes(name) ? 'archive' : 'current');
  if (name === 'closed') $('closed').checked = true;
  if (name === 'bulk') {
    choosing = true;
    selected = new Set(['feature-navigation', 'BUG-024']);
  }
  if (name === 'empty') items.forEach((item) => { item.archived = false; });
  if (name === 'no-match') $('query').value = 'workspace export';
  if (name === 'direct') openRecord(byId('BUG-017'), false);
  if (name === 'reopened' || name === 'reclosed') {
    const item = byId('BUG-017');
    item.archived = false;
    if (name === 'reopened') { item.status = 'open'; item.tone = 'open'; }
    openRecord(item, false);
  }
  renderList();
}

$('steps').addEventListener('change', (event) => scenario(event.target.value));
$('query').addEventListener('input', renderList);
document.addEventListener('change', (event) => {
  const target = event.target;
  if (target.dataset.pick) {
    const item = byId(target.dataset.pick);
    if (target.checked && isClosed(item)) selected.add(item.id);
    else selected.delete(item.id);
    renderList();
    document.querySelector('[data-pick="' + item.id + '"]')?.focus();
  } else if (target.matches('[data-filter]')) {
    renderList();
  } else if (target.name === 'sort-field' || target.name === 'sort-order') {
    if (target.name === 'sort-field') {
      sortField = target.value;
      $('descSort').checked = true;
    }
    descending = $('descSort').checked;
    renderList();
  }
});
document.addEventListener('click', (event) => {
  const target = event.target.closest('button, a');
  if (!target) return;
  if (target.dataset.view) setView(target.dataset.view);
  if (target.id === 'choose' || target.id === 'clearSelection') {
    choosing = target.id === 'choose' && !choosing;
    selected.clear();
    renderList();
  }
  if (target.id === 'archiveSelected') move(Array.from(selected), true);
  if (target.dataset.archive) move([target.dataset.archive], true);
  if (target.dataset.restore) move([target.dataset.restore], false);
  if (target.dataset.open) openRecord(byId(target.dataset.open), true);
  if (target.hasAttribute('data-back')) { navigator = null; renderList(); }
  if (target.hasAttribute('data-reset')) { resetFilters(); renderList(); }
  if (target.dataset.link) {
    event.preventDefault();
    if (linked && active.id === target.dataset.link) return;
    showDocument(byId(target.dataset.link), true);
  }
  if (target.id === 'overviewTab') showDocument(fixtures[0]);
});

scenario('current');
