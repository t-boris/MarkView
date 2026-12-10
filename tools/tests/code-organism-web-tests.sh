#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
node tools/tests/code-organism-web-tests.mjs
