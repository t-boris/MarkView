// Code viewer for MarkView (read-only until the person presses Edit), bundled to vendor/js/codemirror.bundle.js
// as the global `MVCode`. Languages are bundled statically (no dynamic imports),
// so the viewer works offline inside WKWebView.
import { EditorState, Compartment } from "@codemirror/state";
import { EditorView, lineNumbers, highlightActiveLineGutter, highlightSpecialChars,
         drawSelection, highlightActiveLine, keymap } from "@codemirror/view";
import { foldGutter, codeFolding, foldKeymap, bracketMatching, syntaxHighlighting,
         HighlightStyle, StreamLanguage, indentUnit } from "@codemirror/language";
import { defaultKeymap, history, historyKeymap, indentWithTab } from "@codemirror/commands";
import { search, searchKeymap, highlightSelectionMatches, openSearchPanel } from "@codemirror/search";
import { tags as t } from "@lezer/highlight";
import { indentationMarkers } from "@replit/codemirror-indentation-markers";

import { javascript } from "@codemirror/lang-javascript";
import { python } from "@codemirror/lang-python";
import { rust } from "@codemirror/lang-rust";
import { cpp } from "@codemirror/lang-cpp";
import { java } from "@codemirror/lang-java";
import { go } from "@codemirror/lang-go";
import { php } from "@codemirror/lang-php";
import { html } from "@codemirror/lang-html";
import { css } from "@codemirror/lang-css";
import { json } from "@codemirror/lang-json";
import { markdown } from "@codemirror/lang-markdown";
import { sql } from "@codemirror/lang-sql";
import { xml } from "@codemirror/lang-xml";
import { yaml } from "@codemirror/lang-yaml";

import { swift } from "@codemirror/legacy-modes/mode/swift";
import { kotlin, scala, csharp, dart, objectiveC, objectiveCpp } from "@codemirror/legacy-modes/mode/clike";
import { shell } from "@codemirror/legacy-modes/mode/shell";
import { ruby } from "@codemirror/legacy-modes/mode/ruby";
import { lua } from "@codemirror/legacy-modes/mode/lua";
import { dockerFile } from "@codemirror/legacy-modes/mode/dockerfile";
import { toml } from "@codemirror/legacy-modes/mode/toml";
import { perl } from "@codemirror/legacy-modes/mode/perl";
import { r } from "@codemirror/legacy-modes/mode/r";
import { powerShell } from "@codemirror/legacy-modes/mode/powershell";
import { protobuf } from "@codemirror/legacy-modes/mode/protobuf";
import { nginx } from "@codemirror/legacy-modes/mode/nginx";
import { diff } from "@codemirror/legacy-modes/mode/diff";
import { properties } from "@codemirror/legacy-modes/mode/properties";
import { cmake } from "@codemirror/legacy-modes/mode/cmake";
import { haskell } from "@codemirror/legacy-modes/mode/haskell";
import { clojure } from "@codemirror/legacy-modes/mode/clojure";
import { erlang } from "@codemirror/legacy-modes/mode/erlang";
import { groovy } from "@codemirror/legacy-modes/mode/groovy";
import { julia } from "@codemirror/legacy-modes/mode/julia";
import { oCaml, fSharp } from "@codemirror/legacy-modes/mode/mllike";
import { sass } from "@codemirror/legacy-modes/mode/sass";
import { crystal } from "@codemirror/legacy-modes/mode/crystal";

const legacy = (mode) => () => StreamLanguage.define(mode);

// Language ids are chosen on the Swift side (FileType.codeLanguage).
const languages = {
  javascript: () => javascript({ jsx: true }),
  typescript: () => javascript({ jsx: true, typescript: true }),
  python: () => python(), rust: () => rust(), cpp: () => cpp(), c: () => cpp(),
  java: () => java(), go: () => go(), php: () => php(), html: () => html(),
  css: () => css(), scss: () => css(), less: () => css(), json: () => json(),
  markdown: () => markdown(), sql: () => sql(), xml: () => xml(), yaml: () => yaml(),
  swift: legacy(swift), kotlin: legacy(kotlin), scala: legacy(scala), csharp: legacy(csharp),
  dart: legacy(dart), objectivec: legacy(objectiveC), objectivecpp: legacy(objectiveCpp),
  shell: legacy(shell), ruby: legacy(ruby), lua: legacy(lua), dockerfile: legacy(dockerFile),
  toml: legacy(toml), perl: legacy(perl), r: legacy(r), powershell: legacy(powerShell),
  protobuf: legacy(protobuf), nginx: legacy(nginx), diff: legacy(diff),
  properties: legacy(properties), cmake: legacy(cmake), haskell: legacy(haskell),
  clojure: legacy(clojure), erlang: legacy(erlang), groovy: legacy(groovy),
  julia: legacy(julia), ocaml: legacy(oCaml), fsharp: legacy(fSharp), sass: legacy(sass),
  crystal: legacy(crystal),
};

