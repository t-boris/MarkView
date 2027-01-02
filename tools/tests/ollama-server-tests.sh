#!/bin/bash
# The Ollama model server: its client against a local stand-in server, and one run through CLICompletion (in an isolated home, so
# the address in Settings is not the person's).
set -euo pipefail
cd "$(dirname "$0")/../.."
tmp=$(mktemp -d /tmp/mvollama.XXXXXX)
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/home"
export TEST_RUNNER_CFFIXED_USER_HOME="$tmp/home"
derived="${MARKVIEW_HOSTED_TEST_DERIVED_DATA:-${TMPDIR:-/tmp}/MarkViewHostedTestsDerived}"
MARKVIEW_SOCKET_DIR="$tmp" TEST_RUNNER_MARKVIEW_SOCKET_DIR="$tmp" xcodebuild -project MarkView.xcodeproj -scheme MarkView -configuration HostedTests \
  -derivedDataPath "$derived" CODE_SIGNING_ALLOWED=NO -test-timeouts-enabled YES \
  -only-testing:MarkViewHostedTests/OllamaServerHostTests test | tee "$tmp/test.log"
python3 - "$tmp/test.log" <<'PY'
import pathlib,sys
log=pathlib.Path(sys.argv[1]).read_text(errors='replace')
tests=["testAnAddressIsTypedTheWayAPersonWritesIt","testTheContextGrowsWithThePromptInSteps","testAStructuredAnswerStreamsAndReportsItsTokens",
       "testAFreeAnswerAsksForNoFormat","testACutAnswerIsAnErrorAndNotAnAnswer","testAnAnswerThatStopsBeforeItIsDoneIsAnError",
       "testTheServersOwnErrorIsReported","testAPromptThatDoesNotFitTheModelIsNeverSent","testTheModelsAndTheVersionAreListed",
       "testAnAddressThatAnswersNothingIsNamed","testARunOnTheServerThroughTheAppsPath"]
missing=[t for t in tests if f"OllamaServerHostTests {t}]' passed" not in log]
if missing:
    sys.exit("These Ollama checks were not executed and passed (a skipped check is a failure): " + ", ".join(missing))
PY
