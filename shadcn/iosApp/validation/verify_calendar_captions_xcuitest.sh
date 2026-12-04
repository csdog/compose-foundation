#!/usr/bin/env bash
set -euo pipefail

output=${1:?Pass a directory for the Calendar XCTest text report}
if ! command -v xcodebuild >/dev/null || ! command -v xcodegen >/dev/null; then
  echo 'INCONCLUSIVE: this audit needs Xcode and XcodeGen on a macOS desktop' >&2
  exit 2
fi
mkdir -p "$output"
output=$(cd "$output" && pwd -P)
validation=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
repo=$(git -C "$validation" rev-parse --show-toplevel)
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
# Keep result bundles, which include recordings and screenshots, out of the text report.
raw_results="$scratch"
if [[ -n "${CALENDAR_XCUITEST_RAW_RESULTS_DIR:-}" ]]; then
  mkdir -p "$CALENDAR_XCUITEST_RAW_RESULTS_DIR"
  raw_results=$(cd "$CALENDAR_XCUITEST_RAW_RESULTS_DIR" && pwd -P)
  case "$raw_results/" in
    "$output/"*) echo 'Use a separate directory for CALENDAR_XCUITEST_RAW_RESULTS_DIR' >&2; exit 1 ;;
  esac
fi
before=d977621c03db2f4ba6a4a858f3069a44863c40a2
# Set CALENDAR_XCUITEST_AFTER_REVISION=HEAD to run the filtered case on a formal candidate.
default_after=f189df44dedd70519d5ca535a633b59af1e5abdd
resize_rtl=${CALENDAR_XCUITEST_RESIZE_RTL:-0}
resize_key=${CALENDAR_XCUITEST_RESIZE_KEY:-space}
resize_entry=${CALENDAR_XCUITEST_RESIZE_ENTRY:-keyboard}
case "${CALENDAR_XCUITEST_MODE:-captions}" in
  captions) modes=(before after); test_name=testCalendarCaptionKeys ;;
  resize) modes=(resize); test_name=testCalendarNextFocusAfterResize; default_after=HEAD ;;
  disabled) modes=(disabled); test_name=testCalendarDisabledNextTraversal; default_after=HEAD ;;
  *) echo 'Set CALENDAR_XCUITEST_MODE to captions, resize or disabled.' >&2; exit 1 ;;
esac
if [[ "$resize_rtl" != 0 && "$resize_rtl" != 1 ]] || [[ "$resize_key" != space && "$resize_key" != return ]]; then
  echo 'Resize expects CALENDAR_XCUITEST_RESIZE_RTL=0 or 1 and CALENDAR_XCUITEST_RESIZE_KEY=space or return.' >&2
  exit 1
fi
if [[ "$resize_entry" != keyboard && "$resize_entry" != appkit ]]; then
  echo 'Resize expects CALENDAR_XCUITEST_RESIZE_ENTRY=keyboard or appkit.' >&2
  exit 1
fi
after=$(git -C "$repo" rev-parse --verify --end-of-options \
  "${CALENDAR_XCUITEST_AFTER_REVISION:-$default_after}^{commit}")
source_path=shadcn/iosApp/Sources/ComposeFoundationSwiftUI
if [[ "$test_name" == testCalendarNextFocusAfterResize ]]; then
  printf 'resize %s\nrtl %s\nkey %s\nentry %s\n' "$after" "$resize_rtl" "$resize_key" "$resize_entry" > "$output/revisions.txt"
elif [[ "$test_name" == testCalendarDisabledNextTraversal ]]; then
  printf 'disabled %s\nrtl %s\n' "$after" "$resize_rtl" > "$output/revisions.txt"
else
  printf 'before %s\nafter %s\n' "$before" "$after" > "$output/revisions.txt"
fi
: > "$output/results.tsv"

