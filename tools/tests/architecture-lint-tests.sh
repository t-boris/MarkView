#!/bin/bash
# The architecture lint itself (tools/lint/architecture-lint.sh, FU-28), run against small fixture trees: a clean tree passes,
# and every rule and every ratchet fails with the offending file listed when its rule is broken. It does not lint this
# repository (CI runs the lint for that): the suite must not fail on documentation or unrelated edits. The checks are in
# architecture-lint/, grouped by what the rules guard.
#   tools/tests/architecture-lint-tests.sh
set -euo pipefail
cd "$(dirname "$0")/../.."
# The checks are imported from the source tree: no compiled caches are left in it.
PYTHONDONTWRITEBYTECODE=1 exec python3 tools/tests/architecture-lint/main.py "$PWD/tools/lint/architecture-lint.sh"
