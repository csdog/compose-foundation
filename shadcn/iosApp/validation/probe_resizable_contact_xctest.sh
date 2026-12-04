#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../.."

output="$(mkdir -p "${1:?Pass an artifact directory}" && cd "$1" && pwd)"
work="$(mktemp -d)"
device=''
cleanup() {
    if [[ -n "$device" ]]; then xcrun simctl delete "$device" || true; fi
    rm -rf "$work"
}
trap cleanup EXIT

swiftui=shadcn/iosApp
fixture="$work/iosApp/validation"
mkdir -p "$fixture" "$output/touch-traces"
cp -R "$swiftui/Sources" "$work/iosApp/"
cp "$swiftui/validation/"{ResizableContactUITests.yml,ResizableContactUITests.swift,AuditFixtures.swift,IOSAuditApp.swift,IOSAuditInfo.plist} "$fixture/"
xcodegen generate --spec "$fixture/ResizableContactUITests.yml"

device="$(xcrun simctl create 'SwiftUI Resizable contact audit' \
    com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro com.apple.CoreSimulator.SimRuntime.iOS-26-2)"
xcrun simctl boot "$device"
xcrun simctl bootstatus "$device" -b
{ git rev-parse HEAD; xcodebuild -version; xcrun simctl list devices booted; } > "$output/environment.txt"

status=0
xcodebuild test -project "$fixture/ComposeFoundationAudit.xcodeproj" \
    -scheme ResizableContactAudit -destination "platform=iOS Simulator,id=$device" \
    -derivedDataPath "$work/build" -only-testing:ResizableContactUITests/ResizableContactUITests \
    -parallel-testing-enabled NO -resultBundlePath "$output/resizable-contact.xcresult" \
    CODE_SIGNING_ALLOWED=NO 2>&1 | tee "$output/resizable-contact-xctest.log" || status=$?

if container="$(xcrun simctl get_app_container "$device" com.toutiaoyan.compose.foundation.audit data)"; then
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
exit "$status"
