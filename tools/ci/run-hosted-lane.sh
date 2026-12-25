#!/bin/bash
# Called sequentially by the CI planner. App hosts on one machine share UserDefaults
# and CPU, including when the scripts give them different temporary homes.
set -euo pipefail
group=$1
shift
case "$group" in
  standard|studio)
    test "$#" -gt 0
    selection=$(mktemp "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/mv-hosted-selection.XXXXXX")
    trap 'rm -f "$selection"' EXIT
    printf '%s\n' "$@" > "$selection"
    export MARKVIEW_HOSTED_SELECTION_FILE="$selection"
    if [[ "$group" == standard ]]; then
      MARKVIEW_QA_HOST_PART=planned ./tools/tests/run.sh qa-web-fault-tests
    else
      MARKVIEW_STUDIO_TEST_PART=planned ./tools/tests/run.sh ui-studio-session-tests
    fi
    ;;
  qa-isolated) MARKVIEW_QA_HOST_PART=isolated ./tools/tests/run.sh qa-web-fault-tests ;;
  terminal-host-tests|workflow-editor-layout-tests|welcome-screen-tests|theme-web-tests|research-map-web-tests|ui-studio-web-tests|project-ai-choice-tests)
    ./tools/tests/run.sh "$group" ;;
  *) echo "Unknown hosted selection: $group" >&2; exit 2 ;;
esac
