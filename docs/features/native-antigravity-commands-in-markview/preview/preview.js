(function () {
  "use strict";

  var sel = "ordinary";
  var current = { screen: "run", state: "choose" };

  // ---- Small parts -------------------------------------------------------
  function ic(name, tint) { return '<svg class="ic ' + (tint ? "t-" + tint : "") + '" aria-hidden="true"><use href="#i-' + name + '"/></svg>'; }
  function chip(text, icon, tint, isNew) { return '<span class="chip t-' + (tint || "dim") + (isNew ? " new" : "") + '">' + (icon ? ic(icon) : "") + text + "</span>"; }
  function btn(text, kind, go, off) {
    return '<button type="button" class="btn ' + (kind || "") + '"' + (go ? ' data-go="' + go + '"' : "") + (off ? " disabled" : "") + ">" + text + "</button>";
  }
  function small(text, icon, pro, go) {
    return '<button type="button" class="sb ' + (pro ? "pro" : "") + '"' + (go ? ' data-go="' + go + '"' : "") + ">" + (icon ? ic(icon) : "") + text + "</button>";
  }
  function option(id, title, detail, icon, mark) {
    var on = sel === id;
    return '<button type="button" class="opt" role="radio" data-sel="' + id + '" aria-checked="' + on + '"><span class="dot"></span><span><strong>' +
      ic(icon) + title + (mark ? "<em>" + mark + "</em>" : "") + "</strong><small>" + detail + "</small></span></button>";
  }
  function choice(scope, readOnly) {
    return '<div class="choice new" role="radiogroup" aria-label="How ' + scope + ' runs">' +
      option("ordinary", "Ordinary Antigravity", "The way it runs today.", "cpu") +
      option("swarm", "Native Swarm", "Several named workers share a board. Uses more of your quota." +
        (readOnly ? " Workers only read the project." : "") + " Applies to " + scope + " only.", "swarm", "Preview") + "</div>";
  }
  function attention(tint, icon, title, body) {
    return '<section class="card ' + tint + ' new"><div class="att">' + ic(icon, tint) + '<div class="stack"><h3>' + title + "</h3>" + body + "</div></div></section>";
  }
  function need(tint, title, text) { return '<div class="need t-' + tint + '"><b>' + title + "</b><span>" + text + "</span></div>"; }

  var reasons = {
    unsupported: ["Swarm is not supported here", "The installed Antigravity client does not offer /swarm, so nothing was sent."],
    rejected: ["Antigravity rejected the Swarm launch", "Antigravity answered: Swarm is not available for this account."],
    unconfirmed: ["Swarm launch was not confirmed", "/swarm was sent, but Antigravity did not confirm that it started. MarkView has not recorded a Swarm launch."]
  };

  // ---- The window around every screen ------------------------------------
  function tool(icon, on) { return '<span class="tool ' + (on ? "on" : "") + '">' + ic(icon) + "</span>"; }
  function shell(o) {
    var files = [["folder", "docs", 0], ["folder", "features", 1], ["doc", "overview.md", 2], ["folder", "research", 1], ["doc", "2026-12-24-search-speed.md", 2],
      ["doc", "antigravity-audit.md", 1], ["folder", "Sources", 0], ["folder", "Search", 1], ["folder", "Views", 1], ["folder", "Tests", 0], ["doc", "README.md", 0]];
    var tabs = [["doc", "overview.md"], ["plane", "Cockpit"], ["doc", "2026-12-24-search-speed.md"], ["doc", "antigravity-audit.md"]];
    return '<div class="titlebar"><i></i><i></i><i></i><span>MarkView — Fieldnotes</span></div>' +
      '<div class="toolbar"><div class="group">' + tool("left", true) + tool("rect", true) + tool("right", !!o.right) + '</div><span class="badge"><b></b>Fieldnotes</span><span class="spacer"></span>' +
      '<div class="group opt-tools">' + tool("scan") + tool("list") + tool("plane", o.tab === "Cockpit") + tool("globe") + tool("term", !!o.terminal) + tool("dots") + "</div>" +
      tool("search") + tool("plus") + '<span class="badge">' + ic("spark", "accent") + "Antigravity</span></div>" +
      '<div class="cols"><aside class="side"><div class="switcher"><span class="on">' + ic("folder") + "Files</span><span>" + ic("list") + "Issues</span></div>" +
      files.map(function (f) { return '<div class="file d' + f[2] + (f[1] === o.tab ? " on" : "") + '">' + ic(f[0]) + f[1] + "</div>"; }).join("") + "</aside>" +
      '<div class="center"><div class="tabs"><span>' + ic("house") + "</span>" +
      tabs.filter(function (t) { return t[1] === o.tab || t[1] === "overview.md" || t[1] === "Cockpit"; }).map(function (t) {
        return '<span class="' + (t[1] === o.tab ? "on" : "") + '">' + ic(t[0]) + t[1] + ic("x") + "</span>";
      }).join("") + '</div><div class="scroll">' + o.body + "</div>" + (o.bar || "") + "</div>" +
      (o.right ? '<aside class="right">' + o.right + "</aside>" : "") + "</div>" + (o.sheet ? '<div class="veil">' + o.sheet + "</div>" : "");
  }
  function terminal(title, text) {
    return '<div class="panelhead">' + ic("term", "accent") + title + '</div><pre class="term" tabindex="0" aria-label="Agent terminal">' + text + "</pre>";
  }
  function swarmTerm(task, workers, board) {
    var text = '<span class="t-cyan">&gt; /swarm ' + task + '</span>\n\n<span class="t-green">Swarm started</span> · ' + workers.length + " workers\n\n" +
      workers.map(function (w) { return "  " + (w[0] + "            ").slice(0, 12) + '<span class="t-' + (w[1] === "done" ? "green" : "yellow") + '">' + w[1] + "</span>"; }).join("\n");
    if (board) {
      text += '\n\n<span class="t-cyan">&gt; /swarm board</span>\n\n' + workers.map(function (w) {
        return (w[1] === "done" ? "[x] " : "[ ] ") + w[2] + '\n    <span class="t-dim">' + w[0] + "</span>";
      }).join("\n");
    }
    return text + '\n\n<span class="t-dim">&gt; </span>▏';
  }

  // ---- Cockpit: the run --------------------------------------------------
  var steps = ["Check the search baseline", "Split the index by module", "Migrate the result views", "Update the search tests", "Final verification"];
  var workers = [["list-views", "working", "Move the result list to the module index"], ["preview", "working", "Move the result preview"], ["keyboard", "done", "Keep keyboard navigation unchanged"]];
  var swarmChip = chip("Swarm · confirmed 14:32", "swarm", "purple", true);

  function runCard(state) {
    var next, title;
    if (state === "choose" || state === "next") {
      var n = state === "next" ? 4 : 3;
      next = sel === "swarm" ? "run/starting" : "run/ordinary";
      title = "Step " + n + " — " + steps[n - 1] + " is ready to start";
      return attention("accent", "play", title, "<p>" + (n === 4 ? "Step 3 used Swarm. That choice does not carry over to this step." : "This step may delegate work, so it can also run as a Swarm.") + "</p>" +
        choice("this attempt") + '<div class="row">' + btn(sel === "swarm" ? "Start step " + n + " with Swarm" : "Start step " + n, "pro", next) + "</div>");
    }
    if (state === "starting") {
      return attention("accent", "swarm", "Starting Swarm for step 3", '<div class="row"><span class="spin"></span>/swarm was sent. Waiting for Antigravity to confirm the start…</div>');
    }
    if (reasons[state]) {
      return attention("orange", "warn", "Step 3 — " + reasons[state][0], "<p>" + reasons[state][1] + "</p>" +
        need("orange", "Needed to continue", "Choose whether this attempt continues in ordinary Antigravity. It does not switch on its own.") +
        '<div class="row">' + btn("Continue in ordinary Antigravity", "pro", "run/ordinary") + btn("End run") + "</div>");
    }
    if (state === "waiting") {
      return attention("orange", "swarm", "Step 3 is not finished yet: 1 worker is still running", "<p>The agent reported the step as done. Cockpit marks it passed only when all Swarm work is accounted for.</p>");
    }
    var kept = '<div class="row t-green" style="font-size:11px">' + ic("ok") + "Completed work preserved: 2 passed steps</div>";
    var procs = '<div><b class="t-red" style="font-size:11px">Surviving Swarm processes:</b><div class="procs">agy (process 48211)<br>└ 2 child processes (48230, 48234)</div></div>';
    var retryOff = btn("Retry step 3", "", "", true);
    if (state === "interrupted") {
      return attention("red", "bolt", "Step 3 — " + steps[2] + " was interrupted", "<p>Swarm workers may still be changing files in the approved checkout.</p>" + kept + procs +
        need("orange", "Needed to continue", "Stop the workers. Retry opens after Cockpit verifies that their processes have exited. Unfinished worker work is lost.") +
        '<div class="row">' + btn("Stop workers", "stop", "run/stopping") + retryOff + "</div>");
    }
    if (state === "stopping") {
      return attention("orange", "stop", "Step 3 — stopping the Swarm workers", '<div class="row"><span class="spin"></span>Ending the session and checking that every process has exited…</div>' + procs +
        '<div class="row">' + btn("Stopping…", "stop", "", true) + retryOff + "</div>");
    }
    if (state === "stopfailed") {
      return attention("red", "no", "Step 3 — the workers could not be confirmed as stopped", "<p>Cockpit asked the session to end, but could not verify that process 48234 has exited.</p>" + kept +
        need("red", "Retry is blocked", "A worker may still be writing to the approved checkout. Only a verified process exit opens retry.") +
        '<div class="row">' + btn("Stop workers", "stop", "run/stopping") + retryOff + "</div>");
    }
    if (state === "changes") {
      return attention("orange", "doc", "Step 3 — checking what the interrupted attempt left behind", '<div class="row t-green">' + ic("ok") + 'All Swarm processes have exited.</div><div class="row"><span class="spin"></span>Recording partial changes in the approved checkout…</div><div class="row">' + retryOff + "</div>");
    }
    if (state === "retry") {
      return attention("orange", "bolt", "Step 3 — ready to retry", '<div class="row t-green">' + ic("ok") + 'All Swarm processes have exited.</div><div><b>Partial changes recorded: 3 files</b><div class="procs">Sources/Views/ResultList.swift<br>Sources/Views/ResultRow.swift<br>Sources/Views/ResultPreview.swift</div></div><p>The previous Swarm choice does not apply to the new attempt.</p>' +
        choice("this attempt") + '<div class="row">' + btn(sel === "swarm" ? "Retry step 3 with Swarm" : "Retry step 3", "pro", sel === "swarm" ? "run/starting" : "run/ordinary") + btn("Skip to step 4") + btn("Edit plan &amp; continue") + btn("End run") + "</div>");
    }
    return "";
  }

  function dial(label, value, part) {
    return '<div><svg viewBox="0 0 80 52" aria-hidden="true"><path d="M10 46a30 30 0 0 1 60 0" fill="none" stroke="#3a404c" stroke-width="5"/><path d="M10 46a30 30 0 0 1 60 0" fill="none" stroke="#569cd6" stroke-width="5" pathLength="100" stroke-dasharray="' + part + ' 100"/><text x="40" y="45" text-anchor="middle">' + value + "</text></svg>" + label + "</div>";
  }
  function runScreen(state) {
    var after = state === "next", cur = after ? 3 : 2;
    var going = ["starting", "swarm", "board", "waiting", "ordinary"].indexOf(state) >= 0;
    var broken = ["interrupted", "stopping", "stopfailed", "changes", "retry"].indexOf(state) >= 0;
    var swarmOn = ["swarm", "board", "waiting"].indexOf(state) >= 0;
    var phase = going ? chip("Running", "play", "accent") : broken ? chip("Interrupted", "bolt", "orange") : chip("Needs you", "hand", "orange");
    var path = steps.map(function (s, i) {
      var st = i < cur ? "passed" : i > cur ? "" : going ? "running" : broken ? "interrupted" : "asks";
      return '<div class="wp ' + st + (i === cur ? " cur" : "") + (i > 0 && i <= cur ? " flown" : "") + '"><div class="plane">' + (i === cur ? ic("plane") : "") + '</div><div class="mk">' + (st === "passed" ? "✓" : st === "interrupted" ? ic("bolt") : i + 1) + "</div>" + s + "</div>";
    }).join("");
    var strip = going
      ? '<div class="card"><div class="row">' + ic("cpu", "accent") + '<b>Step 3 of 5 · ' + steps[2] + "</b>" + chip("Antigravity · default model", "cpu") + (swarmOn ? swarmChip : "") + '<span class="spacer"></span>' + btn("Show agent terminal", "", state === "swarm" ? "run/board" : "") +
        '</div><div style="margin:5px 0 0 21px;font-size:11px">Working for 6 min <span class="dim">· Last sign of life 8 s ago</span></div>' +
        (swarmOn ? '<div class="dim new" style="margin:3px 0 0 21px">For native status and the board, type /swarm board in the agent terminal.</div>' : "") + "</div>"
      : '<div class="card dim">No step is running.</div>';
    var history = "";
    if (broken) { history = '<div class="hist"><b class="dim">Attempt &amp; recovery history (1)</b><div>' + ic("bolt", "orange") + '<span class="new">Interrupted attempt · Swarm<br><span class="dim">' + (state === "retry" || state === "changes" ? "Workers stopped; process exit verified." : "Worker exit not verified.") + "</span></span></div></div>"; }
    if (after) { history = '<div class="hist"><div>' + ic("ok", "green") + '<span class="new">Attempt 1 (passed) · Swarm<br><span class="dim">All 3 workers accounted for before the step passed.</span></span></div></div>'; }
    var body = '<div class="page"><div><div class="h"><h2>Make project search fast on large folders</h2>' + phase + '</div><div class="dim" style="font-size:12px;margin-top:6px">Step ' + (cur + 1) + ' of 5 · started 14:05 · ' + (going ? "running" : "ran") + ' for 33 min</div><div class="bar"><i style="width:' + cur * 20 + '%"></i></div><div class="dim">Agents worked 28 min of 2 h · Fix cycles 1 of 3</div></div>' +
      runCard(state) +
      '<div><h3 class="sec">Cockpit</h3><div class="dim">Real readings and live telemetry of this run. Hover a dial to see what it measures.</div></div>' +
      '<div class="glass dials">' + dial("Steps passed", cur + "/5", cur * 20) + dial("Agent time", "28m", 23) + dial("Fix cycles", "1/3", 33) + dial("Refusals", "0", 0) + "</div>" +
      '<div class="path">' + path + "</div>" + strip +
      '<div class="two"><div class="glass"><div class="lab">SWITCHES</div><div class="sw"><i></i>Fix bugs</div><div class="sw off"><i></i>Deploy</div><div class="sw"><i></i>Supervisor answers</div></div><div class="glass"><div class="lab">RADIO</div><p style="margin:8px 0 0;color:#aaa">No questions to the supervisor in this run.</p></div></div>' +
      '<div><div class="seg"><span>Timeline</span><span class="on">Steps</span><span>Questions</span><span>Findings</span></div></div>' +
      '<div class="card"><div class="row">' + ic(after ? "ok" : broken ? "bolt" : "play", after ? "green" : broken ? "orange" : "accent") + '<b style="font-size:13px">3. ' + steps[2] + '</b><span class="spacer"></span>' + chip("Antigravity · default model", "cpu") + '</div><p style="margin-top:6px">Move the result list, row and preview to the module index. Keep keyboard navigation unchanged.</p>' + history + "</div></div>";
    var right = "";
    if (state === "board") { right = terminal("Antigravity · Step 3", swarmTerm("Move the result views to the module index", workers, true)); }
    if (state === "ordinary") { right = terminal("Antigravity · Step 3", '<span class="t-cyan">&gt; Move the result views to the module index</span>\n\nReading Sources/Views/ResultList.swift\nReading Sources/Search/ModuleIndex.swift\n\n<span class="t-dim">Working…</span>'); }
    return shell({ tab: "Cockpit", body: body, right: right, terminal: !!right });
  }

  // ---- Cockpit: the plan -------------------------------------------------
  function planScreen(state) {
    var shipped = state === "eligible";
    var can = chip("Swarm can be chosen at start", "swarm", "purple", true);
    var cannot = chip("No Swarm: delegation is off", "swarm", "dim", true);
    var data = [["shield", "Prerequisite check", "Measure search time on the sample folder.", cannot], ["hammer", "Work", "Split the search index so that each module loads on its own.", cannot],
      ["hammer", "Work", "Move the result list, row and preview to the module index.", can], ["hammer", "Work", "Cover module loading and keyboard navigation with tests.", can], ["flag", "Final verification", "Measure again and compare with the baseline.", cannot]];
    var body = '<div class="page"><div class="h"><h2>Make project search fast on large folders</h2>' + chip("Plan", "list", "accent") + '</div><div><h3 class="sec">Steps</h3><div class="dim">Cockpit runs them in order. Choose a step to edit it.</div></div>' +
      data.map(function (d, i) {
        return '<div class="rail"><span class="num">' + (i + 1) + '</span><div class="card step"><div class="row">' + ic(d[0], "accent") + "<strong>" + steps[i] + '</strong><span class="spacer"></span>' + chip("Antigravity · default model", "cpu", "accent") + ic("down", "dim") + '</div><div class="row" style="margin:8px 0 6px">' + chip(d[1], d[0]) + (shipped ? d[3] : "") + "</div><p>" + d[2] + "</p></div></div>";
      }).join("") +
      '<div class="card"><div class="dim">Agent time up to 2 h · up to 3 fix cycles · no deployment</div>' + (shipped ? '<p class="new" style="margin:8px 0">Approving the plan does not choose Swarm. You choose it for each step attempt.</p>' : "") +
      '<div class="row" style="margin-top:8px"><span class="dim">Cockpit starts at the first step current evidence does not support.</span><span class="spacer"></span>' + btn("Review and approve", "pro big", "run/" + (shipped ? "choose" : "ordinary")) + "</div></div></div>";
    return shell({ tab: "Cockpit", body: body });
  }

  // ---- Research ----------------------------------------------------------
  var readers = [["indexing", "working", "How the index is built and loaded"], ["queries", "working", "Where a query spends its time"], ["interface", "done", "What the result views load"]];
  function report(kind) {
    var head = "<h1>Why is project search slow on large folders?</h1>";
    if (kind !== "done") { return '<div class="doc">' + head + '<p class="t-dim">Research is in progress. Findings appear here.</p></div>'; }
    return '<div class="doc">' + head + '<p>Loading the whole index before the first result is the main cost. The result views add a second, smaller one.</p><h2>Findings</h2><p><span class="tag">Project fact</span><br>The index is read in full before a query starts. <code>Sources/Search/Index.swift</code></p><p><span class="tag">Project fact</span><br>Every result row loads its preview at once. <code>Sources/Views/ResultRow.swift</code></p><p><span class="tag">AI inference</span><br>Loading the index by module should help most on folders with many modules.</p><p><span class="tag">Open assumption</span><br>Most searches need results from one or two modules.</p><h2>Where the findings disagree</h2><p>Two readings rank the preview cost differently. A measurement on a large folder would settle it.</p><h2>Recommendations</h2><p>Split the index by module first, then load previews on demand.</p></div>';
  }
  function researchSheet(offer) {
    return '<section class="sheet" aria-label="New Research"><h2>' + ic("books") + 'New Research<span class="spacer"></span>' + ic("mic") + '</h2><div class="dim">Ask an open analytical question. The AI studies the repository (and the web when useful) and saves a research report with findings, recommendations and sources that you can deepen later.</div><div class="area">Why is project search slow on large folders, and what should we change first?</div><div class="row" style="font-size:11px">Documents / folders: <span class="dim">the whole repository</span>' + btn("Add…") + '</div><div class="row" style="font-size:11px">Save as:<span class="fld">docs/research/2026-12-24-search-speed.md</span></div><div class="check">Disable web search for this repository</div>' +
      (offer ? choice("this research", true) : "") + '<div class="row end">' + btn("Cancel") + btn(offer && sel === "swarm" ? "Start Research with Swarm" : "Start Research", "pro", offer && sel === "swarm" ? "research/starting" : "research/ordinary") + "</div></section>";
  }
  function followSheet() {
    return '<section class="sheet" aria-label="Continue or deepen research"><h2>' + ic("books") + 'Continue / Deepen Research</h2><div class="dim">2026-12-24-search-speed.md</div><div class="dim">The AI reads the document as it is saved (with your edits) and appends its answer as a new dated section.</div><div class="area short">How would other index formats change the loading time?</div><div class="check">Disable web search for this repository</div>' + choice("this follow-up", true) + '<div class="row end">' + btn("Cancel", "", "research/done") + btn(sel === "swarm" ? "Continue with Swarm" : "Continue", "pro", sel === "swarm" ? "research/starting" : "research/ordinary") + "</div></section>";
  }
  function researchScreen(state) {
    var sheet = state === "absent" || state === "choose" ? researchSheet(state === "choose") : state === "follow" ? followSheet() : "";
    var bar = "", right = "", title = "<strong>Why is project search slow on large folders?</strong>";
    var cancel = '<span class="spacer"></span>' + small("Cancel", "stop");
    if (state === "starting") { bar = '<div class="line new"><span class="spin"></span>0:04 ' + title + '<span class="dim">· Waiting for Antigravity to confirm Swarm…</span>' + cancel + "</div>"; }
    if (state === "ordinary") { bar = '<div class="line"><span class="spin"></span>0:42 ' + title + '<span class="dim">· Reading Sources/Search</span>' + cancel + "</div>"; }
    if (state === "running") {
      bar = '<div class="line"><span class="spin"></span>2:16 ' + title + chip("Swarm", "swarm", "purple", true) + '<span class="dim new">· 2 of 3 workers still reading</span>' + cancel + "</div>";
      right = terminal("Antigravity · Research", swarmTerm("Research why project search is slow. Read only.", readers, true));
    }
    if (reasons[state]) { bar = '<div class="line new">' + ic("warn", "orange") + '<span class="msg"><strong>' + reasons[state][0] + ".</strong> " + reasons[state][1] + "</span>" + small("Continue in ordinary Antigravity", "", true, "research/ordinary") + small("Dismiss", "", false, "research/choose") + "</div>"; }
    if (state === "done" || state === "follow") { bar = '<div class="line">' + ic("books", "accent") + '<b>Research</b><span class="t-green">complete</span><span class="dim">· select text and use ✦ › Revise With Comment to have the AI rework a passage</span><span class="spacer"></span>' + small("Continue / Deepen…", "doc", true, "research/follow") + "</div>"; }
    var overview = state === "absent" || state === "choose";
    return shell({ tab: overview ? "overview.md" : "2026-12-24-search-speed.md", body: overview ? overviewDoc() : report(state === "done" || state === "follow" ? "done" : "run"), bar: bar ? '<div class="rbar">' + bar + "</div>" : "", sheet: sheet, right: right, terminal: !!right });
  }

  // ---- Specification review ----------------------------------------------
  function overviewDoc() {
    return '<div class="doc"><h1>Faster project search</h1><h2>Problem</h2><p>On large folders the first search result takes several seconds to appear.</p><h2>Scope</h2><p>Load the search index by module. Keep the result list, the preview and keyboard navigation as they are for the person.</p><h2>Requirements</h2><p>REQ-001 Load the index by module<br>REQ-002 Show the first results while the rest load</p></div>';
  }
  function reviewScreen(state) {
    var working = state === "starting" || state === "running" || state === "ordinary";
    var text = { starting: "Waiting for Antigravity to confirm Swarm…", running: "Swarm is reviewing the specification: 2 of 3 workers still reading…", ordinary: "Reviewing the specification from every perspective — about a minute…" }[state];
    var panel = '<div class="panelhead">' + ic("spark", "accent") + 'Faster project search</div><div class="scroll"><div class="fp compact"><div class="stages"><span>Explore</span><span>Define</span><span class="on">Review</span><span>Build</span></div><div class="dim" style="font-size:10px">Is the specification complete, consistent and ready?</div>';
    if (working) { panel += '<div class="row ' + (state === "ordinary" ? "" : "new") + '"><span class="spin"></span>' + text + "</div>"; }
    else if (reasons[state]) { panel += '<div class="box new"><h4 class="row">' + ic("warn", "orange") + reasons[state][0] + "</h4>" + reasons[state][1] + '<div class="row">' + small("Continue in ordinary Antigravity", "", true, "review/ordinary") + small("Dismiss", "", false, "review/choose") + "</div></div>"; }
    else {
      if (state === "choose") { panel += choice("this review", true); }
      panel += '<div class="row end">' + small(state === "choose" && sel === "swarm" ? "Run review with Swarm" : "Run review", "spark", true, state === "choose" && sel === "swarm" ? "review/starting" : state === "done" ? "review/choose" : "review/ordinary") + "</div>";
    }
    if (state === "done") {
      panel += '<div class="box"><h4>Review</h4><div class="row">Edge case<span class="spacer"></span>1</div><div class="row">Contradiction<span class="spacer"></span>1</div></div>' +
        [["HIGH", "CONTRADICTION", "F-001", "The two requirements order results differently", "REQ-001 returns results by module. REQ-002 expects one ranked list.", "product · engineering"], ["MEDIUM", "EDGE CASE", "F-002", "A module that fails to load has no defined result", "The specification does not say what the person sees when one part of the index is unreadable.", "quality"]].map(function (f) {
          return '<div class="box"><div class="row"><b class="t-' + (f[0] === "HIGH" ? "red" : "orange") + '">' + f[0] + '</b><span class="dim" style="font-size:9px">' + f[1] + '</span><span class="spacer"></span><span class="dim" style="font-size:9px">' + f[2] + "</span></div><h4>" + f[3] + "</h4>" + f[4] + '<span class="t-cyan" style="font-size:9px">' + f[5] + '</span><div class="row">' + small("Decide for me", "spark") + small("Resolve", "", true) + small("Discuss") + "</div></div>";
        }).join("");
    } else { panel += '<div class="box"><h4>Review</h4><span class="dim" style="font-size:10px">No review yet.</span></div>'; }
    panel += "</div></div>";
    if (state === "running") {
      panel = '<div style="flex:none;height:215px;display:flex;flex-direction:column">' + panel + '</div><div style="flex:1;min-height:0;display:flex;flex-direction:column;border-top:1px solid var(--border)">' + terminal("Antigravity · Review", swarmTerm("Review the specification. Read only.", [["product", "working", "Check the goal and scope"], ["engineering", "working", "Check feasibility and contradictions"], ["quality", "done", "Check edge cases"]], true)) + "</div>";
    }
    return shell({ tab: "overview.md", body: overviewDoc(), right: panel, terminal: state === "running" });
  }

  // ---- The command audit, a Markdown document of the project --------------
  function table(head, rows) {
    return '<div class="tw"><table><thead><tr>' + head.map(function (h) { return "<th>" + h + "</th>"; }).join("") + "</tr></thead><tbody>" + rows.map(function (r) { return "<tr>" + r.map(function (c) { return "<td>" + c + "</td>"; }).join("") + "</tr>"; }).join("") + "</tbody></table></div>";
  }
  function auditScreen(state) {
    var none = "Not included", tbd = "To verify";
    var fam = { pending: [["Research and review", tbd, "No workflow has been checked end to end."], ["Cockpit steps", tbd, "No Swarm run has been checked end to end."]],
      approved: [["Research and review", none, "These workflows run in the background and do not expose the native board."], ["Cockpit steps", "Included", "End-to-end verification passed."]],
      none: [["Research and review", none, "These workflows run in the background and do not expose the native board."], ["Cockpit steps", none, "Some workers ran outside the session’s process tree. The forced-stop rule must be revisited first."]] }[state];
    var flows = state === "pending" ? [tbd, tbd, tbd, tbd] : ["Confirmed", "Confirmed", "Not confirmed", "No"];
    var owner = state === "pending" ? ["Pending", "Pending", "Pending"] : ["Approved", "Approved", "Leave to the CLI"];
    var tree = { pending: "To verify, including detached processes and a MarkView or terminal crash.", approved: "Confirmed, including detached processes and a MarkView or terminal crash.", none: "Not confirmed: a detached worker was found outside the tree." }[state];
    var body = '<div class="doc new"><h1>Antigravity command audit</h1><p>Inspected client: <code>agy</code> 1.5.25. Sources: local help and changelog, official documentation, MarkView source.</p><h2>Swarm in this release</h2>' + table(["Workflow family", "Outcome", "Reason"], fam) +
      "<h2>Swarm checks by workflow</h2>" + table(["Workflow", "Read-only and access limits", "Result in existing interface", "Native status and board", "Offers Swarm"], [["New Research"].concat(flows), ["Continue / Deepen"].concat(flows), ["Specification review"].concat(flows)]) +
      "<p><br><b>Workers inside the <code>agy</code> process tree:</b> " + tree + "</p><h2>Shortlist for owner approval</h2>" + table(["", "Native command", "Entry point", "Benefit", "Compatibility", "Owner decision"], [
        ["1", "<code>conversations list</code>", "Session recovery", "Find an earlier session to resume", "Launch profile to verify", owner[0]], ["2", "<code>mcp enable</code>, <code>mcp disable</code>", "MCP settings", "Replace direct configuration edits", "Launch profile to verify", owner[1]], ["3", "<code>changelog</code>", "Release diagnostics", "Show what changed in the client", "Launch profile to verify", owner[2]]]) +
      "<h2>Command inventory</h2>" + table(["Capability", "MarkView today", "Evidence"], [
        ["<code>/goal</code>", "Feature handoffs, bug fixes and goals sent through <code>markview_agent_send</code>", "Verified in source"], ["<code>/usage</code>", "Quota, in a separate print run", "Verified in source"], ["<code>agy models</code>", "Account models", "Verified in source"], ["<code>agy mcp list / add / remove</code>", "MCP registration", "Verified in source"], ["<code>--continue</code>", "Resuming a terminal session", "Verified in source"],
        ["<code>/swarm</code>, <code>/swarm board</code>", "No path today. Delegation is requested through <code>invoke_subagent</code>", "Documented; in the local changelog"], ["<code>/run-workflow</code>", "No path today", "Script approval depends on the permission preset"], ["<code>/plan</code>, <code>/grill-me</code>", "Specification and planning to be compared", "To verify"], ["<code>/diff</code>, <code>/tasks</code>", "Review and progress to be compared", "To verify"], ["<code>--conversation</code>", "Session recovery to be compared", "To verify"]]) + "</div>";
    return shell({ tab: "antigravity-audit.md", body: body });
  }

  // ---- Screens and states -------------------------------------------------
  var failNote = " Причина показана сразу; обычный Antigravity запускается только по отдельному нажатию. Текст причины условный.";
  var conditional = " Экран возможен, только если аудит подтвердит все три условия для этого процесса.";
  var screens = {
    run: { title: "Cockpit: запуск", render: runScreen, states: [
      ["choose", "Выбор", "Очередь дошла до шага, где разрешено делегирование. Выбор действует на одну попытку, по умолчанию стоит обычный Antigravity. Предположение превью: Cockpit ждёт выбора перед каждым подходящим шагом; для запусков без присмотра это нужно решить."],
      ["starting", "Запуск Swarm", "Команда отправлена, но успех ещё не записан: MarkView ждёт нативного подтверждения."],
      ["swarm", "Swarm работает", "После подтверждения у шага появляется метка Swarm. «Show agent terminal» уже есть в продукте; нового действия для открытия сессии нет."],
      ["board", "Нативная доска", "Доска видна в существующем терминале по команде /swarm board, MarkView её не рисует. Вид вывода Antigravity условный."],
      ["waiting", "Ждём воркеров", "Агент сообщил о завершении, но шаг не считается пройденным, пока работа всех воркеров не учтена."],
      ["next", "Следующий шаг", "Шаг 3 пройден через Swarm. Для шага 4 выбор снова стоит на обычном Antigravity."],
      ["ordinary", "Обычный путь", "Попытка без выбора Swarm идёт как сегодня. Так же выглядит Cockpit, если Swarm для него не вошёл в релиз."],
      ["unsupported", "Не поддерживается", "Клиент не умеет /swarm." + failNote],
      ["rejected", "Отклонено", "Antigravity отказал в запуске." + failNote],
      ["unconfirmed", "Не подтверждено", "Подтверждение не пришло." + failNote + " Открытый вопрос: Swarm мог всё же стартовать; нужно ли проверять его процессы до обычного запуска?"],
      ["interrupted", "Прервано", "Повтор закрыт, пока живы процессы Swarm. Они завершаются только по кнопке «Stop workers»."],
      ["stopping", "Остановка", "Cockpit завершает дерево процессов и проверяет выход каждого."],
      ["stopfailed", "Выход не подтверждён", "Повтор остаётся закрытым, подтвердить остановку вручную нельзя. Что ещё доступно оператору в этом случае, спецификация пока не решила; показана только повторная остановка."],
      ["changes", "Учёт изменений", "Процессы завершены, но повтор откроется только после учёта частичных изменений. Способ учёта в спецификации не описан; здесь он автоматический."],
      ["retry", "Повтор разрешён", "Выход проверен, изменения учтены. Для новой попытки Swarm нужно выбрать заново."]] },
    plan: { title: "Cockpit: план", render: planScreen, states: [
      ["eligible", "Swarm доступен", "Метки показывают, где Swarm можно будет выбрать, а где нельзя и почему. Одобрение плана не выбирает Swarm. Метки в плане — предложение превью, спецификация их не требует."],
      ["absent", "Swarm не вошёл", "Проверка для Cockpit не пройдена: план выглядит как сегодня. Причина записана в аудите."]] },
    research: { title: "Исследование", render: researchScreen, states: [
      ["choose", "Выбор", "New Research с выбором для текущего запуска." + conditional + " Сейчас исследования идут в фоне с отключёнными slash-командами, поэтому список может оказаться пустым."],
      ["absent", "Не в списке", "Процесс не прошёл хотя бы одно из трёх условий: окно остаётся таким, как сегодня, без упоминания Swarm."],
      ["starting", "Запуск Swarm", "Строка под редактором ждёт нативного подтверждения." + conditional],
      ["running", "Swarm работает", "Ход виден в строке под редактором, статус и доска — в нативной сессии этого запуска. Доступна ли такая сессия, должен показать аудит; вид терминала условный."],
      ["done", "Результат", "Выводы воркеров сведены в обычный отчёт исследования, расхождения между ними названы отдельно."],
      ["follow", "Продолжение", "Continue / Deepen — отдельный запуск со своим выбором." + conditional],
      ["ordinary", "Обычный путь", "Без выбора Swarm исследование идёт как сегодня."],
      ["unsupported", "Не поддерживается", "Клиент не умеет /swarm." + failNote],
      ["rejected", "Отклонено", "Antigravity отказал в запуске." + failNote],
      ["unconfirmed", "Не подтверждено", "Подтверждение не пришло." + failNote]] },
    review: { title: "Ревью спецификации", render: reviewScreen, states: [
      ["choose", "Выбор", "Выбор стоит рядом с существующей кнопкой «Run review»." + conditional],
      ["absent", "Не в списке", "Условия не подтверждены: панель ревью остаётся такой, как сегодня."],
      ["starting", "Запуск Swarm", "MarkView ждёт нативного подтверждения." + conditional],
      ["running", "Swarm работает", "Панель показывает ход, нативная доска видна в терминале. Доступ к ней должен подтвердить аудит; вид вывода условный."],
      ["done", "Результат", "Находки воркеров сведены в обычные карточки ревью."],
      ["ordinary", "Обычный путь", "Без выбора Swarm ревью идёт как сегодня."],
      ["unsupported", "Не поддерживается", "Клиент не умеет /swarm." + failNote],
      ["rejected", "Отклонено", "Antigravity отказал в запуске." + failNote],
      ["unconfirmed", "Не подтверждено", "Подтверждение не пришло." + failNote]] },
    audit: { title: "Аудит команд", render: auditScreen, states: [
      ["pending", "До проверки", "Аудит показан как обычный Markdown-документ проекта. Имя файла, порядок шорт-листа и формулировки условные. Экраны дополнительных действий появятся после утверждения списка владельцем."],
      ["approved", "Swarm только в Cockpit", "Возможный исход, не результат проверки: Cockpit прошёл, список исследований и ревью пуст, владелец утвердил два действия."],
      ["none", "Без Swarm", "Тоже допустимый исход: ни одно семейство не прошло проверку, причины записаны."]] }
  };

  var win = document.getElementById("window"), nav = document.getElementById("screens"), bar = document.getElementById("states");

  function draw(keepScroll) {
    var old = win.querySelector(".center .scroll"), top = keepScroll && old ? old.scrollTop : 0;
    win.innerHTML = screens[current.screen].render(current.state);
    var now = win.querySelector(".center .scroll");
    if (now) { now.scrollTop = top; }
  }
  function show(screen, state) {
    if (!screens[screen]) { screen = "run"; }
    var found = screens[screen].states.filter(function (s) { return s[0] === state; })[0] || screens[screen].states[0];
    current = { screen: screen, state: found[0] };
    sel = "ordinary";
    nav.innerHTML = Object.keys(screens).map(function (k) { return '<button type="button" data-go="' + k + "/" + screens[k].states[0][0] + '"' + (k === screen ? ' aria-current="page"' : "") + ">" + screens[k].title + "</button>"; }).join("");
    bar.innerHTML = screens[screen].states.map(function (s) { return '<button type="button" data-go="' + screen + "/" + s[0] + '" aria-pressed="' + (s[0] === found[0]) + '">' + s[1] + "</button>"; }).join("");
    document.getElementById("note").textContent = found[2];
    draw(false);
  }
  function fromHash() { var p = location.hash.slice(1).split("/"); show(p[0], p[1]); }

  document.addEventListener("click", function (event) {
    var target = event.target.closest("[data-sel], [data-go]");
    if (!target || target.disabled) { return; }
    if (target.dataset.sel) {
      sel = target.dataset.sel;
      draw(true);
      win.querySelector('[data-sel="' + sel + '"]').focus({ preventScroll: true });
      return;
    }
    var go = target.dataset.go, inBar = bar.contains(target) || nav.contains(target);
    if (location.hash.slice(1) === go) { fromHash(); } else { location.hash = go; fromHash(); }
    if (inBar) {
      var same = document.querySelector('.review [data-go="' + go + '"]');
      if (same) { same.focus({ preventScroll: true }); }
    }
  });
  document.getElementById("mark").addEventListener("click", function () {
    var on = document.body.classList.toggle("hl");
    this.setAttribute("aria-pressed", String(on));
  });
  window.addEventListener("hashchange", function () {
    if (location.hash.slice(1) !== current.screen + "/" + current.state) { fromHash(); }
  });
  fromHash();
})();
