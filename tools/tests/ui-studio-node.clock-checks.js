// Checks of what a scenario process sees of the test clock, time zone and locale: in a request and outside one,
// without a clock file, in a running server, a worker thread, forked children and development server endpoints.
'use strict';
const fs = require('fs');
const path = require('path');
const {
  preload, work, childScript, DAY, TEST_TIME, REAL_NUMBER, TEST_NUMBER, check, writeClock, startClock, moveClock,
  currentAnchor, testRange, realRange, within, hasValues, baseEnv, studioEnv, runSync, runLive, sleep
} = require('./ui-studio-node.harness.js');
const {
  CHILD_SOURCE, activeScenario, inactiveScenario, liveScenario, devEndpointScenario, workerScenario, forkScenario
} = require('./ui-studio-node.scenarios.js');

// `span` holds the real times around the run (t0, t1) and the test clock's range in between.
function checkRequestDates(r, span) {
  const range = span.test;
  check('in a request: Date.now() is the test time plus the elapsed real time', within(r.now, range), r.now - TEST_TIME);
  check('in a request: new Date() is the test time', within(r.newDate, range), r.newDate - TEST_TIME);
  check('in a request: new Date().getFullYear() is the test year', r.year === 2024, r.year);
  check('in a request: Date() returns a string of test now', r.dateCallType === 'string' && r.dateCall.indexOf('Feb 29 2024') >= 0 &&
    r.dateCall.indexOf('GMT-0600') >= 0, r.dateCall);
  check('new Date(0) is unchanged', r.epoch === '1970-01-01T00:00:00.000Z', r.epoch);
  check('new Date(y, m, d, h) is unchanged', r.parts === '8/2020', r.parts);
  check('new Date(string) is unchanged', r.isoString === 1577836800000, r.isoString);
  check('Date.UTC and Date.parse are unchanged', r.utc === 1577836800000 && r.parse === 1577836800000, [r.utc, r.parse]);
  check('instanceof Date, its tag and constructor hold', r.instance && r.tag === '[object Date]' && r.ctor, [r.instance, r.tag, r.ctor]);
  check('Date keeps its name, length and prototype', r.shape === 'Date/7/true', r.shape);
  check('dates Node creates (fs.Stats) are instanceof Date', r.nodeDate === true);
  check('in a request: a subclass of Date works', r.subclass === true);
  check('in a request: performance.now() stays on the real clock', within(r.performance, [span.t0 - 2000, span.t1 + 2000]), r.performance - span.t0);
}

function checkRequestLocale(r) {
  check('TZ is the scenario zone', r.tz === 'America/Chicago', r.tz);
  check('getHours() follows the scenario zone', r.hours === 6, r.hours);
  check('Intl resolves the scenario zone', r.intlZone === 'America/Chicago', r.intlZone);
  check('in a request: Number toLocaleString() uses the scenario locale', r.number === TEST_NUMBER, r.number);
  check('in a request: an explicit locale is respected', hasValues(r, {
    numberExplicit: REAL_NUMBER, numberFormatExplicit: REAL_NUMBER, intlLocaleExplicit: 'en-US', dateLocaleExplicit: '1/15/2026'
  }), [r.numberExplicit, r.numberFormatExplicit, r.intlLocaleExplicit, r.dateLocaleExplicit]);
  check('in a request: Intl.NumberFormat with and without new', r.numberFormat === TEST_NUMBER + ' ' + TEST_NUMBER, r.numberFormat);
  check('in a request: Intl.DateTimeFormat().resolvedOptions().locale', r.intlLocale === 'de-DE', r.intlLocale);
  check('in a request: toLocaleDateString/TimeString use locale and zone', hasValues(r, { dateLocale: '15.1.2026', timeLocale: '06:00:00' }),
    [r.dateLocale, r.timeLocale]);
  check('in a request: localeCompare uses the locale, an explicit one is respected', r.compare === '-1/1', r.compare);
  check('in a request: Collator, ListFormat, RelativeTimeFormat, PluralRules',
    hasValues(r, { collator: true, list: 'a und b', relative: 'in 1 Tag', plural: true }), [r.collator, r.list, r.relative, r.plural]);
  check('wrapped Intl keeps instanceof, name and statics', r.intlShape === 'true/NumberFormat/1', r.intlShape);
  if (r.navigator !== null) check('in a request: navigator.language follows the locale', r.navigator === 'de-DE,de-DE', r.navigator);
}

