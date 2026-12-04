#!/usr/bin/env bash
set -euo pipefail

output=${1:?Pass a directory for the Calendar XCTest logs and result bundles}
if ! command -v xcodebuild >/dev/null || ! command -v xcodegen >/dev/null; then
  echo 'INCONCLUSIVE: this audit needs Xcode and XcodeGen on a macOS desktop' >&2
  exit 2
fi
mkdir -p "$output"
output=$(cd "$output" && pwd)
validation=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
repo=$(git -C "$validation" rev-parse --show-toplevel)
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
before=d977621c03db2f4ba6a4a858f3069a44863c40a2
after=f189df44dedd70519d5ca535a633b59af1e5abdd
source_path=shadcn/iosApp/Sources/ComposeFoundationSwiftUI
printf 'before %s\nafter %s\n' "$before" "$after" > "$output/revisions.txt"

audit() {
  local mode=$1 revision=$2 unfiltered=$3
  local directory="$scratch/$mode"
  local result="$output/$mode.xcresult"
  local test_status=0
  local file
  if [[ -e "$result" ]]; then
    printf 'Use a fresh directory for the XCTest result bundle: %s\n' "$result" >&2
    return 1
  fi
  mkdir -p "$directory/App" "$directory/Tests" || return 1
  cp "$validation/CalendarCaptionUITests/AuditApp.swift" "$directory/App/" || return 1
  cp "$validation/CalendarCaptionUITests/CaptionKeysTests.swift" "$directory/Tests/" || return 1
  for file in Foundation{Theme,Calendar,CalendarNavigation,CalendarSelection}.swift; do
    git -C "$repo" show "$revision:$source_path/$file" > "$directory/App/$file" || return 1
  done
  cat > "$directory/project.yml" <<YAML
name: CalendarCaptionAudit
options:
  deploymentTarget:
    macOS: '14.0'
settings:
  base:
    SWIFT_VERSION: '6.0'
    CODE_SIGN_IDENTITY: '-'
    CODE_SIGN_STYLE: Manual
targets:
  CalendarCaptionApp:
    type: application
    platform: macOS
    sources: App
    settings:
      base:
        PRODUCT_BUNDLE_IDENTIFIER: com.composefoundation.calendar-caption-xcuitest
        GENERATE_INFOPLIST_FILE: YES
    scheme:
      testTargets:
        - CalendarCaptionUITests
      environmentVariables:
        CALENDAR_EXPECT_UNFILTERED: '$unfiltered'
        CALENDAR_XCUITEST_QUALIFIED: '$directory/qualified'
  CalendarCaptionUITests:
    type: bundle.ui-testing
    platform: macOS
    sources: Tests
    dependencies:
      - target: CalendarCaptionApp
    settings:
      base:
        PRODUCT_BUNDLE_IDENTIFIER: com.composefoundation.calendar-caption-xcuitest.tests
        GENERATE_INFOPLIST_FILE: YES
        TEST_TARGET_NAME: CalendarCaptionApp
YAML
  if ! (cd "$directory" && xcodegen generate) > "$output/$mode-project.log" 2>&1; then
    cat "$output/$mode-project.log"
    return 1
  fi
  local command=(xcodebuild -project "$directory/CalendarCaptionAudit.xcodeproj" -scheme CalendarCaptionApp
                 -destination 'platform=macOS' -derivedDataPath "$directory/build" -parallel-testing-enabled NO)
  if ! "${command[@]}" build-for-testing > "$output/$mode-build.log" 2>&1; then
    cat "$output/$mode-build.log"
    return 1
  fi
  "${command[@]}" test-without-building -resultBundlePath "$result" -test-timeouts-enabled YES \
    -default-test-execution-time-allowance 60 -maximum-test-execution-time-allowance 120 \
    > "$output/$mode-test.log" 2>&1 || test_status=$?
  if [[ -f "$directory/qualified" ]]; then cp "$directory/qualified" "$output/$mode-qualification.txt" || return 1; fi
  if ! xcrun xcresulttool get test-results summary --path "$result" > "$output/$mode-summary.json" 2>> "$output/$mode-test.log"; then
    tail -n 80 "$output/$mode-test.log"
    echo "INCONCLUSIVE: $mode XCTest did not produce an inspectable UI test result"
    return 2
  fi
  "${COMPONENT_AUDIT_PYTHON:-python3}" - "$output/$mode-summary.json" "$mode" "$test_status" "$directory/qualified" <<'PYTHON'
import json
from pathlib import Path
import sys

summary = json.loads(Path(sys.argv[1]).read_text())
mode, status, receipt = sys.argv[2:]
if (not Path(receipt).is_file() or Path(receipt).read_text().strip() != "Stock NSTextField and NSPopUpButton qualified"
        or summary.get("skippedTests", 0) > 0):
    print(f"INCONCLUSIVE: {mode} lacked a stock keyboard or initial native caption prerequisite", file=sys.stderr)
    sys.exit(2)
if summary.get("failedTests", 0) > 0:
    sys.exit(f"FAIL: {mode} Calendar caption XCTest failed; see the attachment and the test log")
if status != "0" or summary.get("passedTests") != 1 or summary.get("totalTestCount") != 1:
    print(f"INCONCLUSIVE: {mode} did not complete the one expected UI test", file=sys.stderr)
    sys.exit(2)
print(f"PASS: {mode} XCTest qualified stock controls and verified native Calendar Return and Escape")
PYTHON
}

status=0
for mode in before after; do
  revision="$after"
  unfiltered=0
  if [[ "$mode" == before ]]; then revision="$before"; unfiltered=1; fi
  result=0
  audit "$mode" "$revision" "$unfiltered" || result=$?
  printf '%s\t%s\n' "$mode" "$result" >> "$output/results.tsv"
  if [[ "$result" == 1 || "$status" == 0 ]]; then status=$result; fi
done
exit "$status"
