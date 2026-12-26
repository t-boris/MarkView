'use strict';

const $ = (id) => document.getElementById(id);
const icon = (name) => '<svg aria-hidden="true"><use href="#' + name + '"></use></svg>';
const fixtures = [
  { id: 'archive-closed-issues', title: 'Archive Closed Issues', status: 'Backlog', date: '2026-12-25', priority: 2, progress: 0 },
  { id: 'project-reader', title: 'Project Reader', status: 'Implementing', date: '2026-12-23', priority: 3, progress: 72 },
  { id: 'feature-navigation', title: 'Feature Navigation', status: 'Verified', date: '2026-12-19', priority: 3, issue: 105 },
  { id: 'legacy-outline', title: 'Legacy Outline', status: 'Archived', date: '2026-12-15', priority: 1, issue: 98 },
  { id: 'document-contents', title: 'Document Contents', status: 'Implemented', date: '2026-12-10', priority: 2, issue: 84 },
  { id: 'editor-search', title: 'Editor Search', status: 'Verified', date: '2026-12-06', priority: 3, issue: 77 },
  { id: 'BUG-031', title: 'Sidebar loses focus', status: 'open', date: '2026-12-24', priority: 3, issue: 121, bug: true },
  { id: 'BUG-028', title: 'Tab title clips', status: 'fixing', date: '2026-12-22', priority: 2, issue: 116, bug: true },
  { id: 'BUG-024', title: 'Filter resets on switch', status: 'fixed', date: '2026-12-18', priority: 1, issue: 104, bug: true },
  { id: 'BUG-019', title: 'Sort direction resets', status: 'closed', date: '2026-12-12', priority: 3, issue: 93, bug: true },
  { id: 'BUG-017', title: 'Date sort shuffles rows', status: 'fixed', date: '2026-12-08', priority: 2, issue: 82, bug: true },
  { id: 'BUG-012', title: 'Heading jumps on reopen', status: 'closed', date: '2026-12-01', priority: 1, issue: 69, bug: true }
];
const initiallyArchived = ['document-contents', 'editor-search', 'BUG-017', 'BUG-012'];
const implemented = (item) => !item.bug && ['implemented', 'verified', 'done'].includes(item.status.toLowerCase());
const closed = (item) => {
  const status = item.status.toLowerCase();
  return item.bug ? ['fixed', 'closed'].includes(status) :
    implemented(item) || ['archived', 'rejected', 'cancelled', 'canceled'].includes(status);
};
const badge = (item) => {
  const tone = closed(item) ? (item.bug || implemented(item) ? 'done' : 'dropped') :
    ['Implementing', 'fixing'].includes(item.status) ? 'active' : 'open';
  return '<span class="badge ' + tone + '">' + item.status + '</span>';
};
const githubLink = (item) => item.issue ?
  '<a class="github" href="#github-' + item.issue + '" title="Open GitHub issue #' + item.issue + '">#' + item.issue + '</a>' : '';

let records;
let archived;
let view;
let navigator;
let choosing;
let visible;
const selected = new Set();

function action(label, symbol, attribute, id) {
  return '<button class="icon" aria-label="' + label + '" title="' + label + '" ' + attribute +
    '="' + id + '">' + icon(symbol) + '</button>';
}

function row(item) {
  const picked = selected.has(item.id);
  const checkbox = choosing ? '<input type="checkbox" aria-label="Select ' + item.title + '" data-pick="' +
    item.id + '"' + (picked ? ' checked' : '') +
    (closed(item) ? '' : ' disabled title="Only closed issues can be archived"') + '>' : '';
  const trailing = view === 'archive' ? action('Restore ' + item.title, 'restore', 'data-restore', item.id) :
    closed(item) ? action('Archive ' + item.title, 'archive', 'data-archive', item.id) : '<span class="action-space"></span>';
  return '<li class="row' + (picked ? ' picked' : '') + '">' + checkbox +
    '<button class="record" data-open="' + item.id + '" title="' + item.title + '">' +
    '<span class="' + (item.bug ? 'bug' : 'feature') + '">' + icon(item.bug ? 'bug' : 'stack') + '</span>' +
    (item.bug ? '<code>' + item.id + '</code>' : '') + '<span class="ellipsis">' + item.title + '</span></button>' +
    githubLink(item) + (item.progress === undefined ? '' : '<code>' + item.progress + '%</code>') +
    badge(item) + trailing + '</li>';
}

function section(title, items) {
  return items.length ? '<details class="section" open><summary>' + title + ' <code>' + items.length +
    '</code></summary><ul>' + items.map(row).join('') + '</ul></details>' : '';
}

function checked(group) {
  return [...document.querySelectorAll('[data-filter="' + group + '"]:checked')].map((input) => input.value);
}