// The colours are the window theme's custom properties (--cm-* in markview-themes.js), so a theme change repaints the
// open code view without rebuilding its state.
function palette() {
  const v = (name) => `var(--cm-${name})`;
  return { bg: v("bg"), fg: v("fg"), gutter: v("gutter"), gutterBg: v("bg"), active: v("active"), sel: v("sel"), kw: v("kw"),
           str: v("str"), num: v("num"), com: v("com"), fn: v("fn"), type: v("type"), prop: v("prop"), op: v("op"),
           tag: v("tag"), marker: v("marker"), match: v("match") };
}

function themeExtensions(dark) {
  const c = palette();
  const base = EditorView.theme({
    "&": { color: c.fg, backgroundColor: c.bg, height: "100%", fontSize: "var(--mv-code-size, 13px)" },
    ".cm-scroller": { fontFamily: "var(--font-mono)", lineHeight: "1.55" },
    ".cm-content": { caretColor: c.fg, padding: "8px 0" },
    ".cm-gutters": { backgroundColor: c.gutterBg, color: c.gutter, border: "none" },
    ".cm-activeLine, .cm-activeLineGutter": { backgroundColor: c.active },
    "&.cm-focused .cm-selectionBackground, .cm-selectionBackground, ::selection": { backgroundColor: c.sel + " !important" },
    ".cm-selectionMatch, .cm-searchMatch": { backgroundColor: c.match },
    ".cm-foldGutter .cm-gutterElement": { cursor: "pointer", color: c.gutter },
    ".cm-foldPlaceholder": { backgroundColor: c.active, border: "none", color: c.gutter },
    ".cm-panels": { backgroundColor: c.active, color: c.fg },
    ".mv-flash": { backgroundColor: "var(--cm-flash)" },
  }, { dark });
  const style = HighlightStyle.define([
    { tag: [t.keyword, t.controlKeyword, t.moduleKeyword, t.operatorKeyword, t.definitionKeyword], color: c.kw },
    { tag: [t.string, t.special(t.string), t.regexp], color: c.str },
    { tag: [t.number, t.bool, t.null, t.atom], color: c.num },
    { tag: [t.comment, t.lineComment, t.blockComment, t.docComment], color: c.com, fontStyle: "italic" },
    { tag: [t.function(t.variableName), t.function(t.propertyName)], color: c.fn },
    { tag: [t.typeName, t.className, t.namespace, t.definition(t.typeName)], color: c.type },
    { tag: [t.propertyName, t.attributeName], color: c.prop },
    { tag: [t.operator, t.punctuation, t.bracket], color: c.op },
    { tag: [t.tagName, t.heading], color: c.tag, fontWeight: "600" },
    { tag: t.meta, color: c.com },
  ]);
  return [base, syntaxHighlighting(style), indentationMarkers({
    colors: { light: c.marker, dark: c.marker, activeLight: c.gutter, activeDark: c.gutter } })];
}

// A viewer's state is one `session`: what it shows now (language, colours, editability, first line number), the two
// compartments that are reconfigured in place, and the listeners of its controller.

function editExtensions(session) {
  return session.editable ? [] : [EditorState.readOnly.of(true), EditorView.editable.of(false)];
}

function notifyLayout(session) { session.layoutListeners.forEach((fn) => fn()); }

function reportUpdate(session, u) {
  if (u.geometryChanged || u.viewportChanged || u.docChanged) notifyLayout(session);
  if (u.docChanged && session.editable) {
    const text = u.state.doc.toString();
    session.changeListeners.forEach((fn) => fn(text));
  }
}

function viewerState(session, doc) {
  const extensions = [
    lineNumbers({ formatNumber: number => String(number + session.startLine - 1) }), highlightActiveLineGutter(),
    highlightSpecialChars(), drawSelection(),
    highlightActiveLine(), codeFolding(), foldGutter(), bracketMatching(),
    highlightSelectionMatches(), search({ top: true }), indentUnit.of("    "),
    session.editing.of(editExtensions(session)), history(),
    EditorView.contentAttributes.of({ tabindex: "0" }),
    keymap.of([...defaultKeymap, ...historyKeymap, ...searchKeymap, ...foldKeymap, indentWithTab]),
    languages[session.language] ? languages[session.language]() : [],
    session.theme.of(themeExtensions(session.dark)),
    EditorView.updateListener.of((u) => reportUpdate(session, u)),
  ];
  return EditorState.create({ doc, extensions });
}