function checkRequestContinuations(r, range) {
  check('in a request: test time and locale after await', within(r.afterAwait.now, range) && r.afterAwait.number === TEST_NUMBER, r.afterAwait);
  check('in a request: test time and locale in a setTimeout of the handler', within(r.inTimeout.now, range) && r.inTimeout.number === TEST_NUMBER, r.inTimeout);
  check('in a request: test time while the response streams', r.streamed.length > 60 && r.streamed.every(function (now) { return within(now, range); }),
    r.streamed.filter(function (now) { return !within(now, range); }).slice(0, 3));
  check('requiring a second copy returns the first one', r.sameApi === true);
  check('a second copy does not shift the clock again', within(r.nowAfterSecond, range), r.nowAfterSecond - TEST_TIME);
}

function checkOutsideValues(o, span) {
  const real = realRange(span.t0, span.t1);
  const year = new Date(span.t0).getFullYear();
  check('outside a request: Date.now(), new Date() and Date() keep the real clock', within(o.now, real) && within(o.newDate, real) &&
    o.year === year && o.dateCall.indexOf(String(year)) >= 0, [o.now - span.t0, o.year, o.dateCall]);
  const processLocale = hasValues(o, {
    number: REAL_NUMBER, intlLocale: 'en-US', numberFormat: REAL_NUMBER + ' ' + REAL_NUMBER, dateLocale: '1/15/2026',
    compare: '-1/1', list: 'a and b'
  });
  check('outside a request: the default locale stays the process one',
    processLocale && (o.navigator === null || o.navigator === 'en-US,en-US'),
    [o.number, o.intlLocale, o.numberFormat, o.dateLocale, o.compare, o.list, o.navigator]);
  check('outside a request: the zone is process-wide', o.tz === 'America/Chicago' && o.hours === 6, [o.tz, o.hours]);
}

function checkAroundRequest(result, span) {
  const r = result.inside;
  const real = realRange(span.t0, span.t1);
  const onReal = function (tick) { return within(tick.now, real) && tick.number === REAL_NUMBER; };
  // r.performance is the real time at which the handler started.
  const during = result.ticks.filter(function (tick) { return tick.now >= r.performance; });
  check('a timer started before the server keeps the real clock and locale while a request runs',
    during.length >= 3 && result.ticks.every(onReal),
    result.ticks.filter(function (tick) { return !onReal(tick); }).slice(0, 3));
  check('the client of the request keeps the real clock', onReal(result.after), result.after);
}

function checkActive() {
  startClock({ timeZone: 'America/Chicago', locale: 'de-DE' });
  const t0 = Date.now();
  const result = runSync(activeScenario, studioEnv(preload));
  const t1 = Date.now();
  if (result.error || !result.inside) return check('active scenario ran', false, result.error || result);
  const span = { t0: t0, t1: t1, test: testRange(t0, t1) };
  checkRequestDates(result.inside, span);
  checkRequestLocale(result.inside);
  checkRequestContinuations(result.inside, span.test);
  checkOutsideValues(result.outside, span);
  checkAroundRequest(result, span);
}

