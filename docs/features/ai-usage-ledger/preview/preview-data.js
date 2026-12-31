// Made-up figures for the preview: no real project, task or person. Every view of the mock-up is a sum over `LEDGER.days`.
(function () {
  "use strict";

  var WORK = {
    planning: "Requirements and planning", design: "Design", coding: "Coding", testing: "Testing", review: "Review",
    fixing: "Fixing", delivery: "Delivery", analysis: "Code analysis", research: "Research", documents: "Documents",
    conversation: "Conversation", none: "Not stated"
  };
  var SOURCE = { call: "MarkView feature", terminal: "AI terminal", cockpit: "Cockpit step", outside: "Outside MarkView" };
  var TASK = {
    "FEAT-checkout": { title: "Checkout redesign", kind: "Feature" },
    "FEAT-invoices": { title: "PDF invoices", kind: "Feature" },
    "BUG-041": { title: "BUG-041 Cart total rounds down", kind: "Bug" },
    "BUG-044": { title: "BUG-044 Session expires during payment", kind: "Bug" },
    "RUN-payments": { title: "Cockpit run: Migrate the payments API", kind: "Cockpit run" },
    "QA-smoke": { title: "QA run: Smoke scenarios", kind: "QA run" },
    "FEAT-search": { title: "Search suggestions", kind: "Feature" }
  };

  // One line = one stream of calls: where it ran, for what, by which assistant; `w` is millions of tokens a day.
  // project, task, work, operation, model, assistant, source, w, cached share, output share, requests per million, seconds per request
  var STREAMS = [
    ["orders-service", null, "analysis", "X-Ray code analysis", "gpt-6.3-astra", "Codex", "call", 9.5, .82, .012, 1.1, 95],
    ["orders-service", null, "analysis", "X-Ray trace", "gpt-6.3-astra", "Codex", "call", 6.2, .85, .010, 1.6, 70],
    ["orders-service", null, "analysis", "X-Ray system map", "claude-fable-5-2", "Claude Code", "call", 2.1, .74, .020, 0.9, 120],
    ["orders-service", "RUN-payments", "coding", "Cockpit step", "claude-fable-5-2", "Claude Code", "cockpit", 11.4, .93, .008, 7.5, 21],
    ["orders-service", "RUN-payments", "testing", "Cockpit step", "gpt-6.3-astra", "Codex", "cockpit", 4.6, .90, .007, 6.0, 26],
    ["orders-service", "RUN-payments", "review", "Cockpit step", "claude-opus-5-5", "Claude Code", "cockpit", 2.9, .88, .011, 5.2, 24],
    ["orders-service", "RUN-payments", "review", "Cockpit supervisor", "claude-fable-5-2", "Claude Code", "call", 0.9, .55, .030, 3.0, 38],
    ["orders-service", "RUN-payments", "planning", "Cockpit plan", "claude-fable-5-2", "Claude Code", "call", 0.3, .40, .050, 1.4, 85],
    ["orders-service", "FEAT-checkout", "coding", "AI terminal chat", "claude-fable-5-2", "Claude Code", "terminal", 8.8, .94, .007, 8.1, 19],
    ["orders-service", "FEAT-checkout", "planning", "Feature questions", "claude-fable-5-2", "Claude Code", "call", 0.5, .35, .060, 1.2, 64],
    ["orders-service", "FEAT-checkout", "design", "UI Studio", "claude-fable-5-2", "Claude Code", "call", 2.4, .70, .025, 1.5, 110],
    ["orders-service", "FEAT-checkout", "design", "Prototype", "claude-opus-5-5", "Claude Code", "call", 1.6, .66, .040, 1.1, 140],
    ["orders-service", "BUG-041", "fixing", "AI terminal chat", "gpt-6.3-astra", "Codex", "terminal", 2.2, .91, .008, 6.8, 22],
    ["orders-service", "BUG-044", "fixing", "AI terminal chat", "claude-fable-5-2", "Claude Code", "terminal", 1.7, .92, .008, 7.4, 20],
    ["orders-service", "QA-smoke", "testing", "QA run", "claude-sonnet-5-5", "Claude Code", "call", 3.3, .78, .015, 4.4, 31],
    ["orders-service", "QA-smoke", "testing", "QA scenarios", "claude-fable-5-2", "Claude Code", "call", 0.4, .40, .070, 1.0, 90],
    ["orders-service", null, "review", "Change review", "claude-fable-5-2", "Claude Code", "call", 1.3, .72, .022, 1.3, 75],
    ["orders-service", null, "research", "Research report", "claude-fable-5-2", "Claude Code", "call", 1.1, .50, .045, 0.8, 210],
    ["orders-service", null, "documents", "Translation", "claude-haiku-5-5", "Claude Code", "call", 0.4, .10, .320, 2.2, 18],
    ["orders-service", null, "conversation", "Discussion", "claude-fable-5-2", "Claude Code", "call", 0.3, .45, .060, 2.0, 30],
    ["orders-service", null, "coding", "AI terminal chat", "claude-fable-5-2", "Claude Code", "terminal", 3.9, .93, .008, 7.9, 20],
    ["orders-service", null, "analysis", "AI terminal chat", "claude-fable-5-2", "Claude Code", "terminal", 1.5, .90, .010, 6.5, 17],
    ["orders-service", null, "coding", "Session in a terminal", "claude-fable-5-2", "Claude Code", "outside", 5.6, .94, .007, 8.0, 19],
    ["orders-service", null, "research", "Session in a terminal", "gpt-6.3-astra", "Codex", "outside", 0.8, .80, .012, 4.0, 33],
    ["storefront", "FEAT-search", "coding", "AI terminal chat", "claude-fable-5-2", "Claude Code", "terminal", 7.2, .93, .008, 8.0, 20],
    ["storefront", "FEAT-search", "design", "UI Studio", "claude-fable-5-2", "Claude Code", "call", 3.1, .70, .025, 1.5, 105],
    ["storefront", null, "analysis", "X-Ray code analysis", "gpt-6.3-astra", "Codex", "call", 5.4, .83, .012, 1.1, 92],
    ["storefront", null, "testing", "QA run", "claude-sonnet-5-5", "Claude Code", "call", 2.0, .78, .015, 4.4, 30],
    ["storefront", null, "coding", "Session in a terminal", "gpt-6.3-astra", "Codex", "outside", 2.6, .90, .008, 6.5, 24],
    ["docs-site", null, "documents", "Translation", "claude-haiku-5-5", "Claude Code", "call", 1.9, .10, .320, 2.2, 18],
    ["docs-site", null, "documents", "Presentation", "claude-fable-5-2", "Claude Code", "call", 0.7, .40, .090, 0.9, 150],
    ["docs-site", null, "conversation", "AI terminal chat", "claude-fable-5-2", "Claude Code", "terminal", 0.9, .85, .015, 5.0, 14]
  ];

  // A repeatable number in 0..1 for a pair of integers (no Math.random: the preview shows the same figures every time).
  function noise(a, b) {
    var x = Math.sin(a * 127.1 + b * 311.7) * 43758.5453;
    return x - Math.floor(x);
  }

  var DAYS = 60;
  var today = new Date(2026, 11, 30);
  var days = [];
  for (var back = DAYS - 1; back >= 0; back--) {
    var date = new Date(today.getFullYear(), today.getMonth(), today.getDate() - back);
    var weekend = date.getDay() === 0 || date.getDay() === 6;
    var rows = [];
    STREAMS.forEach(function (s, index) {
      // A stream is quiet on some days, lighter at weekends, and the last week is busier than the one before.
      var active = noise(index, back) > (weekend ? 0.55 : 0.18);
      if (!active) { return; }
      // Each task has its own stretch of days; the Cockpit run is the work of the last eight.
      if (s[1] === "RUN-payments" && back > 7) { return; }
      if (s[1] === "FEAT-invoices" && back < 20) { return; }
      var trend = back < 7 ? 1.3 : (back < 14 ? 0.95 : 0.8);
      var tokens = s[7] * 1e6 * (0.45 + noise(back, index + 7) * 1.1) * trend * (weekend ? 0.5 : 1);
      var cached = tokens * s[8];
      var output = tokens * s[9];
      var requests = Math.max(1, Math.round(tokens / 1e6 * s[10]));
      var rejected = s[6] === "call" && noise(index + 3, back) > 0.86 ? Math.max(1, Math.round(requests * 0.12)) : 0;
      var failed = s[6] === "call" && noise(index + 11, back) > 0.93 ? 1 : 0;
      rows.push({
        project: s[0], task: s[1], work: s[2], operation: s[3], model: s[4], assistant: s[5], source: s[6],
        input: Math.round(tokens - cached - output), cached: Math.round(cached), output: Math.round(output),
        requests: requests, seconds: Math.round(requests * s[11] * (0.8 + noise(index, back + 3) * 0.5)),
        waited: s[6] === "cockpit" ? Math.round(noise(index + 5, back) * 900) : 0,
        rejected: rejected, failed: failed
      });
    });
    days.push({ date: date, rows: rows });
  }

  window.LEDGER = { WORK: WORK, SOURCE: SOURCE, TASK: TASK, days: days, today: today, project: "orders-service" };
})();
