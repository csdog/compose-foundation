#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../.."

output="$(mkdir -p "${1:?Pass an artifact directory}" && cd "$1" && pwd)"
sidebar_output=''
if [[ $# == 2 ]]; then
    sidebar_output="$(mkdir -p "$2" && cd "$2" && pwd)"
elif [[ $# != 1 ]]; then
    printf 'Usage: %s <Resizable evidence directory> [Sidebar evidence directory]\n' "$0" >&2
    exit 2
fi
work="$(mktemp -d)"
device=''
sidebar_device=''
cleanup() {
    if [[ -n "$device" ]]; then xcrun simctl delete "$device" || true; fi
    if [[ -n "$sidebar_device" ]]; then xcrun simctl delete "$sidebar_device" || true; fi
    rm -rf "$work"
}
trap cleanup EXIT

swiftui=shadcn/iosApp
fixture="$work/iosApp/validation"
mkdir -p "$fixture" "$output/touch-traces"
cp -R "$swiftui/Sources" "$work/iosApp/"
cp "$swiftui/validation/"{ResizableContactUITests.yml,ResizableContactUITests.swift,AuditFixtures.swift,IOSAuditApp.swift,IOSAuditInfo.plist} "$fixture/"
xcodegen generate --spec "$fixture/ResizableContactUITests.yml"

device_type=com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro
runtime=com.apple.CoreSimulator.SimRuntime.iOS-26-2
bundle=com.toutiaoyan.compose.foundation.audit
device="$(xcrun simctl create 'SwiftUI Resizable contact audit' "$device_type" "$runtime")"
xcode_args=(-project "$fixture/ComposeFoundationAudit.xcodeproj" -scheme ResizableContactAudit
            -destination "platform=iOS Simulator,id=$device" -derivedDataPath "$work/build"
            CODE_SIGNING_ALLOWED=NO)
{ git rev-parse HEAD; xcodebuild -version; printf '%s\n' "$device_type" "$runtime" "$device"; } > "$output/environment.txt"
xcodebuild build-for-testing "${xcode_args[@]}" 2>&1 | tee "$output/build.log"

run_sidebar() {
    local app="$work/build/Build/Products/Debug-iphonesimulator/ComposeFoundationAudit.app"
    if [[ ! -f "$app/Info.plist" ]]; then
        printf 'The shared Xcode build did not produce its audit application at %s\n' "$app" >&2
        return 1
    fi

    { git rev-parse HEAD; printf '%s\n' "$device_type" "$runtime" "$sidebar_device"; } > "$sidebar_output/environment.txt"
    xcrun simctl boot "$sidebar_device" || return
    xcrun simctl bootstatus "$sidebar_device" -b || return
    xcrun simctl install "$sidebar_device" "$app" || return

    cat > "$work/sidebar-only.py" <<'PY'
import os
from pathlib import Path
import runpy
import sys

driver = Path(os.environ["LAYOUT_TOUCH_DRIVER"])
sys.path.insert(0, str(driver.parent))
sys.argv.extend(("--lane", "sidebar", "--output", os.environ["LAYOUT_TOUCH_OUTPUT"]))
runpy.run_path(str(driver), run_name="__main__")
PY
    LAYOUT_TOUCH_DRIVER="$PWD/$swiftui/validation/verify_layout_touch.py" LAYOUT_TOUCH_OUTPUT="$sidebar_output" \
        bash "$swiftui/validation/with_simulator_hid.sh" "$sidebar_device" "$sidebar_output" \
        "$work/sidebar-only.py" "$bundle"
}

sidebar_status=0
if [[ -n "$sidebar_output" ]]; then
    # A separate cold device keeps XCTest from priming the Sidebar accessibility startup witness.
    if sidebar_device="$(xcrun simctl create 'SwiftUI Sidebar cold touch audit' "$device_type" "$runtime" \
                            2> "$sidebar_output/device-create.log")"; then
        run_sidebar 2>&1 | tee "$sidebar_output/runner.log" || sidebar_status=$?
        if xcrun simctl delete "$sidebar_device"; then sidebar_device=''; fi
    else
        sidebar_status=$?
    fi
    printf '%s\n' "$sidebar_status" > "$sidebar_output/exit-status.txt"
fi

status=0
{
    xcrun simctl boot "$device" && xcrun simctl bootstatus "$device" -b \
        && xcodebuild test-without-building "${xcode_args[@]}" \
            -only-testing:ResizableContactUITests/ResizableContactUITests \
            -parallel-testing-enabled NO -resultBundlePath "$output/resizable-contact.xcresult"
} 2>&1 | tee "$output/resizable-contact-xctest.log" || status=$?

if container="$(xcrun simctl get_app_container "$device" "$bundle" data)"; then
    for lane in ltr-1 ltr-2 rtl-1 rtl-2; do
        trace="$container/Documents/resizable-touch-$lane.log"
        if [[ -s "$trace" ]]; then
            cp "$trace" "$output/touch-traces/"
        else
            printf 'Missing passive touch trace for %s\n' "$lane" >&2
            if [[ $status == 0 ]]; then status=1; fi
        fi
    done
else
    printf 'Audit app container unavailable after XCTests\n' >&2
    if [[ $status == 0 ]]; then status=1; fi
fi
if ! python3 - "$output/touch-traces" <<'PY'
from pathlib import Path
import re
import sys

pattern = re.compile(r"touch id=(\S+) phase=(\d+) x=(\S+) y=(\S+)")
failed = False
for path in sorted(Path(sys.argv[1]).glob("resizable-touch-*.log")):
    contacts = []
    for identity, phase, x, y in pattern.findall(path.read_text()):
        sample = (identity, int(phase), float(x), float(y))
        if phase == "0":
            contacts.append([])
        if contacts:
            contacts[-1].append(sample)

    def is_single_touch(contact, travel):
        identity, _, x, y = contact[0]
        return (len({point[0] for point in contact}) == 1
                and contact[-1][1] == 3 and not any(point[1] in (3, 4) for point in contact[:-1])
                and (travel == 0 or any(point[1] == 1 for point in contact))
                and abs(contact[-1][2] - x) <= 3 and abs(contact[-1][3] - y - travel) <= 5)

    if len(contacts) == 2 and is_single_touch(contacts[0], 0) and is_single_touch(contacts[1], 38):
        print(f"CONTACT PASS: {path.name}: one tap and one 38-point drag, each with a single touch identity")
    else:
        print(f"CONTACT INCONCLUSIVE: {path.name}: expected two complete contacts at the requested travel", file=sys.stderr)
        failed = True
raise SystemExit(failed)
PY
then
    if [[ $status == 0 ]]; then status=1; fi
fi
printf '%s\n' "$status" > "$output/exit-status.txt"
if [[ $status != 0 ]]; then exit "$status"; fi
exit "$sidebar_status"
