(function () {
  var ASSISTANT = 'Claude Code', MODEL = 'Opus 4.5';
  var WHO = '<b>' + ASSISTANT + '</b> &middot; ' + MODEL;
  var ACTION = 'Define layers from the code';
  var MODES = { again: 'Propose again', refine: 'Refine the current layers' };

  // state: what the screen shows; layered: whether the project has saved layers; mode: the chosen mode on a project with layers
  var state = 'none', layered = false, mode = 'again';

  // [state, has saved layers, label, mode]
  var STATES = [
    ['none', false, 'No layers'],
    ['running', false, 'Assistant running'],
    ['review', false, 'Proposal in the editor, warnings'],
    ['poor', false, 'Weak but well-formed proposal'],
    ['saved', true, 'Saved and checked'],
    ['editor', true, 'Editor later, no reasons'],
    null,
    ['failed', false, 'Unusable answer'],
    ['cancelled', false, 'Cancelled'],
    ['noassistant', false, 'No assistant'],
    null,
    ['choose', true, 'Has layers: choose a mode'],
    ['rerun', true, 'Has layers: running', 'again'],
    ['reviewagain', true, 'Propose again: differences', 'again'],
    ['reviewrefine', true, 'Refine: differences', 'refine'],
    ['reruncancelled', true, 'Has layers: cancelled', 'again'],
    ['rerunfailed', true, 'Has layers: failed', 'again']
  ];

  function el(id) { return document.getElementById(id); }
  function btn(label, go, cls) { return '<span class="btn ' + (cls || '') + '"' + (go ? ' data-go="' + go + '"' : '') + '>' + label + '</span>'; }
  function icon(d) { return '<svg viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.4" stroke-linecap="round" stroke-linejoin="round"><path d="' + d + '"/></svg>'; }
  function tag(cls, text) { return '<span class="tag ' + cls + '">' + text + '</span>'; }
  var FINISH = '<span class="pv" data-go="finish">preview only: the assistant finishes &rarr;</span>';

  // ---------- Frame: state strip, sidebar, header ----------

  function strip() {
    var out = '<b>Preview states</b>';
    STATES.forEach(function (s) {
      if (!s) { out += '<i></i>'; return; }
      out += '<span class="s' + (s[0] === state ? ' on' : '') + '" data-state="' + s[0] + '">' + s[2] + '</span>';
    });
    return out;
  }

  function nav() {
    var score = layered
      ? '<div class="score"><div class="v t-mid">94 %</div><div class="l">clean architecture</div><div class="l">12 serious of 148 open</div></div>'
      : '<div class="score"><div class="v t-bad">12</div><div class="l">serious of 137 open problems</div><div class="l">layers not declared</div></div>';
    var items = [
      ['Live', 'M8 8h.01M5 5a4.2 4.2 0 000 6M11 5a4.2 4.2 0 010 6M3 3a7 7 0 000 10M13 3a7 7 0 010 10', ''],
      ['Architecture', 'M8 2l6 3-6 3-6-3zM2 8l6 3 6-3M2 11l6 3 6-3', ''],
      ['Rules', 'M2 4l1 1 2-2M2 8l1 1 2-2M2 12l1 1 2-2M7 4h7M7 8h7M7 12h7', ''],
      ['Components', 'M2 2h5v5H2zM9 2h5v5H9zM2 9h5v5H2zM9 9h5v5H9z', ''],
      ['Problems', 'M8 2l6.5 11.5h-13zM8 6.5v3.2M8 11.8h.01', layered ? '148' : '137'],
      ['AI readiness', 'M4 4h8v8H4zM6.5 6.5h3v3h-3zM6 2v2M10 2v2M6 12v2M10 12v2M2 6h2M2 10h2M12 6h2M12 10h2', '23'],
      ['Plan', 'M2 4h1M2 8h1M2 12h1M6 4h8M6 8h8M6 12h8', ''],
      ['Assistant review', 'M8 2l1.4 4.6L14 8l-4.6 1.4L8 14l-1.4-4.6L2 8l4.6-1.4z', '']
    ];
    var out = score;
    items.forEach(function (it) {
      out += '<div class="i' + (it[0] === 'Architecture' ? ' cur' : '') + '">' + icon(it[1]) + '<span>' + it[0] + '</span>' + (it[2] ? '<b>' + it[2] + '</b>' : '') + '</div>';
    });
    out += '<h3>SCOPE</h3>' +
      '<div class="i" style="color:#fff;font-weight:600">' + icon('M2 4h4l1.5 1.5H14V13H2z') + '<span>Whole project</span><b style="color:#fff">&#10003;</b></div>' +
      '<div class="i">' + icon('M4 3v10M4 3a1.5 1.5 0 100 .01M4 13a1.5 1.5 0 100 .01M12 13a1.5 1.5 0 100 .01M12 11.5V7a3 3 0 00-3-3H7') + '<span>Changes, pull request&hellip;</span></div>' +
      '<p>What a branch or the working copy adds, before a commit or a merge.</p>';
    return out;
  }

  function head() {
    return '<span class="title">Architecture</span>' +
      '<span class="st"><i></i>Watching &middot; checked just now &middot; 1,930 files &middot; commit 4f2a91c</span>' +
      '<span class="grow"></span>' +
      '<span class="switch"></span><span style="font-size:12px">Watch continuously</span>' +
      btn('Export report&hellip;') + btn('Check everything now');
  }

  // ---------- The diagram ----------

  function diagram(bands, edges) {
    var W = 760, BH = 78, NW = 116, NH = 36, left = 112, pos = {}, broken = {};
    edges.forEach(function (e) { if (e[2]) { broken[e[0]] = true; } });
    var svg = '<svg viewBox="0 0 ' + W + ' ' + (bands.length * BH) + '" width="100%">' +
      '<defs><marker id="mg" viewBox="0 0 8 8" refX="7" refY="4" markerWidth="7" markerHeight="7" orient="auto"><path d="M0,0 L8,4 L0,8 z" fill="#5c5c60"/></marker>' +
      '<marker id="mr" viewBox="0 0 8 8" refX="7" refY="4" markerWidth="5" markerHeight="5" orient="auto"><path d="M0,0 L8,4 L0,8 z" fill="#f08a84"/></marker></defs>';
    bands.forEach(function (b, r) {
      svg += '<rect x="0" y="' + (r * BH) + '" width="' + W + '" height="' + (BH - 10) + '" rx="7" fill="#2a2a2d" opacity=".55"/>' +
        '<text x="10" y="' + (r * BH + 20) + '" font-size="10" font-weight="600" fill="#858585">' + b[0].toUpperCase() + '</text>' +
        (b[2] ? '<text x="10" y="' + (r * BH + 34) + '" font-size="10" fill="#858585">+' + b[2] + ' smaller</text>' : '');
      var step = (W - left - 8) / b[1].length;
      b[1].forEach(function (n, c) { pos[n] = [left + step * (c + 0.5), r * BH + (BH - 10) / 2]; });
    });
    var lines = '', counts = '';
    edges.forEach(function (e) {
      var f = pos[e[0]], t = pos[e[1]];
      if (!f || !t) { return; }
      var down = t[1] > f[1], sy = f[1] + (down ? NH / 2 : -NH / 2), ey = t[1] + (down ? -NH / 2 : NH / 2), my = (sy + ey) / 2;
      lines += '<path d="M' + f[0] + ',' + sy + ' C' + f[0] + ',' + my + ' ' + t[0] + ',' + my + ' ' + t[0] + ',' + ey + '" fill="none" stroke="' + (e[2] ? '#f08a84' : '#5c5c60') + '" stroke-width="' + (e[2] ? 2 : 1) + '" marker-end="url(#' + (e[2] ? 'mr' : 'mg') + ')"/>';
      if (e[2]) {
        var cx = f[0] + (t[0] - f[0]) * 0.22, cy = sy + (ey - sy) * 0.3;
        counts += '<rect x="' + (cx - 10) + '" y="' + (cy - 8) + '" width="20" height="16" rx="8" fill="#1e1e1e" stroke="#f08a84" stroke-opacity=".6"/><text x="' + cx + '" y="' + (cy + 4) + '" font-size="10.5" font-weight="700" fill="#f08a84" text-anchor="middle">' + e[2] + '</text>';
      }
    });
    svg += lines;
    Object.keys(pos).forEach(function (n) {
      var p = pos[n], bad = broken[n];
      svg += '<rect x="' + (p[0] - NW / 2) + '" y="' + (p[1] - NH / 2) + '" width="' + NW + '" height="' + NH + '" rx="6" fill="' + (bad ? '#4a2a2a' : '#232324') + '" stroke="' + (bad ? '#f08a84' : '#444') + '"/>' +
        '<text x="' + p[0] + '" y="' + (p[1] + 4) + '" font-size="11.5" font-weight="500" fill="#fff" text-anchor="middle">' + n + '</text>';
    });
    return svg + counts + '</svg>';
  }

  function flatDiagram() {
    return '<div class="panel"><h2>Components and what depends on what</h2>' +
      diagram([
        ['Not layered', ['Views', 'Cockpit', 'Core package', 'Lifecycle', 'Architecture'], 0],
        ['', ['Bridge', 'AI', 'Workspace', 'Git', 'QA'], 0],
        ['', ['Browser', 'Terminal', 'Audit', 'Remote', 'Shared'], 9]
      ], [
        ['Views', 'Workspace'], ['Cockpit', 'AI'], ['Core package', 'Git'], ['Lifecycle', 'Bridge'], ['Architecture', 'QA'],
        ['Bridge', 'Audit'], ['AI', 'Shared'], ['Workspace', 'Browser'], ['Git', 'Remote'], ['Views', 'Bridge'], ['Workspace', 'Terminal']
      ]) +
      '<div class="legend"><span><i style="background:#858585"></i>dependency</span><span class="grow"></span><span>The largest components and their 36 strongest dependencies are drawn.</span></div></div>';
  }

  function layeredDiagram() {
    return '<div class="panel"><h2>Layers and what depends on what</h2>' +
      diagram([
        ['UI', ['Views', 'App', 'Browser', 'Terminal'], 0],
        ['Infrastructure', ['Bridge', 'AI', 'Workspace', 'Audit', 'Remote'], 4],
        ['Application', ['Cockpit', 'Lifecycle', 'Architecture', 'Git', 'QA'], 6],
        ['Domain', ['Core package', 'Shared', 'Editor'], 0]
      ], [
        ['Views', 'Workspace'], ['Views', 'Bridge'], ['App', 'Workspace'], ['Browser', 'Bridge'], ['Terminal', 'Remote'],
        ['Bridge', 'Lifecycle'], ['AI', 'Cockpit'], ['Workspace', 'Architecture'], ['Audit', 'QA'], ['Remote', 'Git'],
        ['Cockpit', 'Core package'], ['Lifecycle', 'Shared'], ['Architecture', 'Core package'], ['Git', 'Shared'], ['QA', 'Editor'],
        ['Cockpit', 'AI', 5], ['Git', 'Workspace', 2], ['Shared', 'Bridge', 1]
      ]) +
      '<div class="legend"><span><i style="background:#858585"></i>allowed dependency</span><span><i style="background:#f08a84"></i>against the rule, with the number of places</span><span class="grow"></span><span>An inner layer is lower; a dependency may only point down.</span></div></div>';
  }

  // ---------- A project without layers ----------

  function askBlock(m) {
    if (m === 'running') {
      return '<div class="ask"><div class="row"><span class="spin"></span><span class="who">' + WHO + ' is reading the project folder&hellip; <span class="dim">1 min 12 s</span></span><span class="grow"></span>' + FINISH + btn('Cancel', 'cancel') + '</div>' +
        '<p>It explores the folder on its own with read-only tools and changes no file. When it finishes, its proposal opens in the layer editor. Cancelling changes nothing.</p></div>';
    }
    if (m === 'failed') {
      return '<div class="ask warn"><div class="row"><span class="who t-orange"><b>The assistant did not produce usable layers</b></span></div>' +
        '<p>' + ASSISTANT + ' &middot; ' + MODEL + ': the answer is malformed &mdash; the layer &ldquo;Shared kernel&rdquo; has no folder pattern. A malformed answer is never opened in the editor, not even in part. Nothing was changed.</p>' +
        '<div class="btns" style="margin-top:10px">' + btn('Retry', 'retry', 'pri') + btn('Edit layers&hellip;', 'manual') + '<span class="dim small">or use the rough draft below</span></div></div>';
    }
    if (m === 'noassistant') {
      return '<div class="ask plain"><div class="row">' + btn(ACTION, '', 'pri lg off') + '<span class="who t-orange"><b>No assistant is configured for this project</b></span></div>' +
        '<p>The layers cannot be defined from the code without an assistant. The rough draft below and the manual editor still work.</p></div>';
    }
    if (m === 'cancelled') {
      return '<div class="ask warn"><div class="row"><span class="who t-orange"><b>Cancelled</b></span></div>' +
        '<p>You cancelled the run of ' + ASSISTANT + ' &middot; ' + MODEL + '. Nothing was changed.</p>' +
        '<div class="btns" style="margin-top:10px">' + btn('Retry', 'retry', 'pri') + btn('Edit layers&hellip;', 'manual') + '<span class="dim small">or use the rough draft below</span></div></div>';
    }
    return '<div class="ask"><div class="row">' + btn(ACTION, 'run', 'pri lg') + '<span class="who">' + WHO + '</span></div>' +
      '<p>The assistant reads the project folder and proposes the layers: names, order, which are pure, their folders, and the reason for each. It changes no file and starts only when you press the button. You review the proposal before anything is saved.</p></div>';
  }

  function draftBlock(busy) {
    var off = busy ? ' off' : '';
    return '<div class="draft"><div class="dh"><span>Draft from folder names</span><span class="tag">rough</span></div>' +
      '<p class="dim" style="font-size:11.5px">Built from the folder structure and the imports, without reading the code. It is often wrong; accept or edit it only if you do not want to ask the assistant.</p>' +
      '<pre>Core (pure)   Packages/**\nModels        MarkView/Models/**\nBridge        MarkView/Bridge/**\nViews         MarkView/Views/**, MarkView/App/**</pre>' +
      '<p class="dim small">Saved as audit-rules.json in the project folder. 214 files match no layer.</p>' +
      '<div class="btns">' + btn('Accept and check', 'save', off) + btn('Edit layers&hellip;', 'manual', off) + btn('Not now', '', off) + '</div></div>';
  }

  function unlayered(m) {
    return '<div class="stack"><div class="box"><h1>No layers are declared for this project</h1>' +
      '<p>The dependency rule needs to know which folders are inner and which are outer. No dependency rule is checked until layers are saved.</p>' +
      askBlock(m) + draftBlock(m === 'running') + '</div>' +
      '<div class="cols"><div class="wide">' + flatDiagram() + '</div><div class="side"><div class="panel"><h2>Clean architecture</h2>' +
      '<div class="bright" style="font-size:20px;font-weight:600">Not judged</div>' +
      '<div class="dim" style="font-size:12px;margin-top:4px;line-height:1.5">The project declares no layers, so no dependency is against a rule yet.</div></div></div></div></div>';
  }

  // ---------- A project with layers ----------

  function later(m) {
    if (m === 'rerun') {
      return '<div class="notice run"><span class="spin" style="vertical-align:-3px;margin-right:6px"></span>' + WHO + ' is reading the project folder&hellip; <span class="dim">48 s</span>' +
        '<div>Mode: <b>' + MODES[mode] + '</b>. The saved layers and these results stay until you save a new proposal.</div>' +
        '<div class="btns">' + btn('Cancel', 'cancel') + FINISH + '</div></div>';
    }
    if (m === 'rerunfailed') {
      return '<div class="notice"><b>The assistant did not produce usable layers.</b> ' + ASSISTANT + ' &middot; ' + MODEL + ' (' + MODES[mode] + '): the answer could not be parsed. The saved layers and the results of the last check are unchanged.' +
        '<div class="btns">' + btn('Retry', 'retry', 'pri') + btn('Edit layers&hellip;', 'manual') + '</div></div>';
    }
    if (m === 'reruncancelled') {
      return '<div class="notice"><b>Cancelled.</b> You cancelled the run of ' + ASSISTANT + ' &middot; ' + MODEL + ' (' + MODES[mode] + '). The saved layers and the results of the last check are unchanged.' +
        '<div class="btns">' + btn('Retry', 'retry', 'pri') + btn('Edit layers&hellip;', 'manual') + '</div></div>';
    }
    return '<div class="btns" style="margin-top:8px">' + btn('Edit layers&hellip;', 'manual') + btn(ACTION + '&hellip;', 'run') + '</div>' +
      '<div class="dim small" style="margin-top:6px">' + ASSISTANT + ' &middot; ' + MODEL + ' reads the code and proposes layers for you to review. Nothing changes until you save.</div>';
  }

  function layeredScreen(m) {
    var facts = '<div class="panel"><h2>Clean architecture</h2><div class="big">94 %</div>' +
      '<div class="dim" style="font-size:12px;margin:2px 0 6px">of 131 dependencies between components follow the rule.</div>' +
      '<div class="kv"><span>Inner layer depends on outer</span><b class="t-bad">8</b></div>' +
      '<div class="kv"><span>Pure layer uses a framework</span><b class="t-bad">3</b></div>' +
      '<div class="kv"><span>Cycles between layers</span><b class="t-good">0</b></div>' +
      '<div class="cap">BY LAYERS</div>' +
      '<div class="kv"><span>Application &rarr; Infrastructure</span><b class="t-bad">7</b></div>' +
      '<div class="kv"><span>Domain &rarr; Infrastructure</span><b class="t-bad">1</b></div>' +
      '<div class="kv"><span>Files in no layer</span><b class="t-mid">37</b></div>' +
      '<div class="kv"><span>Components in no layer</span><b class="t-good">0</b></div>' +
      later(m) + '</div>';
    var broken = '<div class="panel"><h2>Against the rule &middot; 11</h2><div class="btns" style="margin-bottom:8px">' + btn('Fix all 11&hellip;') + btn('See all') + '</div>' +
      [['Cockpit uses AIOperation of the Infrastructure layer', 'MarkView/Models/Cockpit/CockpitSupervisor.swift:88'],
       ['Git uses WorkspaceManager of the Infrastructure layer', 'MarkView/Models/Git/GitStatusStore.swift:41'],
       ['Shared imports WebKit; the Domain layer is pure', 'MarkView/Models/Shared/LinkPreview.swift:3'],
       ['Cockpit uses AIProvider of the Infrastructure layer', 'MarkView/Models/Cockpit/CockpitStepAudit.swift:120']
      ].map(function (r) { return '<div style="margin-bottom:7px"><div class="bright" style="font-size:12px">' + r[0] + '</div><div class="mono acc" style="font-size:11px">' + r[1] + '</div></div>'; }).join('') +
      '<div class="dim small">1&ndash;4 of 11</div></div>';
    return '<div class="cols"><div class="wide">' + layeredDiagram() + '</div><div class="side stack">' + facts + broken + '</div></div>';
  }

  // ---------- The mode chooser (a project that already has layers) ----------

  function chooser() {
    return '<div class="veil"><div class="sheet small"><div class="top"><h1>' + ACTION + '</h1>' +
      '<p>This project already has layers. Choose what ' + WHO + ' should do. The assistant starts only after you choose; the saved layers stay until you save a proposal.</p></div>' +
      '<div class="mid">' +
      '<div class="opt" data-go="again"><b>Propose again</b><span>A fresh proposal from the code, made without looking at the saved layers. The editor marks how it differs from them.</span></div>' +
      '<div class="opt" data-go="refine"><b>Refine the current layers</b><span>The assistant starts from the saved layers and proposes corrections to them. The editor marks what it changed.</span></div>' +
      '</div><div class="foot"><span class="dim small">It reads the project folder and changes no file.</span><span class="grow"></span>' + btn('Cancel', 'close') + '</div></div></div>';
  }

  // ---------- The layer editor ----------

  // A layer: [name, place, files, pure, folders, reason, layer marks]; a folder: [pattern, [[kind, note], ...]]
  var P = 'MarkView/Models/';
  var WHY_UI = 'These folders hold SwiftUI views, windows and the hosts that own a web view or a terminal view. Nothing outside them is imported by a view, so they sit on top.';
  var WHY_INF = 'Code that talks to the outside: assistant processes, the web view bridge, files of the workspace, the network. The Application folders call it through protocols in most places.';
  var WHY_APP = 'Stores and coordinators that run the use cases of the product (a cockpit run, a feature lifecycle, a QA run) and combine Domain types. They import no view.';
  var WHY_DOM = 'Value types and rules with no UI, storage, network or process framework: 329 of 332 files import Foundation only. The three exceptions will show up as problems of the pure layer.';
  var APP_FOLDERS = [[P + 'Cockpit/**'], [P + 'Lifecycle/**'], [P + 'Architecture/**'], [P + 'Git/**'], [P + 'QA/**']];
  var LOOSE = [['tools/science/**', 21], ['tools/organism/**', 12], ['docs/prototypes/markview/**', 4]];

  var SETS = {
    // Later, by hand: the saved layers, no reasons, no marks
    saved: {
      layers: [
        ['UI', 'top: may use every layer below', 412, false, [['MarkView/App/**'], ['MarkView/Views/**'], [P + 'Browser/**'], [P + 'Terminal/**']], ''],
        ['Infrastructure', 'may use the layers below', 538, false, [['MarkView/Bridge/**'], [P + 'AI/**'], [P + 'Workspace/**'], [P + 'Remote/**'], ['tools/ci/**']], ''],
        ['Application', 'may use the layers below', 611, false, APP_FOLDERS, ''],
        ['Domain', 'bottom: uses no other layer', 332, true, [['Packages/MarkViewCore/**'], [P + 'Shared/**']], '']
      ],
      loose: LOOSE, looseN: 37
    },
    // First proposal on a project without layers, with all three kinds of warning
    first: {
      layers: [
        ['UI', 'top: may use every layer below', 412, false, [['MarkView/App/**'], ['MarkView/Views/**'], [P + 'Browser/**'], [P + 'Terminal/**']], WHY_UI],
        ['Infrastructure', 'may use the layers below', 538, false, [['MarkView/Bridge/**'], [P + 'AI/**'], [P + 'Workspace/**'], [P + 'Remote/**'], ['tools/ci/**'], ['MarkView/Services/**', [['none']]]], WHY_INF],
        ['Application', 'may use the layers below', 611, false, APP_FOLDERS.concat([[P + 'Shared/**', [['dup', 'Domain']]]]), WHY_APP],
        ['Domain', 'bottom: uses no other layer', 332, true, [['Packages/MarkViewCore/**'], [P + 'Shared/**', [['dup', 'Application']]]], WHY_DOM]
      ],
      warns: ['<span class="mono">MarkView/Services/**</span> (Infrastructure) matches no file in the project.',
        '<span class="mono">' + P + 'Shared/**</span> is claimed by two layers: Application and Domain.',
        '37 source files are assigned to no layer; they are listed at the bottom.'],
      loose: LOOSE, looseN: 37
    },
    // A well-formed answer that fits the project badly: it still opens, in full
    poor: {
      layers: [
        ['App', 'the only layer', 1502, false, [['MarkView/**'], ['Sources/**', [['none']]]],
          'The project is one application target; I could not find a consistent boundary between its folders, so everything under MarkView is one layer.']
      ],
      note: 'The answer is well formed, so it is shown as it is: no threshold on its content rejects it. Change it here, or cancel and use Retry or the rough draft.',
      warns: ['<span class="mono">Sources/**</span> (App) matches no file in the project.',
        '428 source files are assigned to no layer; they are listed at the bottom.'],
      loose: [['Packages/MarkViewCore/**', 391], ['tools/science/**', 21], ['tools/organism/**', 12], ['docs/prototypes/markview/**', 4]], looseN: 428
    },
    // "Propose again" on a project with layers: a fresh proposal, differences from the saved layers marked
    again: {
      layers: [
        ['Tooling', 'top: may use every layer below', 47, false, [['tools/ci/**', [['move', 'Infrastructure']]], ['tools/science/**', [['add']]], ['tools/legacy/**', [['add'], ['none']]]],
          'Scripts that build, check and measure the project. They call into every part of it and nothing in the application imports them, so they are the outermost layer.', [['new', 'new layer']]],
        ['UI', 'may use the layers below', 371, false, [['MarkView/App/**'], ['MarkView/Views/**'], [P + 'Browser/**'], [P + 'Terminal/**', [['gone', 'moved to Infrastructure']]]], WHY_UI, [['', 'folders changed']]],
        ['Infrastructure', 'may use the layers below', 553, false, [['MarkView/Bridge/**'], [P + 'AI/**'], [P + 'Workspace/**'], [P + 'Remote/**'], [P + 'Terminal/**', [['move', 'UI']]], ['tools/ci/**', [['gone', 'moved to Tooling']]]],
          WHY_INF + ' The terminal folder owns a pseudo-terminal process and has no view of its own, so it belongs here rather than in UI.', [['', 'folders changed']]],
        ['Application', 'may use the layers below', 611, false, APP_FOLDERS, WHY_APP, [['same', 'same as saved']]],
        ['Core', 'bottom: uses no other layer', 349, true, [['Packages/MarkViewCore/**'], [P + 'Shared/**'], [P + 'Editor/**', [['add']]]],
          'Value types and rules with no UI, storage, network or process framework. The editor model folder imports Foundation only and is used by every other layer.', [['', 'renamed from Domain'], ['', 'folders changed']]]
      ],
      diff: [['new', '1 new layer'], ['', '1 renamed'], ['new', '3 folders added'], ['', '2 folders moved']],
      warns: ['<span class="mono">tools/legacy/**</span> (Tooling) matches no file in the project.',
        '16 source files are assigned to no layer; they are listed at the bottom.'],
      loose: [['tools/organism/**', 12], ['docs/prototypes/markview/**', 4]], looseN: 16
    },
    // "Refine the current layers": corrections to the saved layers, differences marked
    refine: {
      layers: [
        ['UI', 'top: may use every layer below', 371, false, [['MarkView/App/**'], ['MarkView/Views/**'], [P + 'Browser/**'], [P + 'Terminal/**', [['gone', 'moved to Infrastructure']]]],
          'Kept as saved, except the terminal folder: it owns a pseudo-terminal process and contains no view.', [['', 'folders changed']]],
        ['Infrastructure', 'may use the layers below', 579, false, [['MarkView/Bridge/**'], [P + 'AI/**'], [P + 'Workspace/**'], [P + 'Remote/**'], ['tools/ci/**'], [P + 'Terminal/**', [['move', 'UI']]]],
          'Kept as saved, plus the terminal folder: it starts and talks to an outside process, like the assistant runners already here.', [['', 'folders changed']]],
        ['Application', 'may use the layers below', 633, false, APP_FOLDERS.concat([[P + 'Audit/**', [['add']]]]),
          'Kept as saved, plus the audit folder, which was in no layer: it coordinates a check run the same way the QA folder does.', [['', 'folders changed']]],
        ['Domain', 'bottom: uses no other layer', 332, true, [['Packages/MarkViewCore/**'], [P + 'Shared/**']],
          'Kept as saved: 329 of 332 files import Foundation only, so the layer stays pure.', [['same', 'same as saved']]]
      ],
      diff: [['new', '1 folder added'], ['', '1 folder moved'], ['same', 'names, order and pure flags unchanged']],
      warns: ['37 source files are assigned to no layer; they are listed at the bottom.'],
      loose: LOOSE, looseN: 37
    }
  };

  function folderRow(f) {
    var marks = f[1] || [], tags = '', gone = false;
    marks.forEach(function (m) {
      if (m[0] === 'none') { tags += tag('wrn', '&#9888; matches no file'); }
      else if (m[0] === 'dup') { tags += tag('wrn', '&#9888; also in ' + m[1]); }
      else if (m[0] === 'add') { tags += tag('new', 'added'); }
      else if (m[0] === 'move') { tags += tag('', 'moved from ' + m[1]); }
      else if (m[0] === 'gone') { gone = true; tags += tag('del', 'in the saved layers, not in the proposal: ' + m[1]); }
    });
    return '<div class="frow' + (gone ? ' gone' : '') + '"><span class="mono">' + f[0] + '</span>' + tags + '<span class="grow"></span>' +
      (gone ? btn('Keep here', '', 'mini') : '<span class="menu">Move to</span>' + btn('Remove', '', 'mini')) + '</div>';
  }

  function card(l, i, n, reasons) {
    var marks = l[6] || [], isNew = false;
    var tags = marks.map(function (m) { if (m[0] === 'new') { isNew = true; } return tag(m[0], m[1]); }).join('');
    var out = '<div class="card' + (isNew ? ' isnew' : '') + '"><div class="hd"><input class="name" value="' + l[0] + '">' + tags + '<span class="dim small">' + l[1] + '</span><span class="dim small">' + l[2] + ' files</span><span class="grow"></span>' +
      '<span class="chk' + (l[3] ? ' on' : '') + '"><i></i>Pure</span>' + btn('Up', '', i === 0 ? 'off' : '') + btn('Down', '', i === n - 1 ? 'off' : '') + btn('Delete') + '</div>';
    if (reasons) { out += '<div class="why"><b>WHY, ACCORDING TO ' + ASSISTANT.toUpperCase() + '</b>' + l[5] + '</div>'; }
    out += l[4].map(folderRow).join('');
    return out + '<div class="frow"><input class="add" placeholder="Folder, e.g. App/UI/**">' + btn('Add folder', '', 'off') + '</div></div>';
  }

  function editor(kind) {
    var set = SETS[kind], reasons = kind !== 'saved', diffed = !!set.diff;
    var from = '';
    if (reasons) {
      from = '<div class="from"><b>Proposed by ' + ASSISTANT + ' &middot; ' + MODEL + ' from the code' + (diffed ? ' &middot; ' + MODES[kind] : '') + '.</b> ' +
        'The proposal is shown in full, exactly as the assistant gave it. Rename, reorder, add or remove layers, change folders and the pure flag before saving. The reasons are shown during this review only: they are not saved and will not be shown again. Nothing is written until you press Save and check.' +
        (set.note ? '<div style="margin-top:5px">' + set.note + '</div>' : '') +
        (diffed ? '<div class="diffsum"><span>Compared with the saved layers:</span>' + set.diff.map(function (d) { return tag(d[0], d[1]); }).join('') + '</div>' : '') + '</div>';
    }
    var warns = '';
    if (set.warns && set.warns.length) {
      warns = '<div class="warns"><b>&#9888; ' + set.warns.length + (set.warns.length === 1 ? ' warning' : ' warnings') + ' from checking the proposal against the project&rsquo;s files</b>' +
        '<ul>' + set.warns.map(function (w) { return '<li>' + w + '</li>'; }).join('') + '</ul>' +
        'Warnings do not block saving: you can fix them here or save as it is.</div>';
    }
    var n = set.layers.length;
    var loose = '<div class="loose' + (reasons ? ' warned' : '') + '"><h4>' + (reasons ? '<span class="t-orange">&#9888;</span> ' : '') + 'Files in no layer &middot; ' + set.looseN + '</h4><div class="dim small" style="margin-bottom:4px">These files are not checked against the rule. Put their folder into a layer.</div>' +
      set.loose.map(function (f) {
        return '<div class="frow"><span class="mono">' + f[0] + '</span><span class="dim small">' + f[1] + ' files</span><span class="grow"></span><span class="menu">Add to layer</span></div>';
      }).join('') + '</div>';
    return '<div class="veil"><div class="sheet"><div class="top"><h1>Layers</h1>' +
      '<p>A layer is a group of folders. The layers are stacked as in the picture: code may use the layers below its own, never the ones above. The bottom layer is the core of the project and knows nothing of the rest; the top one is what the person sees. A file belongs to the layer whose folder matches it most exactly.</p>' + from + '</div>' +
      '<div class="mid">' + warns + set.layers.map(function (l, i) { return card(l, i, n, reasons); }).join('') + '<div>' + btn('Add a layer') + '</div>' + loose + '</div>' +
      '<div class="foot"><span class="dim small">Saved as audit-rules.json in the project folder, to be committed with the project.' + (reasons ? ' The reasons are not saved.' : '') + '</span><span class="grow"></span>' +
      btn('Open the file') + btn('Cancel', 'close') + btn('Save and check', 'save', 'pri') + '</div></div></div>';
  }

  // ---------- Render and wiring ----------

  var SHEETS = { review: 'first', poor: 'poor', editor: 'saved', reviewagain: 'again', reviewrefine: 'refine' };

  function render() {
    el('states').innerHTML = strip();
    el('nav').innerHTML = nav();
    el('head').innerHTML = head();
    var overlay = SHEETS[state] || state === 'choose';
    var under = overlay ? (layered ? 'saved' : 'none') : state;
    el('body').innerHTML = layered ? layeredScreen(under) : unlayered(under);
    el('sheet').innerHTML = state === 'choose' ? chooser() : SHEETS[state] ? editor(SHEETS[state]) : '';
  }

  function go(action) {
    if (action === 'run') { state = layered ? 'choose' : 'running'; }
    else if (action === 'retry') { state = layered ? 'rerun' : 'running'; }
    else if (action === 'again' || action === 'refine') { mode = action; state = 'rerun'; }
    else if (action === 'cancel') { state = layered ? 'reruncancelled' : 'cancelled'; }
    else if (action === 'manual') { state = 'editor'; }
    else if (action === 'close') { state = layered ? 'saved' : 'none'; }
    else if (action === 'save') { layered = true; state = 'saved'; }
    else if (action === 'finish') { state = layered ? (mode === 'refine' ? 'reviewrefine' : 'reviewagain') : 'review'; }
    render();
  }

  document.addEventListener('click', function (event) {
    var node = event.target;
    while (node && node !== document) {
      if (node.getAttribute) {
        var picked = node.getAttribute('data-state');
        if (picked) {
          for (var i = 0; i < STATES.length; i++) {
            if (STATES[i] && STATES[i][0] === picked) { state = picked; layered = STATES[i][1]; if (STATES[i][3]) { mode = STATES[i][3]; } }
          }
          render();
          return;
        }
        var action = node.getAttribute('data-go');
        if (action) { go(action); return; }
      }
      node = node.parentNode;
    }
  });

  render();
})();