function checkInactive() {
  const variants = [
    ['no clock variable', baseEnv({ NODE_OPTIONS: '--require "' + preload + '"' }), null],
    ['a clock file that is not JSON', studioEnv(preload), 'half {"testTime": 17'],
    ['a clock file with a wrong testTime', studioEnv(preload), JSON.stringify({ testTime: 'soon', anchor: 1, timeZone: 'America/Chicago' })],
    ['a missing clock file', studioEnv(preload, { MARKVIEW_STUDIO_CLOCK: path.join(work, 'missing.json') }), null],
    ['a relative clock path', studioEnv(preload, { MARKVIEW_STUDIO_CLOCK: 'clock.json' }), null]
  ];
  variants.forEach(function (variant) {
    if (variant[2] !== null) writeClock(variant[2]);
    const t0 = Date.now();
    const r = runSync(inactiveScenario, variant[1]);
    const t1 = Date.now();
    const unchanged = within(r.now, realRange(t0, t1)) && r.nativeDate === true && r.hooked === false &&
      r.number === REAL_NUMBER && r.tz === 'Asia/Tokyo' && r.hours === 21;
    check(variant[0] + ': nothing changes', unchanged, r);
  });
}

function checkFirstLine(first, t0, live) {
  check('a running server starts on the test clock', first && first.inside.year === 2024 && first.inside.tz === 'America/Chicago' &&
    first.inside.hours === 6 && first.inside.number === TEST_NUMBER, first || live.stderr());
  check('a running server keeps the real clock outside requests', first && within(first.outside.now, realRange(t0, first.receivedAt)) &&
    first.outside.number === REAL_NUMBER, first && first.outside);
}

async function checkHalfWrittenClock(live) {
  writeClock('{"testTime": 19');
  await sleep(700);
  const kept = live.lines[live.lines.length - 1];
  check('a half-written clock file keeps the last good configuration', kept && kept.inside.year === 2024 &&
    kept.inside.tz === 'America/Chicago' && kept.inside.number === TEST_NUMBER, kept);
}

function checkNewTestTime(moved, written, later) {
  check('a rewritten clock file is picked up within a second', moved && moved.receivedAt - written <= 1000,
    moved ? moved.receivedAt - written : 'not picked up in 3 s');
  check('the new test time continues from its anchor', moved && within(moved.inside.now, testRange(written, moved.receivedAt, later)),
    moved && moved.inside.now - later);
}

function checkNewZoneAndLocale(moved, written) {
  check('a dropped zone restores the original TZ', moved && moved.inside.tz === 'Asia/Tokyo' && moved.inside.hours === 21, moved);
  check('a changed locale is applied', moved && moved.inside.number === new Intl.NumberFormat('fr-FR').format(1234.5), moved && moved.inside.number);
  check('outside requests the clock stays real after the rewrite', moved && within(moved.outside.now, realRange(written, moved.receivedAt)) &&
    moved.outside.number === REAL_NUMBER, moved && moved.outside);
}

async function checkRewrittenClock(live) {
  const later = Date.UTC(2030, 5, 1, 12);
  const written = Date.now();
  moveClock({ testTime: later, anchor: written, timeZone: null, locale: 'fr-FR' });
  const moved = await live.waitFor(function (line) { return line.inside.year === 2030; }, 3000);
  checkNewTestTime(moved, written, later);
  checkNewZoneAndLocale(moved, written);
}

async function checkRestoredRealClock(live) {
  const real = Date.now();
  writeClock({ testTime: null, timeZone: 'Europe/Berlin', locale: null });
  const plain = await live.waitFor(function (line) { return line.inside.tz === 'Europe/Berlin'; }, 3000);
  check('a file without testTime and locale returns requests to the real clock and locale', plain &&
    within(plain.inside.now, realRange(real, plain.receivedAt)) && plain.inside.hours === 13 && plain.inside.number === REAL_NUMBER, plain);
}

async function checkLive() {
  startClock({ timeZone: 'America/Chicago', locale: 'de-DE' });
  const t0 = Date.now();
  const live = runLive(liveScenario, studioEnv(preload));
  try {
    const first = await live.waitFor(function () { return true; }, 5000);
    checkFirstLine(first, t0, live);
    await checkHalfWrittenClock(live);
    await checkRewrittenClock(live);
    await checkRestoredRealClock(live);
  } finally {
    live.stop();
  }
}

