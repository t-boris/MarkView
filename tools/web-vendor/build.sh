#!/bin/bash
# Build the browser bundles MarkView ships (offline; nothing loads from a CDN).
#   npm ci && ./build.sh
set -euo pipefail
cd "$(dirname "$0")"
OUT=../../MarkView/Resources/Editor/vendor/js

node build-editor.mjs > ../../MarkView/Resources/Editor/js/editor.bundle.js

npx esbuild codemirror-entry.js --bundle --minify --format=iife --target=safari15 \
    --legal-comments=eof --outfile="$OUT/codemirror.bundle.js"

npx esbuild data-entry.js --bundle --minify --format=iife --target=safari15 \
    --loader:.wasm=binary --platform=browser --external:fs --external:path --external:crypto \
    --external:node:crypto --external:node:fs --external:node:path \
    --legal-comments=eof --outfile="$OUT/data.bundle.js"

npx esbuild xterm-entry.js --bundle --minify --format=iife --target=safari15 \
    --legal-comments=eof --outfile="$OUT/xterm.bundle.js"
cp node_modules/@xterm/xterm/css/xterm.css ../../MarkView/Resources/Editor/vendor/css/xterm.css

npx esbuild three-entry.js --bundle --minify --format=iife --target=safari15 \
    --legal-comments=eof --outfile="$OUT/three.bundle.js"

cp node_modules/cytoscape/dist/cytoscape.min.js "$OUT/cytoscape.min.js"
cp node_modules/elkjs/lib/elk.bundled.js "$OUT/elk.bundled.js"
cp node_modules/cytoscape-elk/dist/cytoscape-elk.js "$OUT/cytoscape-elk.js"
# Tailwind v4 in the browser, for prototypes made from the code of a Tailwind app (BUG-063); written into the prototype, never loaded from a CDN.
cp node_modules/@tailwindcss/browser/dist/index.global.js "$OUT/tailwind-browser.js"

# Turndown + GFM plugin (AR-03: vendored locally, never loaded from a CDN) and DOMPurify (AR-01: Markdown HTML sanitization).
npx esbuild node_modules/turndown/dist/turndown.js --minify --target=safari15 \
    --legal-comments=eof --outfile="$OUT/turndown.min.js"
npx esbuild node_modules/turndown-plugin-gfm/dist/turndown-plugin-gfm.js --minify --target=safari15 \
    --legal-comments=eof --outfile="$OUT/turndown-plugin-gfm.min.js"
cp node_modules/dompurify/dist/purify.min.js "$OUT/dompurify.min.js"

ls -la "$OUT"/data.bundle.js "$OUT"/xterm.bundle.js "$OUT"/three.bundle.js "$OUT"/codemirror.bundle.js "$OUT"/cytoscape.min.js "$OUT"/elk.bundled.js "$OUT"/cytoscape-elk.js "$OUT"/tailwind-browser.js "$OUT"/turndown.min.js "$OUT"/turndown-plugin-gfm.min.js "$OUT"/dompurify.min.js
