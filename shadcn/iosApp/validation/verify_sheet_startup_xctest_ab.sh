#!/usr/bin/env bash
set -euo pipefail

device=${1:?Pass the UDID of the booted iPhone simulator}
output=${2:?Pass a new directory for the A/B artifacts}
mkdir -p "$output"
output=$(cd "$output" && pwd)
validation=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
swiftui=${SHEET_PRODUCT_SWIFTUI:-$(dirname "$validation")}
work=$(mktemp -d)
token=$(uuidgen | tr -d '-' | tr '[:upper:]' '[:lower:]')
bundle_prefix="com.toutiaoyan.compose.foundation.audit.sheetstartup.r$token"
trap 'rm -rf "$work"' EXIT

bounded() {
  python3 - "$@" <<'PYTHON'
import os
import signal
import subprocess
import sys

timeout, log, *command = sys.argv[1:]
with open(log, "wb") as stream:
    with subprocess.Popen(command, stdout=stream, stderr=subprocess.STDOUT, start_new_session=True) as process:
        try:
            status = process.wait(timeout=int(timeout))
        except subprocess.TimeoutExpired:
            stream.write(f"Command timed out after {timeout}s: {command[0]}\n".encode())
            try:
                os.killpg(process.pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
            process.wait(timeout=5)
            status = 124
raise SystemExit(status)
PYTHON
}

record_app_identity() {
  local artifacts=$1 app=$2 dsym=$3
  mkdir -p "$artifacts/symbols"
  cp -R "$dsym" "$artifacts/symbols/ComposeFoundationAudit.dSYM" || return 1
  bounded 20 "$artifacts/symbols/uuids.log" xcrun dwarfdump --uuid "$app/ComposeFoundationAudit" "$dsym"
}

run_lane() {
  local lane=$1
  local stage="$work/$lane"
  local artifacts="$output/$lane"
  local bundle="$bundle_prefix.$lane"
  local result="$artifacts/test.xcresult"
  local product="$stage/build/Build/Products/Debug-iphonesimulator"
  local status=0
  mkdir -p "$stage/Sources" "$artifacts"
  cp "$swiftui"/Sources/ComposeFoundationSwiftUI/*.swift "$stage/Sources/" || return 1
  cp "$validation"/{IOSAuditInfo.plist,IOSSystemSheetLaunchAudit.swift,SheetStartupUITests.swift,SheetStartupUITests.yml} \
    "$stage/" || return 1
  python3 - "$stage" "$lane" <<'PYTHON' || return 1
from pathlib import Path
import plistlib
import sys

stage, lane = Path(sys.argv[1]), sys.argv[2]
info = stage / "IOSAuditInfo.plist"
metadata = plistlib.loads(info.read_bytes())
metadata["CFBundleIdentifier"] = "$(PRODUCT_BUNDLE_IDENTIFIER)"
metadata["UIApplicationSceneManifest"]["UISceneConfigurations"]["UIWindowSceneSessionRoleApplication"][0][
    "UISceneDelegateClassName"
] = "IOSSystemSheetLaunchSceneDelegate"
info.write_bytes(plistlib.dumps(metadata))

if lane == "candidate":
    sheet = stage / "Sources/FoundationSheet.swift"
    original = sheet.read_text()
    boundary = "    public func body(content: Content) -> some View {\n"
    assert original.count(boundary) == 1, "The frozen Sheet body boundary changed"
    wrapper = (boundary + "        AnyView(systemSheetBody(content: content))\n    }\n\n"
               "    private func systemSheetBody(content: Content) -> some View {\n")
    sheet.write_text(original.replace(boundary, wrapper))
PYTHON
  git -C "$validation" hash-object "$stage/Sources/FoundationSheet.swift" > "$artifacts/sheet-blob.txt" || return 1
  diff -u "$swiftui/Sources/ComposeFoundationSwiftUI/FoundationSheet.swift" "$stage/Sources/FoundationSheet.swift" \
    > "$artifacts/sheet.diff" || [[ $? == 1 ]] || return 1
  printf '%s\n' "$bundle" > "$artifacts/bundle.txt"
  (cd "$stage" && bounded 35 "$artifacts/project.log" xcodegen generate --spec SheetStartupUITests.yml) || return 1
  date +%s > "$artifacts/test-started-at.txt"
  bounded 660 "$artifacts/xcodebuild.log" xcodebuild test -project "$stage/ComposeFoundationSheetStartup.xcodeproj" \
    -scheme SheetStartupAudit -destination "platform=iOS Simulator,id=$device" -derivedDataPath "$stage/build" \
    -parallel-testing-enabled NO -resultBundlePath "$result" "SHEET_AUDIT_BUNDLE=$bundle" || status=$?
  if [[ -d "$product/ComposeFoundationAudit.app.dSYM" ]]; then
    record_app_identity "$artifacts" "$product/ComposeFoundationAudit.app" "$product/ComposeFoundationAudit.app.dSYM" || status=1
  else
    echo "The same XCTest build did not produce an app dSYM" > "$artifacts/symbols-missing.log"
    status=1
  fi
  if [[ -d "$result" ]]; then
    bounded 20 "$artifacts/summary.json" xcrun xcresulttool get test-results summary --path "$result" || status=1
    bounded 20 "$artifacts/test-results.json" xcrun xcresulttool get test-results tests --path "$result" || status=1
  fi
  bounded 15 "$artifacts/container.log" xcrun simctl get_app_container "$device" "$bundle" data || true
  if [[ "$lane" != product && -s "$artifacts/container.log" && -f "$artifacts/symbols/uuids.log" ]]; then
    python3 "$validation/retain_sheet_xctest_evidence.py" "$bundle" "$artifacts" || status=1
  fi
  bounded 15 "$artifacts/uninstall-app.log" xcrun simctl uninstall "$device" "$bundle" || true
  bounded 15 "$artifacts/uninstall-tests.log" xcrun simctl uninstall "$device" "$bundle.tests.xctrunner" || true
  return "$status"
}

git -C "$validation" rev-parse HEAD > "$output/revision.txt"
if [[ -n "${SHEET_PRODUCT_SWIFTUI:-}" ]]; then
  git -C "$swiftui" rev-parse HEAD > "$output/product-revision.txt"
  run_lane product
  python3 - "$output/product/summary.json" <<'PYTHON'
import json
from pathlib import Path
import sys

summary = json.loads(Path(sys.argv[1]).read_text())
if (summary["passedTests"], summary["failedTests"], summary["totalTestCount"]) != (4, 0, 4):
    raise SystemExit("Expected all four native product tests to run and pass")
PYTHON
  exit 0
fi
control=0
candidate=0
run_lane control || control=$?
run_lane candidate || candidate=$?
printf 'control\t%s\ncandidate\t%s\n' "$control" "$candidate" > "$output/results.tsv"
if (( candidate != 0 )); then exit 1; fi
if (( control == 0 )); then
  echo "INCONCLUSIVE: Both XCTest builds reached the closed Sheet fixture."
  exit 2
fi
echo "Candidate XCTest passed. Use the control's native checkpoints and crash report to qualify the contrast."
exit 1