/** The 1-based line number `n`, kept inside the document. */
function clampLine(doc, n) { return Math.min(Math.max(1, n), doc.lines); }

function scrollToCentre(position) { return EditorView.scrollIntoView(position, { y: "center" }); }

/** Whether the view still shows the document, selection and scroll position a navigation left behind. */
function isUntouchedSince(view, navigation) {
  return view.state.doc === navigation.document && view.dom.isConnected &&
    view.state.selection.main.anchor === navigation.from && view.scrollDOM.scrollTop === navigation.originalScroll &&
    !!view.scrollDOM.clientHeight;
}

function scrollAgainIfHidden(view, position) {
  const target = view.coordsAtPos(position), bounds = view.scrollDOM.getBoundingClientRect();
  if (!target || target.top < bounds.top || target.bottom > bounds.bottom) {
    view.dispatch({ effects: scrollToCentre(position) });
  }
}

/** A function that selects 1-based `line`…`endLine` and scrolls it to the centre. */
function lineNavigator(view) {
  let navigationGeneration = 0;
  return (line, endLine) => {
    const document = view.state.doc;
    const from = document.line(clampLine(document, line));
    const to = document.line(clampLine(document, Math.max(line, endLine || line)));
    const generation = ++navigationGeneration;
    const navigation = { document, from: from.from, originalScroll: view.scrollDOM.scrollTop };
    view.dispatch({ selection: { anchor: from.from, head: to.to }, effects: scrollToCentre(from.from) });
    // CodeMirror can consume a scroll request before the target has coordinates. Retry after its
    // first measurement only while this is still the same document, selection, and scroll position.
    requestAnimationFrame(() => {
      if (generation === navigationGeneration && isUntouchedSince(view, navigation)) scrollAgainIfHidden(view, from.from);
    });
  };
}

/** Vertical geometry for margin notes: pixel offsets inside the scrolled content. */
function lineGeometry(view) {
  const doc = view.state.doc;
  const pad = view.documentPadding.top;
  const block = (n) => view.lineBlockAt(doc.line(clampLine(doc, n)).from);
  return {
    scrollTop: view.scrollDOM.scrollTop,
    height: view.contentHeight,
    lineTop: (n) => block(n).top + pad,
    lineBottom: (n) => block(n).bottom + pad,
  };
}

/** Create a viewer inside `parent`; it is read-only until `setEditable(true)`. Returns a small controller. */
function create(parent, { doc = "", language = "", dark = false, startLine = 1 } = {}) {
  const session = {
    language, dark, startLine, editable: false,
    theme: new Compartment(), editing: new Compartment(),
    changeListeners: [], layoutListeners: [],
  };
  const view = new EditorView({ parent, state: viewerState(session, doc) });
  view.scrollDOM.addEventListener("scroll", () => notifyLayout(session), { passive: true });
  return {
    view,
    /** Replace the document (and optionally its language); resets scroll and folds. */
    setDoc(text, nextLanguage, nextStartLine) {
      if (nextLanguage !== undefined) session.language = nextLanguage;
      if (nextStartLine !== undefined) session.startLine = nextStartLine;
      session.editable = false;
      view.setState(viewerState(session, text));
    },
    /** Let the person type (Edit) or lock the text again (Done). A new document starts read-only. */
    setEditable(on) {
      session.editable = !!on;
      view.dispatch({ effects: session.editing.reconfigure(editExtensions(session)) });
      if (session.editable) view.focus();
    },
    isEditable() { return session.editable; },
    /** Call `fn(text)` with the whole text after every change the person makes. */
    onChange(fn) { session.changeListeners.push(fn); },
    getDoc() { return view.state.doc.toString(); },
    setTheme(dark) {
      session.dark = dark;
      view.dispatch({ effects: session.theme.reconfigure(themeExtensions(session.dark)) });
    },
    /** Select 1-based `line`…`endLine` and scroll it to the centre. */
    gotoLine: lineNavigator(view),
    openSearch() { openSearchPanel(view); },
    geometry() { return lineGeometry(view); },
    /** Re-measure after the font size changes (zoom). */
    refresh() { view.requestMeasure(); notifyLayout(session); },
    /** Visible height of the scroller, for "fit the whole file". */
    viewportHeight() { return view.scrollDOM.clientHeight; },
    lineCount() { return view.state.doc.lines; },
    /** Call `fn` whenever scroll position or line geometry changes. */
    onLayout(fn) { session.layoutListeners.push(fn); },
    destroy() { view.destroy(); },
  };
}

window.MVCode = { create, languages: Object.keys(languages) };
