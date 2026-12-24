(function () {
  'use strict';

  var Q_AUDIT = 'Packages/MarkViewCore has no module map. Treat it as one module, or check each source folder as its own module?';
  var Q_OWNER = 'The report would quote file paths from the private folder tools/internal. May the Audit include them in the report?';
  var Q_TERM = 'The ask tool needs a name. Should it be \u201cmarkview_ask\u201d or follow the existing \u201cbrowser_*\u201d tool naming?';
  var Q_COCK_A = 'Step 4 found two test targets. Run only MarkViewCoreTests for this step, or both?';
  var Q_COCK_D = 'Step 4 needs a notification permission text for the first launch. Which wording does the owner want?';
  var Q_PRES = 'No audience is given for the presentation. Who is it written for?';
  var Q_EXPL = 'README.md describes two build modes. Explain both, or only the default one?';
  var REC_PRES = 'Write it for the development team: keep the architecture slides, skip the pricing slide.';

  function esc(t) { return String(t).replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;'); }

  /* ---------- notification cards ---------- */
  function head(c) {
    return '<div class="nh"><span class="src">' + esc(c.src) + '</span><span class="kind">' + esc(c.kindText) + '</span>' +
      (c.owner ? '<span class="own">Owner-only</span>' : '') +
      '<span class="time">' + esc(c.time) + '</span></div>';
  }
  function options(list) {
    return list.map(function (o) {
      return '<div class="opt' + (o.rec ? ' rec' : '') + '"><span class="radio"></span><span>' + esc(o.text) + '</span>' +
        (o.rec ? '<span class="tag">Recommended by the asker</span>' : '') + '</div>';
    }).join('');
  }
  function card(c) {
    var h = '<div class="ncard ' + c.state + (c.compact ? ' compact' : '') + '">' + head(c);
    h += '<div class="nq">' + esc(c.text) + '</div>';
    if (c.state === 'pending') {
      if (c.options) { h += options(c.options); }
      if (c.recText) { h += '<div class="rectext"><span class="tag">Recommended by the asker</span>' + esc(c.recText) + '</div>'; }
      h += '<div class="field"><span class="in">' + (c.options ? 'Another answer\u2026' : 'Your answer\u2026') + '</span>' +
        '<span class="btn pro">Answer</span><span class="btn ghost">Dismiss</span></div>';
      if (c.timer) {
        h += '<div class="nf timer"><span>No answer in ' + esc(c.timer) + ' \u2192 continues on the recommendation</span>' +
          '<span class="bar"><span style="width:' + c.left + '%"></span></span></div>' +
          '<div class="nf plain">Dismiss \u2192 continues on the recommendation at once</div>';
      } else if (c.owner) {
        h += '<div class="nf">Only you can decide \u00b7 no recommendation \u00b7 no time limit</div>' +
          '<div class="nf plain">' + esc(c.src) + ' is paused until you answer or dismiss this question</div>';
      } else {
        h += '<div class="nf">Waits for your answer \u00b7 no time limit</div>' +
          '<div class="nf plain">You can also answer in ' + esc(c.alt) + ' \u00b7 the first answer counts. Dismiss \u2192 the asker receives \u201cno answer\u201d</div>';
      }
    } else if (c.state === 'answered') {
      h += '<div class="res ok"><span class="lab">\u2713 Answered ' + esc(c.where) + '</span> <span class="val">' + esc(c.answer) + '</span><br>' +
        '<span class="dim">Delivered to ' + esc(c.src) + ' once \u00b7 closed, no further answer is accepted</span></div>';
    } else if (c.state === 'assumed') {
      h += '<div class="res as"><span class="lab">Resolved without an answer</span><br>' +
        '<span class="dim">Assumption taken:</span> <span class="val">' + esc(c.answer) + '</span><br>' +
        '<span class="dim">' + (c.cause === 'dismiss'
          ? 'Dismissed by you at ' + esc(c.at) + ' \u00b7 ' + esc(c.src) + ' continued at once on its own recommendation'
          : 'No answer in ' + esc(c.waited) + ' \u00b7 ' + esc(c.src) + ' continued on its own recommendation') + '</span></div>';
    } else if (c.state === 'noanswer') {
      h += '<div class="res st"><span class="lab">Dismissed \u00b7 no answer</span><br>' +
        '<span class="dim">' + esc(c.src) + ' received an explicit \u201cno answer\u201d result and decides for itself how to proceed. ' +
        'No recommendation was applied \u00b7 can no longer be answered</span></div>';
    } else if (c.state === 'stale') {
      h += '<div class="res st"><span class="lab">No longer relevant</span> <span class="val">' + esc(c.reason) + '</span><br>' +
        '<span class="dim">Cannot be answered \u00b7 no recommendation applied \u00b7 nothing delivered to the asker</span></div>';
    } else if (c.state === 'done') {
      h += '<div class="res ok"><span class="lab">\u2713 Completed</span> <span class="dim">' + esc(c.answer) + '</span></div>' +
        '<div class="field" style="margin-top:7px"><span class="btn">Open result</span></div>';
    } else if (c.state === 'failed') {
      /* Completion kind 'failed': always shows the reason (REQ-004). */
      h += '<div class="res er"><span class="lab">\u2715 Failed</span><br>' +
        '<span class="dim">Reason:</span> <span class="val">' + esc(c.reason) + '</span></div>';
    } else if (c.state === 'cancelled') {
      /* Completion kind 'cancelled' (REQ-004). */
      h += '<div class="res st"><span class="lab">\u25a0 Cancelled</span> <span class="dim">' + esc(c.answer) + '</span></div>';
    } else if (c.state === 'info') {
      /* Informational only: no answer field, no options, no timer (REQ-003). */
      h += '<div class="nsub">' + esc(c.sub) + '</div>' +
        '<div class="field"><span class="btn">Open the run</span></div>';
      if (!c.compact) {
        h += '<div class="nf">Informational \u00b7 nothing to answer here. A parked item is taken up by reopening the parked steps as a new plan.</div>';
      }
    }
    return h + '</div>';
  }

  var BG = 'background call \u00b7 no terminal';
  var AUDIT_OPTS = [
    { text: 'Treat Packages/MarkViewCore as one module', rec: true },
    { text: 'Check each source folder as its own module' }
  ];
  var COCK_OPTS = [{ text: 'Only MarkViewCoreTests' }, { text: 'Both test targets' }];
  var COCK_SRC = 'Cockpit \u00b7 step 4 \u00b7 Notification store';
  var COCK_KIND = 'Cockpit step \u00b7 autopilot off';
  var TERM_SRC = 'Claude Code \u00b7 Terminal 2';

  var nAuditPending = { state: 'pending', src: 'Audit', kindText: BG, time: '14:02', text: Q_AUDIT, options: AUDIT_OPTS, timer: '7:42', left: 77 };
  var nPresPending = { state: 'pending', src: 'Presentation', kindText: BG, time: '14:04', text: Q_PRES,
    recText: REC_PRES, timer: '9:10', left: 91 };
  var nExplPending = { state: 'pending', src: 'Explain file', kindText: BG, time: '14:07', text: Q_EXPL,
    options: [{ text: 'Only the default build mode', rec: true }, { text: 'Both build modes' }], timer: '9:48', left: 97 };
  var nAuditAnswered = { state: 'answered', src: 'Audit', kindText: BG, time: '14:02', text: Q_AUDIT,
    where: 'in the notification', answer: 'Check each source folder as its own module' };
  var nAuditAssumed = { state: 'assumed', src: 'Audit', kindText: BG, time: '14:02', text: Q_AUDIT,
    answer: 'Treat Packages/MarkViewCore as one module', waited: '10 min' };
  var nAuditDismissed = { state: 'assumed', src: 'Audit', kindText: BG, time: '14:02', text: Q_AUDIT,
    answer: 'Treat Packages/MarkViewCore as one module', cause: 'dismiss', at: '14:05' };
  var nAuditOwner = { state: 'pending', owner: true, src: 'Audit', kindText: 'background call', time: '14:14', text: Q_OWNER,
    options: [{ text: 'Yes, include the paths' }, { text: 'No, leave them out of the report' }] };
  var nAuditDone = { state: 'done', src: 'Audit', kindText: 'background call', time: '14:21', text: 'Clean architecture and clean code check',
    answer: '126 files \u00b7 9 findings \u00b7 1 assumption taken without an answer' };
  var nPresDone = { state: 'done', src: 'Presentation', kindText: 'background call', time: '14:26', text: 'Project presentation generated',
    answer: '14 slides' };
  var nPresDoneAssumed = { state: 'done', src: 'Presentation', kindText: 'background call', time: '14:26', text: 'Project presentation generated',
    answer: '14 slides \u00b7 1 assumption taken without an answer' };
  var nPresFailed = { state: 'failed', src: 'Presentation', kindText: 'background call', time: '14:19', text: 'Project presentation',
    reason: 'The assistant call ended with an error before slide 12 was written: the usage limit was reached.' };
  var nAuditCancelled = { state: 'cancelled', src: 'Audit', kindText: 'background call', time: '14:06', text: 'Clean architecture and clean code check',
    answer: 'Stopped at 14:06 \u00b7 no result' };

  var nTerm = { state: 'pending', src: TERM_SRC, kindText: 'visible terminal', time: '13:48', text: Q_TERM, alt: 'the terminal' };
  var nTermAnsTerm = { state: 'answered', src: TERM_SRC, kindText: 'visible terminal', time: '13:48', text: Q_TERM,
    where: 'in the terminal', answer: 'markview_ask' };
  var nTermAnsNote = { state: 'answered', src: TERM_SRC, kindText: 'visible terminal', time: '13:48', text: Q_TERM,
    where: 'in the notification', answer: 'Follow the browser_* naming' };
  var nTermNoAnswer = { state: 'noanswer', src: TERM_SRC, kindText: 'visible terminal', time: '13:48', text: Q_TERM };

  var nCockInfo = { state: 'info', src: 'Cockpit', kindText: 'run finished \u00b7 autopilot on', time: '14:31',
    text: 'Cockpit run finished \u00b7 2 items wait for you', sub: 'Notification mechanism \u00b7 4 of 6 steps done \u00b7 2 parked by autopilot for the owner' };
  var nCockOff = { state: 'pending', src: COCK_SRC, kindText: COCK_KIND, time: '14:10', text: Q_COCK_A, options: COCK_OPTS, alt: 'the step\u2019s conversation' };
  var nCockAnsConv = { state: 'answered', src: COCK_SRC, kindText: COCK_KIND, time: '14:10', text: Q_COCK_A,
    where: 'in the step\u2019s conversation', answer: 'Both test targets' };
  var nCockAnsNote = { state: 'answered', src: COCK_SRC, kindText: COCK_KIND, time: '14:10', text: Q_COCK_A,
    where: 'in the notification', answer: 'Only MarkViewCoreTests' };
  var nCockNoAnswer = { state: 'noanswer', src: COCK_SRC, kindText: COCK_KIND, time: '14:10', text: Q_COCK_A };

  var nStaleCancel = { state: 'stale', compact: true, src: 'Audit', kindText: BG, time: '14:02', text: Q_AUDIT, reason: 'The Audit was cancelled' };
  var nStaleFail = { state: 'stale', compact: true, src: COCK_SRC, kindText: 'Cockpit step', time: '14:10', text: Q_COCK_A, reason: 'The asking step failed' };
  var nStaleTerm = { state: 'stale', compact: true, src: TERM_SRC, kindText: 'visible terminal', time: '13:48', text: Q_TERM, reason: 'The terminal was closed' };
  var nStaleRestart = { state: 'stale', compact: true, src: 'Presentation', kindText: BG, time: '14:04', text: Q_PRES, reason: 'MarkView was restarted' };

  function compact(c) { var k = {}; for (var p in c) { k[p] = c[p]; } k.compact = true; return k; }

  /* ---------- centre content ---------- */
  function auditRunning(mode) {
    var cls = mode === 'run' ? 'run' : 'wait';
    var label = mode === 'run' ? 'running' : (mode === 'paused' ? 'paused \u00b7 asked you' : 'asked you');
    var second = mode === 'paused';
    return '<h2>Project Audit</h2><div class="sub">Clean architecture and clean code check \u00b7 started 13:58 \u00b7 runs in the background, no terminal</div>' +
      '<div class="row"><span class="dot ok"></span>Read the project structure<span class="st ok">done</span></div>' +
      '<div class="row"><span class="dot ' + (second ? 'ok' : cls) + '"></span>Check module boundaries<span class="st ' + (second ? 'ok' : cls) + '">' + (second ? 'done' : label) + '</span></div>' +
      '<div class="row"><span class="dot"></span>Check clean code rules<span class="st dim">waiting</span></div>' +
      '<div class="row"><span class="dot ' + (second ? 'wait' : '') + '"></span>Write the report<span class="st ' + (second ? 'wait' : 'dim') + '">' + (second ? label : 'waiting') + '</span></div>';
  }
  function auditCancelled() {
    return '<h2>Project Audit</h2><div class="sub">Clean architecture and clean code check \u00b7 started 13:58 \u00b7 cancelled 14:06</div>' +
      '<div class="row"><span class="dot ok"></span>Read the project structure<span class="st ok">done</span></div>' +
      '<div class="row"><span class="dot"></span>Check module boundaries<span class="st dim">cancelled</span></div>' +
      '<div class="row"><span class="dot"></span>Check clean code rules<span class="st dim">not started</span></div>' +
      '<div class="row"><span class="dot"></span>Write the report<span class="st dim">not started</span></div>';
  }
  function auditResult() {
    return '<h2>Project Audit</h2><div class="sub">Clean architecture and clean code check \u00b7 finished 14:21 \u00b7 126 files \u00b7 9 findings</div>' +
      '<div class="assume"><h4>Assumption taken without an answer</h4>' +
        '<div class="q">Asked 14:02: ' + esc(Q_AUDIT) + '</div>' +
        '<div>No answer in 10 min. The Audit continued on its own recommendation: <b style="color:#e6e6e6">Treat Packages/MarkViewCore as one module.</b></div>' +
        '<div class="src-note">Written by the Audit itself \u00b7 read from the separate assumptions field of its structured result</div></div>' +
      '<div class="row"><span class="dot wait"></span>Module boundaries \u00b7 4 findings<span class="st dim">open</span></div>' +
      '<div class="row"><span class="dot wait"></span>Clean code rules \u00b7 5 findings<span class="st dim">open</span></div>' +
      '<div class="row"><span class="dot ok"></span>Dependency direction \u00b7 no findings<span class="st ok">clean</span></div>';
  }
  /* A call with text output: the assumptions are a separate section of the text (REQ-001, REQ-002). */
  function presResult() {
    return '<div class="doc"><h2>Project presentation</h2><div class="sub">Generated 14:26 \u00b7 14 slides \u00b7 text output of a background call</div>' +
      '<h3>Slide 1 \u00b7 What MarkView is</h3>' +
      '<div class="ln"></div><div class="ln" style="width:430px"></div>' +
      '<h3>Slide 2 \u00b7 Architecture overview</h3>' +
      '<div class="ln" style="width:470px"></div><div class="ln" style="width:300px"></div>' +
      '<p class="dim">\u2026 slides 3 to 14 \u2026</p>' +
      '<h3 class="asm">Assumptions</h3>' +
      '<ul><li>Asked 14:04: ' + esc(Q_PRES) + '<br>No answer in 10 min. Continued on my own recommendation: ' +
        '<span style="color:#e6e6e6">' + esc(REC_PRES) + '</span></li></ul></div>';
  }
  function doc() {
    return '<div class="doc"><h2>Assistant questions as notifications</h2><div class="sub">docs/features/assistant-questions.md</div>' +
      '<p>An assistant working in MarkView sometimes needs to ask the person something or report how it is going.</p>' +
      '<div class="ln"></div><div class="ln" style="width:430px"></div><div class="ln" style="width:470px"></div>' +
      '<div class="ln" style="width:300px"></div><br><div class="ln"></div><div class="ln" style="width:380px"></div></div>';
  }
  /* A short one-shot call that posted no note and asked nothing: its result appears, nothing else does (REQ-004). */
  function docTranslated() {
    return '<div class="doc"><h2>Assistant questions as notifications</h2><div class="sub">docs/features/assistant-questions.md</div>' +
      '<p>An assistant working in MarkView sometimes needs to ask the person something or report how it is going.</p>' +
      '<div class="assume" style="border-color:#343436;background:#212122"><h4 style="color:#9a9a9a">Translate the selection \u00b7 done 14:09</h4>' +
        '<div>\u0410\u0441\u0441\u0438\u0441\u0442\u0435\u043d\u0442\u0443, \u0440\u0430\u0431\u043e\u0442\u0430\u044e\u0449\u0435\u043c\u0443 \u0432 MarkView, \u0438\u043d\u043e\u0433\u0434\u0430 \u043d\u0443\u0436\u043d\u043e \u0447\u0442\u043e-\u0442\u043e \u0441\u043f\u0440\u043e\u0441\u0438\u0442\u044c \u0443 \u0447\u0435\u043b\u043e\u0432\u0435\u043a\u0430.</div></div>' +
      '<div class="ln"></div><div class="ln" style="width:430px"></div><div class="ln" style="width:300px"></div></div>';
  }

  /* Cockpit run. Modes: resolved (autopilot answered), parked (autopilot deferred, run goes on),
     finished (run finished with parked items), off (autopilot off, the step waits for the person),
     ansConv / ansNote (autopilot off, answered in the conversation / in the notification), dismissed (autopilot off). */
  function cockpit(mode) {
    var on = mode === 'resolved' || mode === 'parked' || mode === 'finished';
    var titles = ['Read the specification', 'Plan the store', 'Ask tool contract', 'Notification store', 'Window UI', 'Publish the test build'];
    var s = titles.map(function (t, i) {
      var dot = '';
      var cur = false;
      var parked = false;
      if (mode === 'off') { dot = i < 3 ? 'ok' : (i === 3 ? 'wait' : ''); cur = i === 3; }
      else if (mode === 'parked') { parked = i === 3; dot = i < 3 ? 'ok' : (i === 3 ? 'parked' : (i === 4 ? 'run' : '')); cur = i === 4; }
      else if (mode === 'finished') { parked = i === 3 || i === 5; dot = parked ? 'parked' : 'ok'; }
      else { dot = i < 3 ? 'ok' : (i === 3 ? 'run' : ''); cur = i === 3; }
      return '<div class="step' + (cur ? ' cur' : '') + (parked ? ' parked' : '') + '"><span class="n">' + (i + 1) + '</span><span class="dot ' + dot + '"></span>' +
        t + (parked ? '<span class="pk">parked</span>' : '') + '</div>';
    }).join('');

    var intro = '<div class="msg"><div class="who">Step 4 \u00b7 Notification store \u00b7 14:08</div>Reading the existing Cockpit notifier and the project operations store.</div>' +
      '<div class="msg q"><div class="who">Step 4 asks \u00b7 14:10</div>' + esc(Q_COCK_A) + '</div>';
    var conv = '';
    var sub = 'Run of 6 steps \u00b7 step 4 of 6';
    if (mode === 'resolved') {
      conv = intro +
        '<div class="msg auto"><div class="who">Autopilot answered \u00b7 14:10</div>Only MarkViewCoreTests: the step changes nothing outside the package.</div>' +
        '<div class="msg"><div class="who">Step 4 \u00b7 14:11</div>Continuing with MarkViewCoreTests.</div>';
    } else if (mode === 'parked') {
      sub = 'Run of 6 steps \u00b7 step 5 of 6 \u00b7 1 item parked for you';
      conv = '<div class="msg q"><div class="who">Step 4 asks \u00b7 14:10</div>' + esc(Q_COCK_D) + '</div>' +
        '<div class="msg defer"><div class="who">Autopilot deferred to the owner \u00b7 14:10</div>The wording is a product decision. Step 4 is parked; the run goes on without waiting for an answer.</div>' +
        '<div class="msg"><div class="who">Step 5 \u00b7 Window UI \u00b7 14:11</div>Adding the bell and the notification list to the window header.</div>';
    } else if (mode === 'finished') {
      sub = 'Run of 6 steps \u00b7 finished 14:31 \u00b7 4 steps done \u00b7 2 parked for you';
      conv = '<div class="msg auto"><div class="who">Run finished \u00b7 14:31</div>4 of 6 steps done. Autopilot parked 2 steps for the owner; they did not block the run.</div>' +
        '<div class="waitbox"><h4>Waiting for you (2)</h4>' +
          '<div class="witem"><span class="dot parked"></span><div><span class="ws">Step 4 \u00b7 Notification store</span><br>' +
            '<span class="wd">' + esc(Q_COCK_D) + '</span></div></div>' +
          '<div class="witem"><span class="dot parked"></span><div><span class="ws">Step 6 \u00b7 Publish the test build</span><br>' +
            '<span class="wd">Needs the owner\u2019s App Store Connect login.</span></div></div>' +
          '<div class="act"><span class="btn pro">Reopen the parked steps as a new plan</span><span class="dim">existing behaviour \u00b7 unchanged</span></div>' +
        '</div>';
    } else if (mode === 'ansConv') {
      conv = intro +
        '<div class="msg you"><div class="who">You \u00b7 in the step\u2019s conversation \u00b7 14:12</div>Both test targets.</div>' +
        '<div class="msg sys"><div class="who">MarkView \u00b7 14:12</div>Taken as the answer to the question. The notification was closed.</div>' +
        '<div class="msg"><div class="who">Step 4 \u00b7 14:12</div>Running both test targets.</div>';
    } else if (mode === 'ansNote') {
      conv = intro +
        '<div class="msg you"><div class="who">You \u00b7 answered in the notification \u00b7 14:12</div>Only MarkViewCoreTests</div>' +
        '<div class="msg sys"><div class="who">MarkView \u00b7 14:12</div>The conversation no longer waits for an answer to this question; a second answer is not accepted.</div>' +
        '<div class="msg"><div class="who">Step 4 \u00b7 14:12</div>Continuing with MarkViewCoreTests.</div>';
    } else if (mode === 'dismissed') {
      conv = intro +
        '<div class="msg sys"><div class="who">MarkView \u00b7 14:13</div>You dismissed the question. The step received \u201cno answer\u201d; no recommendation was applied.</div>' +
        '<div class="msg"><div class="who">Step 4 \u00b7 14:13</div>No answer. I will run only MarkViewCoreTests and say so in the step summary.</div>';
    } else {
      conv = intro +
        '<div class="msg defer"><div class="who">Waiting for you \u00b7 14:10</div>Autopilot is off: the question went to you as a notification. Answer there or here; the step neither proceeds nor times out until you answer or dismiss it.</div>' +
        '<div class="field" style="max-width:420px"><span class="in">Reply to step 4\u2026</span><span class="btn">Send</span></div>';
    }
    return '<h2>Cockpit \u00b7 Notification mechanism<span class="pill' + (on ? ' on' : '') + '">Autopilot ' + (on ? 'on' : 'off') + '</span>' +
      (mode === 'finished' ? '<span class="pill fin">Finished</span>' : '') + '</h2>' +
      '<div class="sub">' + sub + '</div><div class="cock"><div class="steps">' + s + '</div><div class="conv">' + conv + '</div></div>';
  }

  function terminal(mode) {
    var t = '<span class="hl">\u23fa</span> Registering the ask tool for one-shot calls.\n\n' +
      '<span class="hl">\u23fa</span> markview \u00b7 ask\n  <span class="w">' + esc(Q_TERM) + '</span>\n\n';
    if (mode === 'ansTerm') {
      t += '<span class="u">&gt; markview_ask</span>\n\n' +
        '  <span class="g">Answer received (typed here): markview_ask</span>\n\n' +
        '<span class="hl">\u23fa</span> Naming the tool markview_ask.';
    } else if (mode === 'ansNote') {
      t += '  <span class="g">Answer received (MarkView notification):\n  Follow the browser_* naming</span>\n\n' +
        '<span class="hl">\u23fa</span> Following the browser_* naming.';
    } else if (mode === 'dismissed') {
      t += '  No answer: the question was dismissed in MarkView.\n\n' +
        '<span class="hl">\u23fa</span> No answer. I will keep the working name for now\n  and list the naming as an open point.';
    } else {
      t += '  Waiting for the answer \u00b7 no time limit\n  Answer here or in the MarkView notification.\n\n<span class="u">&gt; </span>';
    }
    return '<div class="term-h">Agents \u00b7 Terminal 2 \u00b7 Claude Code</div><div class="term">' + t + '</div>';
  }

  function settings() {
    return '<div class="sheet"><h3>Settings</h3><div class="sec">Assistants</div>' +
      '<div class="set new"><span>Wait for an answer to a background question</span><span class="num">10</span><span class="dim">minutes</span></div>' +
      '<div class="help">After this time a background call without a terminal continues on the recommendation it sent with the question; ' +
        'dismissing the question does the same at once. The assumption is shown in the notification and in the result. ' +
        'Not affected by this setting: owner-only questions, questions from a visible terminal or a Cockpit step without autopilot ' +
        '(they wait with no time limit), and items that Cockpit autopilot parks for you.</div>' +
      '<div class="foot"><span class="btn">Cancel</span><span class="btn pro">Done</span></div></div>';
  }

  /* ---------- status lines ---------- */
  function sline(work, text, time, fresh) {
    return '<div class="sline"><span class="spin"></span><span class="work">' + esc(work) + '</span><span class="txt' + (fresh ? ' fresh' : '') + '">' +
      esc(text) + '</span><span class="t">' + esc(time) + '</span></div>';
  }
  var sAudit1 = ['Audit', 'Checking module boundaries \u00b7 41 of 126 files', 'note 14:03 \u00b7 running 5 min'];
  var sAudit2 = ['Audit', 'Checking clean code rules \u00b7 88 of 126 files', 'note 14:12 \u00b7 running 14 min'];
  var sAudit3 = ['Audit', 'Writing the report \u00b7 section 2 of 5', 'note 14:14 \u00b7 running 16 min'];
  var sPres1 = ['Presentation', 'Writing slide 6 of 14 \u00b7 Architecture overview', 'note 14:03 \u00b7 running 2 min'];
  var sPres2 = ['Presentation', 'Writing slide 11 of 14 \u00b7 Open risks', 'note 14:12 \u00b7 running 11 min'];

  /* ---------- states ---------- */
  var TAB_AUDIT = ['assistant-questions.md', 'Audit'];
  var TAB_COCK = ['assistant-questions.md', 'Cockpit'];
  var TAB_PRES = ['assistant-questions.md', 'Presentation'];
  var TAB_DOC = ['assistant-questions.md'];

  var screens = [
    { label: 'Background question', group: 'q', tabs: TAB_AUDIT, center: auditRunning('wait'), cards: [nAuditPending], bell: 1, status: [sAudit1],
      note: 'REQ-001, REQ-002. The Audit has no terminal; its question appears as a notification in the window, as plain text, and names the work that asked. ' +
        'The asker\u2019s own recommendation is marked; the person picks an option, writes another answer, or dismisses. The card shows how long is left before the work continues on the recommendation. ' +
        'The Audit\u2019s status line stays while the question is pending (REQ-004).' },
    { label: 'No options', group: 'q', tabs: TAB_DOC, center: doc(), cards: [nPresPending], bell: 1, status: [sPres1],
      note: 'REQ-001. A question without options is accepted: the recommendation is shown as plain text (not rendered as markup) and the person writes the answer.' },
    { label: 'Answered', group: 'q', tabs: TAB_AUDIT, center: auditRunning('run'), cards: [nAuditAnswered], bell: 0, status: [sAudit2],
      note: 'REQ-001, REQ-002. An answer given before the wait elapses is used instead of the recommendation and is delivered to the Audit, which continues.' },
    { label: 'No answer \u00b7 assumed', group: 'q', tabs: TAB_AUDIT, center: auditRunning('run'), cards: [nAuditAssumed], bell: 0, status: [sAudit2],
      note: 'REQ-002. The wait (10 minutes by default) passed with no answer: the question is marked \u201cresolved without an answer\u201d and shows the assumption that was taken.' },
    { label: 'Dismissed \u00b7 assumed at once', group: 'q', tabs: TAB_AUDIT, center: auditRunning('run'), cards: [nAuditDismissed], bell: 0, status: [sAudit1],
      note: 'REQ-002. The person dismissed the background question: the call receives its own recommendation at once, without waiting for the rest of the configured time. ' +
        'The assumption is visible in the notification and later in the result, as when the wait elapses.' },
    { label: 'Assumption in a structured result', group: 'q', tabs: TAB_AUDIT, center: auditResult(), cards: [nAuditDone], bell: 0, status: [],
      note: 'REQ-001, REQ-002, REQ-004. The assumption is also visible in the result of the work that asked. The Audit has structured output: the assistant itself writes the assumption into a separate field of its structured response, and the Audit view shows it. ' +
        'The work ended: its status line is gone and the completion is a notification of kind \u201ccompleted\u201d. <b>Inference:</b> how the result view renders the field.' },
    { label: 'Assumption in a text result', group: 'q', tabs: TAB_PRES, center: presResult(), cards: [nPresDoneAssumed], bell: 0, status: [],
      note: 'REQ-001, REQ-002. A call with text output carries the assumptions it took in a separate section of the text, written by the assistant itself. ' +
        'When no assumption was taken the section is absent and the result is the same as before the feature. <b>Inference:</b> the section title \u201cAssumptions\u201d and its place at the end of the text.' },
    { label: 'Owner-only question', group: 'q', tabs: TAB_AUDIT, center: auditRunning('paused'), cards: [nAuditOwner], bell: 1, status: [sAudit3],
      note: 'REQ-001, REQ-002. A background question marked owner-only: accepted without a recommendation, no timer, never resolved by a recommendation; the work stays paused until the person answers or dismisses. ' +
        '<b>Open:</b> how the mark is expressed in the ask tool. <b>Not specified:</b> what the work receives when such a question is dismissed, so that outcome is not drawn. ' +
        '<b>Inference:</b> the \u201cOwner-only\u201d badge and that the status line keeps the last note while paused.' },
    { label: 'Window not in front', group: 'q', tabs: TAB_AUDIT, center: auditRunning('wait'), cards: [nAuditPending], bell: 1, status: [sAudit1], away: true,
      note: 'REQ-001. MarkView is behind another application: the same question also raises a system notification that shows only the name of the work and that a question is waiting, without the question text. ' +
        '<b>Inference:</b> clicking it brings MarkView to the front with the question open, as Cockpit notices do today.' },

    { label: 'Terminal question', group: 't', tabs: TAB_DOC, center: doc(), cards: [nTerm], bell: 1, status: [], right: terminal('wait'), term: true,
      note: 'REQ-001, REQ-002. A question from a visible terminal: accepted without a recommended answer, waits with no time limit, never resolved by a recommendation. It can be answered in the notification or in the terminal.' },
    { label: 'Answered in the terminal', group: 't', tabs: TAB_DOC, center: doc(), cards: [nTermAnsTerm], bell: 0, status: [], right: terminal('ansTerm'), term: true,
      note: 'REQ-001. The first answer was typed in the terminal: it is delivered once, the notification is closed and shows where the answer was given; a second answer is not accepted. ' +
        '<b>Open:</b> how MarkView recognises terminal input as the answer to the pending question.' },
    { label: 'Answered in the notification', group: 't', tabs: TAB_DOC, center: doc(), cards: [nTermAnsNote], bell: 0, status: [], right: terminal('ansNote'), term: true,
      note: 'REQ-001. The first answer was given in the notification: it reaches the terminal assistant exactly once and the terminal stops waiting.' },
    { label: 'Terminal \u00b7 dismissed', group: 't', tabs: TAB_DOC, center: doc(), cards: [nTermNoAnswer], bell: 0, status: [], right: terminal('dismissed'), term: true,
      note: 'REQ-002. The person dismissed a terminal question: the asker receives an explicit \u201cno answer\u201d result and decides for itself how to proceed; no recommendation is applied.' },
    { label: 'No longer relevant', group: 't', tabs: TAB_DOC, center: doc(), cards: [nStaleCancel, nStaleFail, nStaleTerm, nStaleRestart], bell: 0, status: [],
      note: 'REQ-002, REQ-003. Every wait is bounded by the life of the asker. Four reasons, one card each: the work was cancelled, the step failed, the terminal was closed, MarkView was restarted. ' +
        'Such a question shows the reason, has no answer field, is not resolved by a recommendation and is not delivered again. ' +
        '<b>Inference:</b> that a card remains visible after a restart (pending questions are not stored; whether the \u201cno longer relevant\u201d entry itself is shown after relaunch needs a decision).' },

    { label: 'Cockpit \u00b7 autopilot answered', group: 'c', tabs: TAB_COCK, center: cockpit('resolved'), cards: [], bell: 0, status: [],
      note: 'REQ-003. Autopilot on: it answers the step\u2019s question first. No notification is raised; the question and the answer stay visible in the run\u2019s conversation.' },
    { label: 'Cockpit \u00b7 autopilot parked an item', group: 'c', tabs: TAB_COCK, center: cockpit('parked'), cards: [], bell: 0, status: [],
      note: 'REQ-003, REQ-002. Autopilot on: what it defers to the owner is parked and does not block the run. No notification is raised at this moment; the parked item is neither subject to the wait nor resolved by a recommendation.' },
    { label: 'Cockpit \u00b7 finished, items wait', group: 'c', tabs: TAB_COCK, center: cockpit('finished'), cards: [nCockInfo], bell: 0, status: [],
      note: 'REQ-003. The run finished with two deferred items: exactly one informational notification states how many wait. It has no text-answer field; opening it opens the finished run, ' +
        'where the parked steps are reopened as a new plan, as in the done feature cockpit-runs-to-the-end. <b>Inference:</b> the button label and that an informational notification does not count on the bell.' },
    { label: 'Cockpit \u00b7 autopilot off', group: 'c', tabs: TAB_COCK, center: cockpit('off'), cards: [nCockOff], bell: 1, status: [],
      note: 'REQ-003. Autopilot off: the step\u2019s question appears as an answerable notification as soon as it is asked and waits with no time limit. It can be answered in the notification or in the step\u2019s conversation, or dismissed. One notification, not two.' },
    { label: 'Cockpit \u00b7 answered in the conversation', group: 'c', tabs: TAB_COCK, center: cockpit('ansConv'), cards: [nCockAnsConv], bell: 0, status: [],
      note: 'REQ-003. The answer was given in the step\u2019s conversation: delivered to the step once; the notification is closed with a note saying where the answer was given. ' +
        '<b>Open:</b> how MarkView recognises conversation input as the answer to the pending question.' },
    { label: 'Cockpit \u00b7 answered in the notification', group: 'c', tabs: TAB_COCK, center: cockpit('ansNote'), cards: [nCockAnsNote], bell: 0, status: [],
      note: 'REQ-003. The answer was given in the notification: the notification is closed with that note, the step\u2019s conversation stops waiting, and a second answer is not accepted in either place.' },
    { label: 'Cockpit \u00b7 dismissed', group: 'c', tabs: TAB_COCK, center: cockpit('dismissed'), cards: [nCockNoAnswer], bell: 0, status: [],
      note: 'REQ-003. The person dismissed the step\u2019s question: the step receives an explicit \u201cno answer\u201d result, MarkView applies no recommendation, and the step decides for itself how to proceed. The question can no longer be answered.' },

    { label: 'Progress note', group: 'p', tabs: TAB_DOC, center: doc(), cards: [], bell: 0, status: [sAudit1, sPres1],
      note: 'REQ-004. A background work that has posted at least one progress note through the progress-note tool has one status line that names the work and shows its latest note. A progress note raises no system notification and adds nothing to the notification list.' },
    { label: 'Next note replaces it', group: 'p', tabs: TAB_DOC, center: doc(), cards: [], bell: 0, status: [sAudit2, sPres2], fresh: true,
      note: 'REQ-004. A new note from the same work replaces the text in its line; no second line appears. (The highlight only marks what changed in this preview.)' },
    { label: 'Question, no status line', group: 'p', tabs: TAB_DOC, center: doc(), cards: [nExplPending], bell: 1, status: [sAudit2],
      note: 'REQ-004. \u201cExplain file\u201d asked a question but has posted no progress note: it has no status line (only the Audit, which posted notes, has one). ' +
        'Because it asked a question it counts as a long background work, so its end will be a notification.' },
    { label: 'Work completed', group: 'p', tabs: TAB_DOC, center: doc(), cards: [nPresDone], bell: 0, status: [sAudit2],
      note: 'REQ-004. Kind \u201ccompleted\u201d. The presentation is ready: its status line is removed and its completion is shown as a notification. The Audit is still running and keeps its line.' },
    { label: 'Work failed', group: 'p', tabs: TAB_DOC, center: doc(), cards: [nPresFailed], bell: 0, status: [sAudit2],
      note: 'REQ-004. Kind \u201cfailed\u201d: a work that posted a progress note or asked a question raises a notification that shows the reason for the failure, visibly different from \u201ccompleted\u201d and \u201ccancelled\u201d. ' +
        '<b>Inference:</b> that the status line is removed on failure (the specification says so only for a successful completion), and the wording of the reason.' },
    { label: 'Work cancelled', group: 'p', tabs: TAB_AUDIT, center: auditCancelled(), cards: [nAuditCancelled, nStaleCancel], bell: 0, status: [sPres1],
      note: 'REQ-004, REQ-002. Kind \u201ccancelled\u201d: the Audit was cancelled and raises its own kind of end notification. Its question that was still pending is marked as no longer relevant with the reason and can no longer be answered. ' +
        '<b>Inference:</b> that the status line is removed on cancellation.' },
    { label: 'Short call ends silently', group: 'p', tabs: TAB_DOC, center: docTranslated(), cards: [], bell: 0, status: [sAudit2],
      note: 'REQ-004. \u201cTranslate the selection\u201d posted no progress note and asked no question: it had no status line and its end raises no completion notification and no list entry. Its result appears where it did before the feature.' },

    { label: 'Notification list', group: 'l', tabs: TAB_DOC, center: doc(), list: [nTerm, compact(nCockInfo), compact(nPresDone), compact(nPresFailed), compact(nAuditCancelled), compact(nAuditAssumed), nStaleFail, compact(nAuditAnswered)], bell: 1, status: [sAudit2],
      note: 'The bell opens the list: questions that wait for an answer first, then the informational Cockpit notification, the three kinds of end notification (completed, failed, cancelled), and what was resolved without an answer, marked no longer relevant, or answered. ' +
        'Progress notes never appear here. <b>Inference:</b> the order, how long closed entries stay, and that the bell counts only questions to answer are not specified. (The entries are sample data from different moments, shown together only to compare the kinds.)' },
    { label: 'List \u00b7 empty', group: 'l', tabs: TAB_DOC, center: doc(), list: [], bell: 0, status: [],
      note: 'No questions and no completed work. <b>Inference:</b> the empty text is a proposal.' },
    { label: 'Settings \u00b7 wait time', group: 's', tabs: TAB_DOC, center: doc(), cards: [], bell: 0, status: [], sheet: settings(),
      note: 'REQ-002. The wait for a background call\u2019s question is 10 minutes by default and can be changed in the settings. It does not apply to owner-only questions, a visible terminal, ' +
        'a Cockpit step without autopilot, or items parked by autopilot. <b>Inference:</b> the section and the wording are a proposal.' }
  ];

  /* ---------- rendering ---------- */
  function byId(id) { return document.getElementById(id); }

  function show(index) {
    var s = screens[index];
    byId('tabs').innerHTML = s.tabs.map(function (t, i) {
      return '<div class="tab' + (i === s.tabs.length - 1 ? ' on' : '') + '">' + esc(t) + '</div>';
    }).join('');
    byId('content').innerHTML = s.center;

    var right = byId('right');
    right.className = 'right' + (s.right ? ' show' : '');
    right.innerHTML = s.right || '';
    byId('ib-term').className = 'ib' + (s.term ? ' on' : '');
    byId('ib-audit').className = 'ib' + (s.tabs === TAB_AUDIT ? ' on' : '');
    byId('ib-cockpit').className = 'ib' + (s.tabs === TAB_COCK ? ' on' : '');

    var stack = byId('stack');
    if (s.list) {
      stack.className = 'stack list';
      stack.innerHTML = '<div class="list-h">Notifications<span>' + (s.bell ? s.bell + (s.bell === 1 ? ' question' : ' questions') + ' to answer' : 'nothing to answer') + '</span></div>' +
        (s.list.length ? s.list.map(card).join('') : '<div class="empty"><b>No notifications</b>Questions from assistants and the end of long background work appear here.</div>');
    } else {
      stack.className = 'stack';
      stack.innerHTML = (s.cards || []).map(card).join('');
    }
    byId('bell').className = 'ib bell' + (s.list ? ' open' : '');
    byId('bell-count').textContent = s.bell ? String(s.bell) : '';

    byId('statusbar').innerHTML = (s.status || []).map(function (l) { return sline(l[0], l[1], l[2], !!s.fresh); }).join('');

    var sheet = byId('sheet');
    sheet.className = 'sheet-veil' + (s.sheet ? ' show' : '');
    sheet.innerHTML = s.sheet || '';

    byId('desk').className = 'desk' + (s.away ? ' away' : '');
    /* System notification: only the name of the work and that a question is waiting; no question text (REQ-001). */
    byId('banner').innerHTML = s.away
      ? '<div class="app">M</div><div><div class="bt">MarkView<span>now</span></div><div class="bs">Audit</div>' +
        '<div class="bb">A question is waiting for your answer.</div></div>'
      : '';

    byId('note').innerHTML = s.note;
    var buttons = byId('states').querySelectorAll('button');
    for (var i = 0; i < buttons.length; i++) { buttons[i].className = i === index ? 'on' : ''; }
  }

  var bar = byId('states');
  var lastGroup = null;
  screens.forEach(function (s, i) {
    if (lastGroup !== null && s.group !== lastGroup) {
      var sep = document.createElement('span');
      sep.className = 'sep';
      bar.appendChild(sep);
    }
    lastGroup = s.group;
    var b = document.createElement('button');
    b.textContent = s.label;
    b.onclick = function () { show(i); };
    bar.appendChild(b);
  });

  /* index.html#3 opens the fourth state, for a link or a screenshot. */
  var first = parseInt(location.hash.slice(1), 10);
  show(first >= 0 && first < screens.length ? first : 0);
})();
