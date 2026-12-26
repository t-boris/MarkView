#!/bin/bash
# Isolated app image with test-only registrations: verifies real runtime discovery.
set -euo pipefail
cd "$(dirname "$0")/../.."
derived="${MARKVIEW_BACKDROP_HOSTED_DERIVED_DATA:-${TMPDIR:-/tmp}/MarkViewBackdropHosted}"
tmp=$(mktemp -d /tmp/mvbackdrophost.XXXXXX)
trap 'rm -rf "$tmp"' EXIT
shopt -s nullglob
run_prebuilt=0
if [ "${MARKVIEW_BACKDROP_PREBUILT:-0}" = 1 ]; then
    plans=("$derived"/Build/Products/MarkView_macosx*-arm64.xctestrun)
    if [ "${#plans[@]}" -eq 1 ] && [ -x "$derived/Build/Products/HostedTests/MarkView.app/Contents/MacOS/MarkView" ] && \
       [ -f "$derived/Build/Products/HostedTests/MarkView.app/Contents/PlugIns/MarkViewHostedTests.xctest/Contents/MacOS/MarkViewHostedTests" ]; then
        run_prebuilt=1
    fi
fi
if [ "$run_prebuilt" = 1 ]; then
    echo 'Using the prebuilt ARM backdrop fixture product'
    MARKVIEW_SOCKET_DIR="$tmp" TEST_RUNNER_MARKVIEW_SOCKET_DIR="$tmp" xcodebuild test-without-building \
      -xctestrun "${plans[0]}" -destination 'platform=macOS,arch=arm64' \
      -resultBundlePath "$tmp/result.xcresult" \
      -test-timeouts-enabled YES -only-testing:MarkViewHostedTests/BackdropRegistryHostTests/testRuntimeDiscovery | tee "$tmp/test.log"
else
    if [ -d "$derived/Build/Products" ]; then
        find "$derived/Build/Products" -maxdepth 1 -name '*.xctestrun' -delete
    fi
    xcodebuild -quiet -project MarkView.xcodeproj -scheme MarkView -configuration HostedTests \
      -derivedDataPath "$derived" CODE_SIGNING_ALLOWED=NO COMPILER_INDEX_STORE_ENABLE=NO \
      'SWIFT_ACTIVE_COMPILATION_CONDITIONS=$(inherited) MARKVIEW_HOSTED_TEST_HOST MARKVIEW_BACKDROP_FIXTURE' \
      build-for-testing
    plans=("$derived"/Build/Products/MarkView_macosx*-arm64.xctestrun)
    if [ "${#plans[@]}" -ne 1 ]; then
        echo "Expected one ARM backdrop xctestrun, found ${#plans[@]}" >&2
        exit 1
    fi
    MARKVIEW_SOCKET_DIR="$tmp" TEST_RUNNER_MARKVIEW_SOCKET_DIR="$tmp" xcodebuild test-without-building \
      -xctestrun "${plans[0]}" -destination 'platform=macOS,arch=arm64' \
      -resultBundlePath "$tmp/result.xcresult" \
      -test-timeouts-enabled YES -only-testing:MarkViewHostedTests/BackdropRegistryHostTests/testRuntimeDiscovery | tee "$tmp/test.log"
fi
python3 - "$tmp/test.log" "$tmp/result.xcresult" <<'PY'
import json, pathlib, subprocess, sys
log = pathlib.Path(sys.argv[1]).read_text(errors='replace')
xcresult = pathlib.Path(sys.argv[2])
passed = "BackdropRegistryHostTests testRuntimeDiscovery]' passed" in log
if not passed and xcresult.exists():
    out = subprocess.run(
        ["xcrun", "xcresulttool", "get", "test-results", "tests", "--path", str(xcresult)],
        capture_output=True, text=True,
    )
    if out.returncode == 0:
        data = json.loads(out.stdout)
        def walk(nodes):
            for node in nodes:
                if node.get("nodeType") == "Test Case" and node.get("name") in (
                    "testRuntimeDiscovery()", "testRuntimeDiscovery"
                ) and node.get("result") == "Passed":
                    return True
                if walk(node.get("children", [])):
                    return True
            return False
        passed = walk(data.get("testNodes", []))
if not passed:
    sys.exit('Backdrop runtime-discovery test was not executed and passed')
PY