function render() {
  $('issueList').hidden = Boolean(navigator);
  $('featureNav').hidden = !navigator;
  $('context').hidden = !navigator;
  if (navigator) {
    $('navTitle').textContent = navigator.title;
    $('navMeta').innerHTML = githubLink(navigator) + badge(navigator);
    $('contextTitle').textContent = navigator.title;
    return;
  }

  const inArchive = view === 'archive';
  $('currentTab').setAttribute('aria-pressed', String(!inArchive));
  $('archiveTab').setAttribute('aria-pressed', String(inArchive));
  $('choose').hidden = inArchive;
  $('choose').setAttribute('aria-pressed', String(choosing));
  $('filterMenu').hidden = inArchive;
  const status = inArchive ? [] : checked('status');
  const type = inArchive ? [] : checked('type');
  const implementation = inArchive ? [] : checked('implementation');
  const filters = [status, type, implementation].filter((group) => group.length);
  $('filterMenu').classList.toggle('on', filters.length > 0);
  $('filterSummary').hidden = !filters.length;
  $('filterText').textContent = filters.map((group) => group.join(', ')).join(' · ');
  const query = $('query').value.trim().toLowerCase();
  const pool = records.filter((item) => archived.has(item.id) === inArchive);
  visible = pool.filter((item) =>
    (item.title + ' ' + item.id).toLowerCase().includes(query) &&
    (status.length !== 1 || closed(item) === (status[0] === 'Closed')) &&
    (type.length !== 1 || Boolean(item.bug) === (type[0] === 'Bugs')) &&
    (!implementation.length || (!item.bug &&
      (implementation.length === 2 || implemented(item) === (implementation[0] === 'Implemented'))))
  );

  const byDate = $('sortField').value === 'date';
  const descending = $('sortOrder').value === 'descending';
  $('descending').textContent = byDate ? 'Newest First' : 'Highest First';
  $('ascending').textContent = byDate ? 'Oldest First' : 'Lowest First';
  visible.sort((a, b) => {
    const order = byDate ? a.date.localeCompare(b.date) : a.priority - b.priority;
    return descending ? -order : order;
  });
  const eligible = visible.filter(closed).map((item) => item.id);
  for (const id of selected) {
    if (!eligible.includes(id)) selected.delete(id);
  }

  const expanded = new Map([...$('rows').querySelectorAll('details')].map((details) =>
    [details.querySelector('summary').firstChild.textContent.trim(), details.open]));
  const scroll = $('rows').scrollTop;
  if (visible.length) {
    $('rows').innerHTML = section('Features', visible.filter((item) => !item.bug)) +
      section('Bugs', visible.filter((item) => item.bug));
    for (const details of $('rows').querySelectorAll('details')) {
      const title = details.querySelector('summary').firstChild.textContent.trim();
      if (expanded.has(title)) details.open = expanded.get(title);
    }
  } else if (inArchive && !pool.length) {
    $('rows').innerHTML = '<div class="empty">' + icon('archive') +
      '<strong>No archived issues</strong><span>Archive closed issues from Current.</span>' +
      '<button class="small" data-view="current">Show Current</button></div>';
  } else {
    $('rows').innerHTML = '<div class="empty"><strong>No matching items</strong>' +
      '<button class="small" data-reset="' + (inArchive ? 'search' : 'all') + '">' +
      (inArchive ? 'Clear Search' : 'Reset Filters') + '</button></div>';
  }
  $('rows').scrollTop = scroll;
  $('selection').hidden = !choosing || inArchive;
  $('count').textContent = selected.size + ' selected';
  $('selectAll').disabled = eligible.length === 0 || selected.size === eligible.length;
  $('selectNone').disabled = selected.size === 0;
  $('archiveSelected').disabled = selected.size === 0;
}

function setView(next) {
  if (view === next) return;
  view = next;
  navigator = null;
  choosing = false;
  selected.clear();
  $('filterMenu').open = false;
  $('sortMenu').open = false;
  $('rows').replaceChildren();
  render();
}

function clearFilters() {
  $('query').value = '';
  document.querySelectorAll('[data-filter]').forEach((input) => { input.checked = false; });
}

function showDocument(item, github = false) {
  const overview = item.id === 'archive-closed-issues';
  $('fileTab').textContent = github ? 'GitHub #' + item.issue : item.bug ? item.id + '.md' : 'overview.md';
  $('path').textContent = github ? 'GitHub Issues / #' + item.issue :
    item.bug ? 'docs/bugs/' + item.id + '.md' : 'docs/features/' + item.id + '/overview.md';
  $('docTitle').textContent = item.title;
  $('docMeta').innerHTML = '<code>' + item.id + '</code>' + badge(item) + (github ? '' : githubLink(item));
  $('overview').hidden = !overview;
  $('recordDoc').hidden = overview;
  $('recordHeading').textContent = github ? 'Issue' : item.bug ? 'Problem' : 'Overview';
  $('recordText').textContent = github ? item.title :
    item.bug ? 'This report documents the issue and its expected behavior.' : 'This overview describes the feature and its acceptance criteria.';
  $('docMode').hidden = github;
  $('paper').scrollTop = 0;
}