audit() {
  local mode=$1 revision=$2 unfiltered=$3
  local directory="$scratch/$mode"
  local result="$raw_results/$mode.xcresult"
  local test_status=0
  local classification=0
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
        CALENDAR_XCUITEST_RESIZE_RTL: '$resize_rtl'
        CALENDAR_XCUITEST_RESIZE_KEY: '$resize_key'
        CALENDAR_XCUITEST_RESIZE_ENTRY: '$resize_entry'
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
    "-only-testing:CalendarCaptionUITests/CaptionKeysTests/$test_name" \
    -default-test-execution-time-allowance 90 -maximum-test-execution-time-allowance 120 \
    > "$output/$mode-test.log" 2>&1 || test_status=$?
  if ! xcrun xcresulttool get test-results summary --path "$result" > "$output/$mode-summary.json" 2>> "$output/$mode-test.log"; then
    tail -n 80 "$output/$mode-test.log"
    echo "INCONCLUSIVE: $mode XCTest did not produce an inspectable UI test result" | tee "$output/$mode-verdict.txt"
    return 2
  fi
  if ! xcrun xcresulttool get test-results activities --path "$result" \
    --test-id "CaptionKeysTests/$test_name()" > "$output/$mode-activities.json" 2>> "$output/$mode-test.log"; then
    echo "INCONCLUSIVE: $mode XCTest activity record could not be read" | tee "$output/$mode-verdict.txt"
    return 2
  fi
  "${COMPONENT_AUDIT_PYTHON:-python3}" - "$output/$mode-summary.json" "$output/$mode-activities.json" \
    "$mode" "$test_status" "$result" > "$output/$mode-verdict.txt" 2>&1 <<'PYTHON' || classification=$?
import json
from pathlib import Path
import subprocess
import sys

summary_path, activities_path, mode, status, result = sys.argv[1:]


def inconclusive(reason):
    print(f"INCONCLUSIVE: {mode} {reason}")
    sys.exit(2)


def flatten_activities(activities):
    for activity in activities:
        yield activity
        yield from flatten_activities(activity.get("childActivities", []))


def kept_payloads(activity):
    return [
        attachment["payloadId"] for attachment in activity.get("attachments", [])
        if attachment.get("lifetime") == "keepAlways" and attachment.get("payloadId")
    ]


try:
    summary = json.loads(Path(summary_path).read_text())
    record = json.loads(Path(activities_path).read_text())
    runs = record["testRuns"]
    if len(runs) != 1:
        inconclusive("did not record exactly one test run")
    # XCTest 26.2 adds a same-titled child for each attachment. The parent owns the payload.
    activities = [
        (activity.get("title"), payload)
        for activity in flatten_activities(runs[0]["activities"])
        for payload in kept_payloads(activity)
    ]
    titles = [title for title, _ in activities]
except (OSError, ValueError, KeyError, TypeError, AttributeError):
    inconclusive("had unreadable XCTest checkpoint records")

for title, suffix in [
    ("Calendar AppKit menu events", "appkit-events"),
    ("XCTest startup control tree", "startup-tree"),
    ("Calendar tree after failed keyboard traversal", "keyboard-tree"),
    ("Calendar tree after resize placement failure", "resize-placement-tree"),
    ("Calendar tree after resize focus failure", "resize-focus-tree"),
    ("Calendar stock focus after resize", "resize-stock-focus"),
    ("Calendar SwiftUI stock focus after narrow resize", "resize-narrow-swiftui-stock-focus"),
    ("Calendar SwiftUI stock focus after wide resize", "resize-wide-swiftui-stock-focus"),
    ("Calendar key after resize focus failure", "resize-focus-key"),
    ("Calendar disabled traversal events (false)", "enabled-focus-events"),
    ("Calendar disabled traversal events (true)", "disabled-focus-events"),
]:
    payloads = [payload for activity_title, payload in activities if activity_title == title]
    if len(payloads) == 1:
        destination = Path(summary_path).with_name(f"{mode}-{suffix}.txt")
        with destination.open("wb") as stream:
            extraction = subprocess.run(
                ["xcrun", "xcresulttool", "get", "object", "--legacy", "--path", result,
                 "--format", "raw", "--id", payloads[0]], stdout=stream
            )
        if extraction.returncode:
            destination.unlink()
            print(f"NOTE: could not export {title} from the XCTest result")

stock = "Calendar stock keyboard qualified"
ready = {
    "resize": "Calendar resizable viewport ready",
    "disabled": "Calendar disabled viewport ready",
}.get(mode, "Calendar initial native menu ready")
if titles.count(stock) != 1:
    inconclusive("did not qualify the stock AppKit keyboard controls")
print(f"CHECKPOINT: {stock}")
if titles.count(ready) != 1 or titles.index(ready) <= titles.index(stock):
    inconclusive(f"qualified stock controls but lacked the checkpoint {ready}")
print(f"CHECKPOINT: {ready}")
if summary.get("skippedTests", 0) > 0:
    inconclusive("skipped the Calendar assertions")
if summary.get("failedTests", 0) > 0:
    sys.exit(f"FAIL: {mode} Calendar XCTest failed after both checkpoints; see the activity and test logs")
if status != "0" or summary.get("passedTests") != 1 or summary.get("totalTestCount") != 1:
    inconclusive("did not complete the one expected UI test")
if mode == "resize":
    focused = "Calendar Next keyboard focus ready"
    completed = "Calendar resize kept Next focused"
    resize_trace = [title for title in titles[titles.index(ready) + 1:] if title in (focused, completed)]
    if resize_trace != [focused, completed, focused, completed]:
        inconclusive("did not record both witnessed focus and resize paths")
    print("PASS: native Calendar Next kept focus and advanced once in both resize directions")
elif mode == "disabled":
    cycles = ["Calendar disabled Next skipped by Tab", "Calendar disabled Next skipped by Shift-Tab"]
    if [title for title in titles[titles.index(ready) + 1:] if title in cycles] != cycles:
        inconclusive("did not observe both complete keyboard cycles with disabled Next")
    print("PASS: Tab and Shift-Tab skipped the disabled Calendar Next button")
else:
    print(f"PASS: {mode} XCTest qualified stock controls and verified native Calendar Return and Escape")
PYTHON
  cat "$output/$mode-verdict.txt"
  return "$classification"
}

status=0
for mode in "${modes[@]}"; do
  revision="$after"
  unfiltered=0
  if [[ "$mode" == before ]]; then revision="$before"; unfiltered=1; fi
  result=0
  audit "$mode" "$revision" "$unfiltered" || result=$?
  printf '%s\t%s\n' "$mode" "$result" >> "$output/results.tsv"
  if [[ "$result" == 1 || "$status" == 0 ]]; then status=$result; fi
done
exit "$status"
