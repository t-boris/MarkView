#!/bin/bash
# Full UI Studio session against shipping types in the isolated app host.
set -euo pipefail
cd "$(dirname "$0")/../.."
export PYTHONPATH="$PWD/tools/tests/studio-python${PYTHONPATH:+:$PYTHONPATH}"
export PYTHONDONTWRITEBYTECODE=1
export PYTHONUNBUFFERED=1
export TEST_RUNNER_PYTHONPATH="$PYTHONPATH"
export TEST_RUNNER_PYTHONDONTWRITEBYTECODE=1
export TEST_RUNNER_PYTHONUNBUFFERED=1
derived="${MARKVIEW_HOSTED_TEST_DERIVED_DATA:-${TMPDIR:-/tmp}/MarkViewHostedTestsDerived}"
socket_dir=$(mktemp -d /tmp/mvstudiohost.XXXXXX)
trap 'rm -rf "$socket_dir"' EXIT
case "${MARKVIEW_STUDIO_TEST_PART:-all}" in
  all) selection=(MarkViewHostedTests/UIStudioSessionHostTests) ;;
  session) selection=(
    MarkViewHostedTests/UIStudioSessionHostTests/testSession
    MarkViewHostedTests/UIStudioSessionHostTests/testSessionSelectionTrackingAndRecording
    MarkViewHostedTests/UIStudioSessionHostTests/testSessionContextChanges
    MarkViewHostedTests/UIStudioSessionHostTests/testSessionImagesBrowserAndStandIns
  ) ;;
  network) selection=(MarkViewHostedTests/UIStudioSessionHostTests/testEnvironmentAndNetworking) ;;
  recovery) selection=(
    MarkViewHostedTests/UIStudioSessionHostTests/testAuthenticationAndRecovery
    MarkViewHostedTests/UIStudioSessionHostTests/testRecoveryFixDataAndDynamicServer
  ) ;;
  planned)
    set --
    while IFS= read -r test_id; do
      [[ "$test_id" == MarkViewHostedTests/UIStudioSessionHostTests/* ]]
      set -- "$@" "$test_id"
    done < "${MARKVIEW_HOSTED_SELECTION_FILE:?missing planned UI Studio selection}"
    test "$#" -gt 0
    ;;
  *) echo "Unknown UI Studio test part: $MARKVIEW_STUDIO_TEST_PART" >&2; exit 2 ;;
esac
if [[ "${#selection[@]}" -gt 0 ]]; then set -- "${selection[@]}"; fi
selectors=()
for test_id in "$@"; do selectors+=("-only-testing:$test_id"); done
MARKVIEW_SOCKET_DIR="$socket_dir" TEST_RUNNER_MARKVIEW_SOCKET_DIR="$socket_dir" xcodebuild -project MarkView.xcodeproj -scheme MarkView -configuration HostedTests \
  -derivedDataPath "$derived" CODE_SIGNING_ALLOWED=NO \
  "${selectors[@]}" test