function checkWorker() {
  startClock({ locale: 'de-DE' });
  const t0 = Date.now();
  const r = runSync(workerScenario, studioEnv(preload));
  const t1 = Date.now();
  check('a worker thread serving a request sees the test clock and locale there', r.inside && within(r.inside.now, testRange(t0, t1)) &&
    r.inside.number === TEST_NUMBER, r);
  check('a worker thread keeps the real clock and locale outside requests', r.outside && within(r.outside.now, realRange(t0, t1)) &&
    r.outside.number === REAL_NUMBER, r);
}

function checkPlainChild(plain, t0, parent) {
  check('a forked child that serves no requests keeps the real clock and locale', plain &&
    within(plain.outside.now, realRange(t0, plain.receivedAt)) && plain.outside.year === new Date(t0).getFullYear() &&
    plain.outside.number === REAL_NUMBER, plain || parent.stderr());
  check('a forked child inherits the scenario zone', plain && plain.outside.tz === 'America/Chicago' && plain.outside.hours === 6, plain);
}

function checkTwiceChild(twice, t0, parent) {
  check('a forked child that loads the preload twice sees the test clock once in a request', twice &&
    within(twice.inside.now, testRange(t0, twice.receivedAt)) && twice.inside.year === 2024 && twice.inside.number === TEST_NUMBER,
  twice || parent.stderr());
  check('a forked child that loads the preload twice keeps the real clock outside requests', twice &&
    within(twice.outside.now, realRange(t0, twice.receivedAt)) && twice.outside.number === REAL_NUMBER, twice);
}

async function checkRestoredZone(parent) {
  const written = Date.now();
  writeClock({ testTime: TEST_TIME, anchor: currentAnchor(), timeZone: null, locale: 'de-DE' });
  const restored = await parent.waitFor(function (l) { return l.who === 'plain' && l.receivedAt > written && l.outside.tz !== 'America/Chicago'; }, 3000);
  check("a child restores the server's own TZ, not the inherited one", restored && restored.outside.tz === 'Asia/Tokyo' &&
    restored.outside.hours === 21, restored);
}

async function checkFork() {
  fs.writeFileSync(childScript, CHILD_SOURCE);
  startClock({ timeZone: 'America/Chicago', locale: 'de-DE' });
  const t0 = Date.now();
  const parent = runLive(forkScenario, studioEnv(preload));
  try {
    const plain = await parent.waitFor(function (l) { return l.who === 'plain'; }, 5000);
    checkPlainChild(plain, t0, parent);
    const twice = await parent.waitFor(function (l) { return l.who === 'twice' && l.inside; }, 5000);
    checkTwiceChild(twice, t0, parent);
    await checkRestoredZone(parent);
  } finally {
    parent.stop();
  }
}

function checkDevEndpoints() {
  startClock({});
  const t0 = Date.now();
  const result = runSync(devEndpointScenario, studioEnv(preload));
  const t1 = Date.now();
  const onTest = function (answer) {
    return answer && within(answer.now, testRange(t0, t1)) && within(answer.later, testRange(t0, t1));
  };
  const onReal = function (answer) {
    return answer && within(answer.now, realRange(t0, t1)) && within(answer.later, realRange(t0, t1));
  };
  check('BUG-081 a page request, and work it starts, follow the test clock', onTest(result['/']), result['/'] || result.error);
  check('BUG-081 lazy compilation and hot updates keep the real clock, also in the work they start',
    onReal(result['/lazy-compilation-using-abc%2Fdef']) && onReal(result['/main.0a1b.hot-update.json']),
    [result['/lazy-compilation-using-abc%2Fdef'], result['/main.0a1b.hot-update.json']]);
  check('BUG-081 hot-reload channels keep the real clock', onReal(result['/__webpack_hmr']) && onReal(result['/rsbuild-hmr?x=1']),
    [result['/__webpack_hmr'], result['/rsbuild-hmr?x=1']]);
  check('BUG-081 an endpoint name in the query is still a page request', onTest(result['/orders?view=lazy-compilation-using-']),
    result['/orders?view=lazy-compilation-using-']);
}

module.exports = { checkActive, checkInactive, checkLive, checkWorker, checkFork, checkDevEndpoints };