function move(ids, toArchive) {
  const items = records.filter((item) =>
    ids.includes(item.id) && closed(item) && archived.has(item.id) !== toArchive
  );
  for (const item of items) {
    if (toArchive) archived.add(item.id);
    else archived.delete(item.id);
    selected.delete(item.id);
  }
  $('announcement').textContent = items.length + (toArchive ? ' archived' : ' restored to Current');
  render();
  (choosing ? $('choose') : $(toArchive ? 'currentTab' : 'archiveTab')).focus();
}

function showHash() {
  const hash = location.hash.slice(1);
  const github = hash.startsWith('github-');
  const item = records.find((record) => github ? 'github-' + record.issue === hash && record.issue :
    'issue-' + record.id === hash);
  if (item) {
    if (!github) navigator = null;
    showDocument(item, github);
    render();
  }
}

function scenario(name) {
  records = fixtures.map((item) => ({ ...item }));
  archived = new Set(name === 'empty' ? [] : initiallyArchived);
  selected.clear();
  navigator = null;
  choosing = ['bulk', 'bulk-filtered', 'bulk-ineligible'].includes(name);
  view = ['archive', 'empty', 'no-match', 'direct'].includes(name) ? 'archive' : 'current';
  clearFilters();
  $('filterMenu').open = false;
  $('sortMenu').open = false;
  $('sortField').value = 'date';
  $('sortOrder').value = 'descending';
  $('rows').replaceChildren();
  if (name === 'closed') $('closed').checked = true;
  if (name === 'bulk') {
    selected.add('feature-navigation');
    selected.add('BUG-024');
  }
  if (name === 'bulk-filtered') {
    $('query').value = 'sort';
    $('closed').checked = true;
  }
  if (name === 'bulk-ineligible') $('open').checked = true;
  if (name === 'no-match') $('query').value = 'workspace export';
  let documentItem = records[0];
  if (['direct', 'reopened', 'reclosed'].includes(name)) {
    documentItem = records.find((item) => item.id === 'BUG-017');
    if (name !== 'direct') archived.delete(documentItem.id);
    if (name === 'reopened') documentItem.status = 'open';
  }
  showDocument(documentItem);
  render();
}

$('steps').addEventListener('change', (event) => scenario(event.target.value));
$('query').addEventListener('input', render);
$('sortField').addEventListener('change', () => { $('sortOrder').value = 'descending'; });
window.addEventListener('hashchange', showHash);
document.addEventListener('change', (event) => {
  const target = event.target;
  if (target.dataset.pick) {
    if (target.checked) selected.add(target.dataset.pick);
    else selected.delete(target.dataset.pick);
    render();
    $('rows').querySelector('[data-pick="' + target.dataset.pick + '"]')?.focus();
  } else if (target.matches('[data-filter], #sortField, #sortOrder')) {
    render();
  }
});
document.addEventListener('click', (event) => {
  const target = event.target.closest('button');
  if (!target) return;
  const { view: nextView, archive, restore, open, reset } = target.dataset;
  if (nextView) {
    setView(nextView);
    $(nextView === 'current' ? 'currentTab' : 'archiveTab').focus();
  } else if (target.id === 'choose' || target.id === 'clearSelection') {
    choosing = target.id === 'choose' && !choosing;
    selected.clear();
    render();
    $('choose').focus();
  } else if (target.id === 'selectAll' || target.id === 'selectNone') {
    selected.clear();
    if (target.id === 'selectAll') {
      visible.filter(closed).forEach((item) => selected.add(item.id));
    }
    render();
    if (target.disabled) {
      const next = target.id === 'selectAll' ? $('selectNone') : $('selectAll');
      (next.disabled ? $('choose') : next).focus();
    }
  } else if (target.id === 'archiveSelected') {
    move([...selected], true);
  } else if (archive || restore) {
    move([archive || restore], Boolean(archive));
  } else if (open) {
    const item = records.find((record) => record.id === open);
    navigator = item.bug ? null : item;
    showDocument(item);
    render();
    if (navigator) $('back').focus();
  } else if (target.id === 'back') {
    const id = navigator.id;
    navigator = null;
    render();
    $('rows').querySelector('[data-open="' + id + '"]')?.focus();
  } else if (reset) {
    if (reset === 'all') clearFilters();
    if (reset === 'search') $('query').value = '';
    if (reset === 'menu') document.querySelectorAll('[data-filter]').forEach((input) => { input.checked = false; });
    $('filterMenu').open = false;
    render();
    $('query').focus();
  } else if (target.id === 'overviewTab') {
    navigator = null;
    showDocument(records[0]);
    render();
  }
});

scenario('current');
showHash();
