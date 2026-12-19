#!/bin/bash
# Manual live check of the feature discussion (BUG-153) with a real assistant: a blank preview is repaired, an instruction becomes
# a decision written into the specification and the preview, a question changes nothing.
#   bash tools/tests/discussion-live-run.sh <assistant: claude | codex | ...>
set -euo pipefail
cd "$(dirname "$0")/../.."
[ "$#" -eq 1 ] || { echo "usage: $0 <assistant: claude | codex | ...>"; exit 2; }
export TEST_RUNNER_MARKVIEW_LIVE_DISCUSSION="$1"
derived="${MARKVIEW_HOSTED_TEST_DERIVED_DATA:-${TMPDIR:-/tmp}/MarkViewHostedTestsDerived}"
socket_dir=$(mktemp -d /tmp/mvdiscussion.XXXXXX)
trap 'rm -rf "$socket_dir"' EXIT
MARKVIEW_SOCKET_DIR="$socket_dir" TEST_RUNNER_MARKVIEW_SOCKET_DIR="$socket_dir" xcodebuild -project MarkView.xcodeproj -scheme MarkView -configuration HostedTests \
  -derivedDataPath "$derived" CODE_SIGNING_ALLOWED=NO -test-timeouts-enabled NO \
  -only-testing:MarkViewHostedTests/FeaturePreviewHostTests/testTheDiscussionWithTheRealAssistant test 2>&1 | tee "$socket_dir/test.log"
grep -F "Test Case '-[MarkViewHostedTests.FeaturePreviewHostTests testTheDiscussionWithTheRealAssistant]' passed" "$socket_dir/test.log" >/dev/null || {
  echo "The live discussion did not pass" >&2; exit 1;
}
