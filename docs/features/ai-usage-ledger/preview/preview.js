// The AI Usage screen of the preview: every figure is a sum over the made-up ledger of preview-data.js.
(function () {
  "use strict";

  var L = window.LEDGER;
  var screen = document.getElementById("screen");
  var windowBox = document.querySelector(".window");

  var DIMENSIONS = [
    ["work", "Type of work"], ["project", "Project"], ["task", "Task"], ["model", "Model"],
    ["assistant", "Assistant"], ["operation", "Operation"], ["source", "Started from"]
  ];
  var PERIODS = [["today", "Today"], ["7", "7 days"], ["30", "30 days"], ["month", "This month"], ["all", "All"]];
  var MEASURES = [["tokens", "Tokens"], ["requests", "Requests"], ["time", "Time"]];
  var STEPS = [["day", "Day"], ["week", "Week"], ["month", "Month"]];
  var MONTHS = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];
  var SERIES = ["var(--series-1)", "var(--series-2)", "var(--series-3)", "var(--series-4)", "var(--series-5)",
                "var(--series-6)", "var(--series-7)"];
  var OTHER = "var(--series-other)";

  var state = {};
  function reset() {
    state = { view: "main", scope: "project", period: "7", measure: "tokens", step: "day", by: "work", filters: [], calls: null };
  }

  // MARK: Figures

  function span() {
    var count = L.days.length;
    var length = { today: 1, "7": 7, "30": 30, all: count }[state.period];
    if (state.period === "month") { length = L.today.getDate(); }
    return { from: count - length, to: count, length: length };
  }

  function rowsOf(from, to) {
    var rows = [];
    for (var index = Math.max(0, from); index < Math.min(L.days.length, to); index++) {
      var day = L.days[index];
      day.rows.forEach(function (row) {
        if (state.scope === "project" && row.project !== L.project) { return; }
        var kept = state.filters.every(function (filter) { return keyOf(row, filter.by) === filter.value; });
        if (kept) { rows.push({ day: index, date: day.date, row: row }); }
      });
    }
    return rows;
  }

  function keyOf(row, by) { return row[by] === null ? "" : row[by]; }

  function nameOf(by, key) {
    if (by === "work") { return L.WORK[key]; }
    if (by === "source") { return L.SOURCE[key]; }
    if (by === "task") { return key === "" ? "Not assigned" : L.TASK[key].title; }
    return key;
  }

  function total(items) {
    var sum = { input: 0, cached: 0, output: 0, requests: 0, seconds: 0, waited: 0, rejected: 0, failed: 0 };
    items.forEach(function (item) {
      var row = item.row;
      sum.input += row.input; sum.cached += row.cached; sum.output += row.output; sum.requests += row.requests;
      sum.seconds += row.seconds; sum.waited += row.waited; sum.rejected += row.rejected; sum.failed += row.failed;
    });
    sum.tokens = sum.input + sum.cached + sum.output;
    return sum;
  }

  function measured(sum) { return state.measure === "tokens" ? sum.tokens : (state.measure === "requests" ? sum.requests : sum.seconds); }

  function grouped(items, by) {
    var groups = {};
    items.forEach(function (item) {
      var key = keyOf(item.row, by);
      (groups[key] = groups[key] || []).push(item);
    });
    return Object.keys(groups).map(function (key) { return { key: key, items: groups[key], sum: total(groups[key]) }; });
  }

  // The colour of a group follows the group, not its place in the table: it is given once for the breakdown, by what the group
  // spent in tokens over the period and the one before, and stays when the measure or the calendar step changes.
  function colours(by) {
    var range = span();
    var order = grouped(rowsOf(range.from - range.length, range.to), by)
      .sort(function (a, b) { return b.sum.tokens - a.sum.tokens; });
    var map = {};
    order.forEach(function (group, index) { map[group.key] = index < SERIES.length ? SERIES[index] : OTHER; });
    return map;
  }

  // MARK: Words

  function tokens(n) {
    if (n >= 1e9) { return (n / 1e9).toFixed(n >= 1e10 ? 1 : 2) + "B"; }
    if (n >= 1e6) { return (n / 1e6).toFixed(n >= 1e8 ? 0 : 1) + "M"; }
    if (n >= 1e3) { return (n / 1e3).toFixed(n >= 1e5 ? 0 : 1) + "K"; }
    return String(Math.round(n));
  }
  function count(n) { return Math.round(n).toLocaleString("en-US"); }
  function time(seconds) {
    var minutes = Math.round(seconds / 60);
    if (minutes < 1) { return Math.round(seconds) + " s"; }
    if (minutes < 60) { return minutes + " m"; }
    return Math.floor(minutes / 60) + " h " + String(minutes % 60).padStart(2, "0") + " m";
  }
  function shown(sum) { return state.measure === "tokens" ? tokens(sum.tokens) : (state.measure === "requests" ? count(sum.requests) : time(sum.seconds)); }
  function amount(n) { return state.measure === "tokens" ? tokens(n) : (state.measure === "requests" ? count(n) : time(n)); }
  function escaped(text) { return String(text).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;"); }
  function dayName(date) { return MONTHS[date.getMonth()] + " " + date.getDate(); }
  function periodWords() {
    return { today: "Today", "7": "In the last 7 days", "30": "In the last 30 days", month: "This month", all: "In the 60 days counted" }[state.period];
  }
  function beforeWords() {
    return { today: "yesterday", "7": "the 7 days before", "30": "the 30 days before", month: "the same days of last month", all: "" }[state.period];
  }
  function change(now, before) {
    if (!before) { return { text: "nothing to compare with", cls: "same" }; }
    var percent = Math.round((now - before) / before * 100);
    if (Math.abs(percent) < 3) { return { text: "about the same as " + beforeWords(), cls: "same" }; }
    return { text: Math.abs(percent) + "% " + (percent > 0 ? "more" : "less") + " than " + beforeWords(), cls: percent > 0 ? "up" : "down" };
  }
  function arrow(now, before) {
    if (!before) { return '<span class="dim">new</span>'; }
    var percent = Math.round((now - before) / before * 100);
    if (Math.abs(percent) < 3) { return '<span class="same">=</span>'; }
    return '<span class="' + (percent > 0 ? "up" : "down") + '">' + (percent > 0 ? "▲ " : "▼ ") + Math.abs(percent) + "%</span>";
  }

  // MARK: Parts of the screen

  function segment(name, options, current) {
    return '<span class="seg">' + options.map(function (option) {
      return '<span data-set="' + name + '" data-value="' + option[0] + '"' + (option[0] === current ? ' class="cur"' : "") + ">" + option[1] + "</span>";
    }).join("") + "</span>";
  }

  function head() {
    return '<div class="head"><span class="title">AI Usage</span>'
      + segment("scope", [["project", "This project"], ["all", "All projects"]], state.scope)
      + segment("period", PERIODS, state.period)
      + '<span class="btn">Dates…</span><span class="grow"></span>'
      + segment("measure", MEASURES, state.measure)
      + '<span class="meta">counted to 12:41</span></div>';
  }

  function reading() {
    return '<div class="reading"><span style="white-space:nowrap">Reading the assistants\' logs</span>'
      + '<span class="bar"><i style="width:26%"></i></span>'
      + '<span>1,204 of 4,625 files</span><span class="dim">Claude Code, October · 0:42 so far, usually about 3 min</span>'
      + '<span style="flex:1"></span><span class="dim">Figures grow as it reads.</span>'
      + '<span class="btn">Pause</span></div>';
  }

  function verdict(now, before, items) {
    var where = state.scope === "project" ? "this project" : "all projects";
    var delta = change(measured(now), measured(before));
    var html = '<p class="verdict">' + periodWords() + " " + where + " used <b>" + tokens(now.tokens) + " tokens</b> in <b>"
      + count(now.requests) + " requests</b> and <b>" + time(now.seconds) + "</b> of assistant time";
    if (state.period !== "all" && measured(before) > 0) {
      html += ': <b class="' + delta.cls + '">' + delta.text + "</b> (" + shown(before) + ")";
    } else if (state.period !== "all") {
      html += "; nothing was used in " + beforeWords();
    }
    html += ". ";
    var chosen = state.filters.map(function (filter) { return filter.by; });
    var named = ["work", "operation", "model"].filter(function (by) { return chosen.indexOf(by) < 0; })[0];
    var works = named ? grouped(items, named).sort(function (a, b) { return measured(b.sum) - measured(a.sum); }) : [];
    var tasks = grouped(items, "task").filter(function (group) { return group.key !== ""; })
      .sort(function (a, b) { return measured(b.sum) - measured(a.sum); });
    if (works.length) {
      html += "<b>" + Math.round(measured(works[0].sum) / Math.max(1, measured(now)) * 100) + "%</b> went to "
        + escaped(named === "work" ? L.WORK[works[0].key].toLowerCase() : nameOf(named, works[0].key));
      if (tasks.length && chosen.indexOf("task") < 0) { html += "; the largest task is <b>" + escaped(L.TASK[tasks[0].key].title) + "</b> (" + shown(tasks[0].sum) + ")"; }
      html += ".";
    }
    return html + "</p>";
  }

  function findings(now, items) {
    var lines = [];
    var loose = total(items.filter(function (item) { return item.row.task === null && item.row.source !== "call"; }));
    if (loose.requests && !state.filters.some(function (filter) { return filter.by === "task"; })) {
      lines.push(['<span class="mark">!</span>', "<b>" + CHATS.length + " chats with no task</b> used " + tokens(loose.tokens) + " tokens ("
        + Math.round(loose.tokens / Math.max(1, now.tokens) * 100) + "% of the period).", "Show and assign", "loose"]);
    }
    if (now.rejected) {
      var each = now.tokens / Math.max(1, now.requests);
      lines.push(['<span class="mark">!</span>', "<b>" + count(now.rejected) + " answers</b> were not accepted and asked again: about "
        + tokens(now.rejected * each) + " tokens spent twice.", "Show the calls", "rejected"]);
    }
    if (now.failed) {
      lines.push(['<span class="mark">!</span>', "<b>" + count(now.failed) + " calls</b> failed or ran out of time after the assistant had started.",
        "Show the calls", "failed"]);
    }
    if (now.waited) {
      lines.push(['<span class="mark info">i</span>', "Assistants waited <b>" + time(now.waited)
        + "</b> for an answer of yours; that time is not in the figures.", "", ""]);
    }
    return '<div class="findings">' + lines.map(function (line) {
      return '<div class="finding">' + line[0] + "<span>" + line[1] + "</span>"
        + (line[2] ? '<span class="link" data-act="' + line[3] + '">' + line[2] + "</span>" : "") + "</div>";
    }).join("") + "</div>";
  }

  function tiles(now, before) {
    var share = function (part) { return Math.max(1, Math.round(part / Math.max(1, now.tokens) * 100)); };
    return '<div class="tiles">'
      + '<div class="tile"><div class="k">Tokens</div><div class="v">' + tokens(now.tokens) + "</div>"
      + '<div class="split"><i class="fresh" style="flex:' + share(now.input) + '"></i><i class="cached" style="flex:' + share(now.cached)
      + '"></i><i class="out" style="flex:' + share(now.output) + '"></i></div>'
      + '<div class="keys"><span style="--c:#338ced">New input ' + tokens(now.input) + '</span><span style="--c:#1757ac">Read from cache '
      + tokens(now.cached) + '</span><span style="--c:#84b9f3">Output ' + tokens(now.output) + "</span></div></div>"
      + '<div class="tile"><div class="k">Requests</div><div class="v">' + count(now.requests) + '</div><div class="d">'
      + arrow(now.requests, before.requests) + " · " + tokens(now.tokens / Math.max(1, now.requests)) + " tokens a request</div></div>"
      + '<div class="tile"><div class="k">Assistant time</div><div class="v">' + time(now.seconds) + '</div><div class="d">'
      + arrow(now.seconds, before.seconds) + " · waited for you " + time(now.waited) + "</div></div>"
      + '<div class="tile"><div class="k">Asked again or failed</div><div class="v">' + count(now.rejected + now.failed)
      + '</div><div class="d">' + count(now.rejected) + " asked again · " + count(now.failed) + " failed</div></div>"
      + "</div>";
  }

  // The steps of the calendar the period is drawn in: each holds the items of its days.
  function buckets(range) {
    var list = [];
    var byKey = {};
    for (var index = range.from; index < range.to; index++) {
      var date = L.days[index].date;
      var key, label;
      if (state.step === "day") { key = index; label = dayName(date); }
      else if (state.step === "week") {
        var monday = new Date(date.getFullYear(), date.getMonth(), date.getDate() - (date.getDay() + 6) % 7);
        key = monday.getTime(); label = "Week of " + dayName(monday);
      } else { key = date.getFullYear() * 12 + date.getMonth(); label = MONTHS[date.getMonth()] + " " + date.getFullYear(); }
      if (!(key in byKey)) { byKey[key] = { label: label, from: index, to: index + 1 }; list.push(byKey[key]); }
      else { byKey[key].to = index + 1; }
    }
    return list;
  }

  function ticks(top) {
    if (top <= 0) { return [0, 1]; }
    var rough = top / 4;
    var power = Math.pow(10, Math.floor(Math.log10(rough)));
    var step = [1, 2, 2.5, 5, 10].map(function (m) { return m * power; }).filter(function (s) { return s >= rough; })[0];
    if (state.measure === "time") {
      step = [60, 300, 600, 1800, 3600, 7200, 14400, 28800, 86400, 172800].filter(function (s) { return s >= rough; })[0] || step;
    }
    var list = [];
    for (var value = 0; value < top + step * 0.999; value += step) { list.push(value); }
    return list;
  }

  function chart(range, palette) {
    var steps = buckets(range);
    var names = {};
    var columns = steps.map(function (step) {
      var groups = grouped(rowsOf(step.from, step.to), state.by);
      var parts = {};
      var other = 0;
      groups.forEach(function (group) {
        if (palette[group.key] === OTHER || !(group.key in palette)) { other += measured(group.sum); }
        else { parts[group.key] = measured(group.sum); names[group.key] = true; }
      });
      return { label: step.label, parts: parts, other: other };
    });
    var order = Object.keys(palette).filter(function (key) { return names[key] && palette[key] !== OTHER; })
      .sort(function (a, b) { return SERIES.indexOf(palette[a]) - SERIES.indexOf(palette[b]); });
    var hasOther = columns.some(function (column) { return column.other > 0; });
    var top = Math.max.apply(null, columns.map(function (column) {
      return column.other + order.reduce(function (sum, key) { return sum + (column.parts[key] || 0); }, 0);
    }).concat([0]));
    var marks = ticks(top);
    var ceiling = marks[marks.length - 1];
    var W = 1140, H = 190, left = 56, right = 6, topPad = 8, bottom = 20;
    var plotW = W - left - right, plotH = H - topPad - bottom;
    var slot = plotW / columns.length;
    var bar = Math.max(3, Math.min(24, slot - 4));
    var svg = '<svg class="chart" viewBox="0 0 ' + W + " " + H + '" preserveAspectRatio="none" role="img" aria-label="'
      + escaped(chartTitle()) + '">';
    marks.forEach(function (mark) {
      var y = topPad + plotH - mark / ceiling * plotH;
      svg += '<line x1="' + left + '" x2="' + (W - right) + '" y1="' + y + '" y2="' + y + '" stroke="' + (mark === 0 ? "#474747" : "#303030")
        + '" stroke-width="1"/><text x="' + (left - 6) + '" y="' + (y + 4) + '" text-anchor="end">' + (mark === 0 ? "0" : amount(mark).replace(".0", "").replace(" 00 m", "")) + "</text>";
    });
    var every = Math.ceil(columns.length / 12);
    columns.forEach(function (column, index) {
      var x = left + slot * index + (slot - bar) / 2;
      var y = topPad + plotH;
      var stack = order.map(function (key) { return [palette[key], column.parts[key] || 0]; });
      if (hasOther) { stack.push([OTHER, column.other]); }
      stack = stack.filter(function (part) { return part[1] > 0; });
      stack.forEach(function (part, place) {
        var height = part[1] / ceiling * plotH;
        var last = place === stack.length - 1;
        var gap = last ? 0 : 2;
        var drawn = Math.max(0.5, height - gap);
        var yTop = y - height + gap;
        if (last && drawn > 4 && bar > 8) {
          svg += '<path d="M' + x + " " + (yTop + drawn) + " V" + (yTop + 4) + " Q" + x + " " + yTop + " " + (x + 4) + " " + yTop + " H" + (x + bar - 4)
            + " Q" + (x + bar) + " " + yTop + " " + (x + bar) + " " + (yTop + 4) + " V" + (yTop + drawn) + ' Z" fill="' + part[0] + '"/>';
        } else {
          svg += '<rect x="' + x + '" y="' + yTop + '" width="' + bar + '" height="' + drawn + '" fill="' + part[0] + '"/>';
        }
        y -= height;
      });
      if (index % every === 0) {
        svg += '<text x="' + (left + slot * index + slot / 2) + '" y="' + (H - 5) + '" text-anchor="middle">' + escaped(column.label.replace("Week of ", "")) + "</text>";
      }
      svg += '<rect class="hit" data-column="' + index + '" x="' + (left + slot * index) + '" y="' + topPad + '" width="' + slot + '" height="' + plotH + '"/>';
    });
    svg += "</svg>";
    var legend = '<div class="legend">' + order.map(function (key) {
      return '<span style="--c:' + palette[key] + '">' + escaped(nameOf(state.by, key)) + "</span>";
    }).join("") + (hasOther ? '<span style="--c:' + OTHER + '">Other</span>' : "") + "</div>";
    chart.columns = columns; chart.order = order; chart.palette = palette; chart.hasOther = hasOther;
    return '<div class="panel"><div class="bar"><span class="t">' + escaped(chartTitle()) + '</span><span style="flex:1"></span>'
      + segment("step", STEPS, state.step) + "</div>" + legend + svg + "</div>";
  }

  function chartTitle() {
    var what = { tokens: "Tokens", requests: "Requests", time: "Assistant time" }[state.measure];
    var per = { day: "a day", week: "a week", month: "a month" }[state.step];
    var by = DIMENSIONS.filter(function (d) { return d[0] === state.by; })[0][1].toLowerCase();
    return what + " " + per + " by " + by;
  }

  function crumbs() {
    if (!state.filters.length && !state.calls) { return ""; }
    var html = '<div class="crumbs"><span>Showing only</span>';
    state.filters.forEach(function (filter, index) {
      var dimension = DIMENSIONS.filter(function (d) { return d[0] === filter.by; })[0][1];
      html += '<span class="crumb"><em>' + dimension + "</em>" + escaped(nameOf(filter.by, filter.value))
        + '<u data-drop="' + index + '" title="Remove">✕</u></span>';
    });
    if (state.calls && state.calls !== "all") {
      html += '<span class="crumb"><em>Calls</em>' + (state.calls === "rejected" ? "asked again" : "failed") + '<u data-drop="calls">✕</u></span>';
    }
    return html + '<span class="link" data-act="clear">Show everything</span></div>';
  }

  function table(items, before, palette, now) {
    var groups = grouped(items, state.by).sort(function (a, b) { return measured(b.sum) - measured(a.sum); });
    var earlier = {};
    grouped(before, state.by).forEach(function (group) { earlier[group.key] = group.sum; });
    var name = DIMENSIONS.filter(function (d) { return d[0] === state.by; })[0][1];
    var html = '<table><tr><th>' + name + '</th><th class="n">New input</th><th class="n">From cache</th><th class="n">Output</th>'
      + '<th class="n">Tokens</th><th class="n">Requests</th><th class="n">Time</th><th>Share</th><th class="n">Before</th><th></th></tr>';
    groups.forEach(function (group) {
      var share = Math.round(measured(group.sum) / Math.max(1, measured(now)) * 100);
      var note = "";
      var action = "";
      if (state.by === "task") {
        note = group.key === "" ? "" : "<small>" + L.TASK[group.key].kind + "</small>";
        action = group.key === "" ? '<span class="link" data-act="loose">Show</span>' : '<span class="link" data-act="open">Open</span>';
      }
      html += '<tr class="row" data-open="' + escaped(group.key) + '"><td class="name"><i style="background:' + (palette[group.key] || OTHER) + '"></i>'
        + escaped(nameOf(state.by, group.key)) + note + '</td><td class="n">' + tokens(group.sum.input) + '</td><td class="n">' + tokens(group.sum.cached)
        + '</td><td class="n">' + tokens(group.sum.output) + '</td><td class="n">' + tokens(group.sum.tokens) + '</td><td class="n">' + count(group.sum.requests)
        + '</td><td class="n">' + time(group.sum.seconds) + '</td><td><span class="share"><i style="width:' + share + '%"></i></span>' + share + "%</td>"
        + '<td class="n">' + arrow(measured(group.sum), earlier[group.key] ? measured(earlier[group.key]) : 0) + "</td><td>" + action + "</td></tr>";
    });
    html += '<tr class="total"><td class="name">Total</td><td class="n">' + tokens(now.input) + '</td><td class="n">' + tokens(now.cached)
      + '</td><td class="n">' + tokens(now.output) + '</td><td class="n">' + tokens(now.tokens) + '</td><td class="n">' + count(now.requests)
      + '</td><td class="n">' + time(now.seconds) + "</td><td>100%</td><td></td><td></td></tr></table>";
    if (state.by === "work") {
      html += '<p class="dim" style="margin:8px 0 0;white-space:normal;line-height:1.5">The type of work is declared, never read from a name: by the '
        + "operation for MarkView's own calls, by the step's category in a Cockpit run, by the hand-off of a feature or a bug. A chat with none of "
        + "these is classed by what each of its turns did: changed files, Coding; searched the web, Research; only read, Code analysis; used no "
        + "tool, Conversation.</p>";
    }
    return html;
  }

  // The single calls of what is shown: the last level of every breakdown.
  function calls(items) {
    var list = [];
    items.slice().reverse().forEach(function (item, place) {
      var row = item.row;
      var shownCalls = Math.min(row.requests, 3);
      for (var index = 0; index < shownCalls && list.length < 40; index++) {
        var bad = index === 0 && row.failed ? "failed" : (index === 0 && row.rejected ? "rejected" : "ok");
        if (state.calls !== "all" && state.calls !== bad) { continue; }
        var part = 1 / row.requests;
        var minute = (place * 37 + index * 11) % 60;
        list.push('<tr><td>' + dayName(item.date) + " " + String(9 + (place + index) % 10).padStart(2, "0") + ":" + String(minute).padStart(2, "0")
          + "</td><td>" + escaped(row.operation) + '</td><td class="dim">' + escaped(row.task ? L.TASK[row.task].title : "Not assigned")
          + "</td><td>" + escaped(row.model) + '</td><td class="dim">' + L.SOURCE[row.source] + '</td><td class="n">' + tokens(row.input * part)
          + '</td><td class="n">' + tokens(row.cached * part) + '</td><td class="n">' + tokens(row.output * part) + '</td><td class="n">'
          + time(row.seconds * part) + "</td><td>" + (row.source !== "call" ? '<span class="dim">session ' + (4096 + place * 7919 % 61439).toString(16) + "…</span>"
            : bad === "ok" ? '<span class="pill ok">accepted</span>'
            : (bad === "rejected" ? '<span class="pill warn">asked again</span>' : '<span class="pill bad">timed out</span>')) + "</td></tr>");
      }
    });
    return '<table><tr><th>When</th><th>Operation</th><th>Task</th><th>Model</th><th>Started from</th><th class="n">New input</th>'
      + '<th class="n">From cache</th><th class="n">Output</th><th class="n">Time</th><th>Answer or session</th></tr>' + list.join("")
      + '</table><p class="dim" style="margin:8px 0 0">The first ' + list.length + " calls of " + count(total(items).requests)
      + ", newest first. A call keeps no prompt and no answer: only when, what for, by which model, and what it used.</p>";
  }

  // The chats of the period that nobody attached to a task: each is one session of an assistant, and the only thing to assign.
  var CHATS = [
    ["AI terminal chat", "Claude Code", "Dec 29, 14:02–16:40", "31M", "212", "1 h 08 m", "Coding"],
    ["AI terminal chat", "Claude Code", "Dec 28, 10:15–11:02", "12M", "96", "31 m", "Code analysis"],
    ["Session in a terminal", "Claude Code", "Dec 27, 21:40–23:55", "44M", "305", "1 h 37 m", "Coding"],
    ["Session in a terminal", "Codex", "Dec 26, 09:12–09:48", "6.1M", "41", "22 m", "Research"]
  ];
  function chats() {
    return '<div class="panel"><div class="bar"><span class="t">Chats with no task</span></div><table>'
      + '<tr><th>Chat</th><th>Assistant</th><th>When</th><th>Mostly</th><th class="n">Tokens</th><th class="n">Requests</th><th class="n">Time</th><th></th></tr>'
      + CHATS.map(function (chat) {
        return "<tr><td>" + chat[0] + "</td><td>" + chat[1] + "</td><td>" + chat[2] + '</td><td class="dim">' + chat[6] + '</td><td class="n">' + chat[3]
          + '</td><td class="n">' + chat[4] + '</td><td class="n">' + chat[5] + '</td><td><span class="link" data-act="assign">Assign…</span></td></tr>';
      }).join("") + '</table><p class="dim" style="margin:8px 0 0;white-space:normal">MarkView\'s own calls for the whole project (X-Ray, Audit, '
      + "translations) have no task by their nature and stay under Not assigned.</p></div>";
  }

  function breakdown(items, before, palette, now) {
    var bar = '<div class="bar"><span class="t">Break down by</span>' + segment("by", DIMENSIONS, state.calls ? "" : state.by)
      + '<span style="flex:1"></span><span class="seg"><span data-act="calls"' + (state.calls ? ' class="cur"' : "") + ">Single calls</span></span></div>";
    return '<div class="panel">' + bar + crumbs() + (state.calls ? calls(items) : table(items, before, palette, now)) + "</div>";
  }

  function main() {
    var range = span();
    var items = rowsOf(range.from, range.to);
    var before = state.period === "all" ? [] : rowsOf(range.from - range.length, range.from);
    var now = total(items);
    var palette = colours(state.by);
    if (!items.length) { return empty(); }
    return (state.view === "reading" ? reading() : "") + '<div class="body">' + verdict(now, total(before), items) + findings(now, items)
      + tiles(now, total(before)) + chart(range, palette)
      + (state.filters.some(function (filter) { return filter.by === "task" && filter.value === ""; }) && !state.calls ? chats() : "")
      + breakdown(items, before, palette, now) + "</div>";
  }

  function empty() {
    return '<div class="body"><div class="center"><h2>Nothing counted for this project yet</h2>'
      + "<p>Every call MarkView makes for this project, every assistant tab it opens here and every assistant session started in this folder "
      + "is counted from now on: tokens, requests and time, by task, model and type of work.</p>"
      + '<span class="btn" data-set="scope" data-value="all">Show all projects</span></div></div>';
  }

  function issue() {
    return '<div class="issue"><h2>Checkout redesign</h2>'
      + '<div class="facts"><span>Feature</span><span>In progress</span><span>7 requirements</span><span>3 of 12 criteria ticked</span></div>'
      + '<div class="cost"><span>AI spent on this feature</span><b>148M tokens</b><span>1,912 requests</span><span>9 h 41 m of assistant time</span>'
      + '<span class="dim">Coding 71% · Design 22% · Requirements and planning 7%</span><span class="grow"></span>'
      + '<span class="link" data-act="fromIssue">Open in AI Usage</span></div>'
      + '<div class="text">The line above is new: a feature and a bug show what the calls and the sessions made for them used, summed from the '
      + "ledger. The link opens the AI Usage tab with this task chosen. The Cockpit run panel keeps its place and its look; its figures now come "
      + "from the same ledger and include the supervisor's and the planner's own calls.</div></div>";
  }

  function assignSheet() {
    return '<div class="sheetwrap"><div class="sheet"><h2>Assign this chat to a task</h2>'
      + "<p>AI terminal chat, Claude Code, Dec 29 14:02–16:40 · 31M tokens, 212 requests, 1 h 08 m. "
      + "Its calls move to the task you choose; no figure changes.</p>"
      + '<div class="field">Search features and bugs…</div>'
      + '<div class="opt cur"><span>Checkout redesign</span><small>Feature · in progress</small></div>'
      + '<div class="opt"><span>BUG-044 Session expires during payment</span><small>Bug · in progress</small></div>'
      + '<div class="opt"><span>Search suggestions</span><small>Feature · ready</small></div>'
      + '<div class="foot"><span class="btn" data-act="closeSheet">Cancel</span><span class="btn pri" data-act="closeSheet">Assign</span></div></div></div>';
  }

  // MARK: Drawing and acting

  function draw() {
    var old = windowBox.querySelector(".sheetwrap");
    if (old) { old.remove(); }
    hideTip();
    if (state.view === "issue") {
      screen.innerHTML = issue();
    } else if (state.view === "empty") {
      screen.innerHTML = head() + empty();
    } else {
      screen.innerHTML = head() + main();
    }
    if (state.view === "assign") { windowBox.insertAdjacentHTML("beforeend", assignSheet()); }
    document.querySelector(".tabbar .cur").textContent = state.view === "issue" ? "Checkout redesign" : "AI Usage";
  }

  var tip = null;
  function hideTip() { if (tip) { tip.remove(); tip = null; } }
  function showTip(target) {
    hideTip();
    var column = chart.columns[Number(target.getAttribute("data-column"))];
    var sum = column.other;
    var rows = chart.order.filter(function (key) { return column.parts[key]; }).map(function (key) {
      sum += column.parts[key];
      return '<div class="r"><i style="background:' + chart.palette[key] + '"></i>' + escaped(nameOf(state.by, key)) + "<b>" + amount(column.parts[key]) + "</b></div>";
    });
    if (column.other) { rows.push('<div class="r"><i style="background:' + OTHER + '"></i>Other<b>' + amount(column.other) + "</b></div>"); }
    tip = document.createElement("div");
    tip.className = "tip";
    tip.innerHTML = '<div class="h">' + escaped(column.label) + " · " + amount(sum) + "</div>" + rows.join("");
    windowBox.appendChild(tip);
    var box = target.getBoundingClientRect();
    var frame = windowBox.getBoundingClientRect();
    var x = box.left - frame.left + box.width + 8;
    if (x + 230 > frame.width) { x = box.left - frame.left - 238; }
    tip.style.left = Math.max(8, x) + "px";
    tip.style.top = (box.top - frame.top + 6) + "px";
  }

  function nextBreakdown() {
    var used = state.filters.map(function (filter) { return filter.by; });
    var order = ["work", "task", "operation", "model", "source", "project", "assistant"];
    var free = order.filter(function (by) { return used.indexOf(by) < 0; });
    return free[0];
  }

  function open(key) {
    state.filters.push({ by: state.by, value: key });
    if (state.filters.length >= 3) { state.calls = "all"; }
    else { state.by = nextBreakdown(); }
  }

  windowBox.addEventListener("click", function (event) {
    var target = event.target;
    var set = target.getAttribute("data-set");
    var act = target.getAttribute("data-act");
    var drop = target.getAttribute("data-drop");
    if (set) {
      state[set] = target.getAttribute("data-value");
      if (set === "by") { state.calls = null; }
      if (set === "period") { state.step = state.period === "all" ? "week" : "day"; }
      if (state.view === "empty") { state.view = "main"; }
    } else if (act === "loose") { state.filters = [{ by: "task", value: "" }]; state.by = "source"; state.calls = null; }
    else if (act === "rejected" || act === "failed") { state.calls = act; }
    else if (act === "calls") { state.calls = state.calls ? null : "all"; }
    else if (act === "clear") { state.filters = []; state.calls = null; state.by = "work"; }
    else if (act === "assign") { state.view = "assign"; }
    else if (act === "closeSheet") { state.view = "main"; }
    else if (act === "open") { state.view = "issue"; }
    else if (act === "fromIssue") { reset(); state.filters = [{ by: "task", value: "FEAT-checkout" }]; state.period = "30"; state.by = "work"; }
    else if (drop === "calls") { state.calls = "all"; }
    else if (drop !== null) { state.filters.splice(Number(drop), 1); state.calls = null; if (state.filters.some(function (f) { return f.by === state.by; })) { state.by = nextBreakdown(); } }
    else {
      var row = target.closest ? target.closest("tr.row") : null;
      if (!row) { return; }
      open(row.getAttribute("data-open"));
    }
    draw();
  });
  windowBox.addEventListener("mouseover", function (event) {
    if (event.target.classList && event.target.classList.contains("hit")) { showTip(event.target); }
  });
  windowBox.addEventListener("mouseout", function (event) {
    if (event.target.classList && event.target.classList.contains("hit")) { hideTip(); }
  });

  // MARK: The states the requirements name

  var STATES = [
    ["This project, 7 days, by type of work", "The screen as it opens: the sentence says what the period used against the one before and names the "
      + "largest spenders; the lines under it are what deserves a look, each with its action. Click a row of the table to open it.",
      function () {}],
    ["All projects, 30 days, by project", "The same screen over every project MarkView knows and every folder an assistant session ran in.",
      function () { state.scope = "all"; state.period = "30"; state.by = "project"; }],
    ["By task", "Features, bugs, Cockpit runs and QA runs, each with a link to open it; what belongs to no task is one row, Not assigned, "
      + "with Assign.", function () { state.period = "30"; state.by = "task"; }],
    ["By model, in working time", "The measure is assistant time: every figure, the chart and the shares follow it. Time waited for the person "
      + "is named apart.", function () { state.period = "30"; state.measure = "time"; state.by = "model"; state.step = "week"; }],
    ["A task opened down to its calls", "A row opens to the next breakdown and at last to its single calls. A call keeps no prompt and no answer.",
      function () { state.period = "30"; state.filters = [{ by: "task", value: "RUN-payments" }, { by: "work", value: "coding" }]; state.calls = "all"; }],
    ["Chats with no task: assign", "A chat nobody attached to a task is counted under Not assigned until markview_attach_issue or the person "
      + "assigns it. Assigning moves its calls; no figure changes.",
      function () { state.period = "30"; state.filters = [{ by: "task", value: "" }]; state.by = "source"; state.view = "assign"; }],
    ["Logs being read for the first time", "The first reading of the assistants' own logs runs in the background and says how far it is; the "
      + "figures grow as it goes and it continues after a restart.", function () { state.view = "reading"; state.scope = "all"; state.period = "30"; state.by = "source"; }],
    ["Nothing counted yet", "A project with no call yet.", function () { state.view = "empty"; }],
    ["On a feature", "What a feature or a bug cost is shown on its own screen, with a link to the breakdown.", function () { state.view = "issue"; }]
  ];

  var bar = document.getElementById("states");
  var note = document.getElementById("note");
  STATES.forEach(function (entry, index) {
    var button = document.createElement("button");
    button.textContent = entry[0];
    button.addEventListener("click", function () { choose(index); });
    bar.appendChild(button);
  });
  function choose(index) {
    reset();
    STATES[index][2]();
    Array.prototype.forEach.call(bar.children, function (button, place) { button.className = place === index ? "on" : ""; });
    note.textContent = STATES[index][1];
    draw();
  }
  var asked = Number((location.hash || "#0").slice(1));
  choose(asked >= 0 && asked < STATES.length ? asked : 0);
})();
